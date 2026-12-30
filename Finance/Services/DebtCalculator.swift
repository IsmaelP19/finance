//
//  DebtCalculator.swift
//  Finance
//

import Foundation

/// Cálculos de un préstamo a tipo fijo con cuotas mensuales.
///
/// Reproduce el método habitual de los bancos: interés mensual sobre el capital
/// pendiente, redondeado al céntimo, y última cuota ajustada para liquidar el resto.
/// Es independiente de SwiftData para poder comprobarlo con cifras reales.
nonisolated enum DebtCalculator {
    struct Terms: Equatable, Sendable {
        var outstandingPrincipal: Decimal
        var annualRate: Decimal
        var installmentAmount: Decimal
        var nextPaymentDate: Date
        var finalPaymentDate: Date
        var initialAmount: Decimal? = nil
        var totalInstallments: Int? = nil
    }

    struct Payment: Equatable, Sendable {
        let scheduledDate: Date
        let amount: Decimal
    }

    struct Installment: Equatable, Sendable, Identifiable {
        let date: Date
        let amount: Decimal
        let interest: Decimal
        let principal: Decimal
        let remainingPrincipal: Decimal

        var id: Date { date }
    }

    struct Summary: Equatable, Sendable {
        let remainingPrincipal: Decimal
        /// Cuotas pendientes según las condiciones actuales; la primera es la próxima.
        let schedule: [Installment]
        /// Cuotas vencidas que todavía no se han confirmado en Finance.
        let overdueCount: Int
        /// Parte del capital ya pagada, entre 0 y 1.
        let progress: Double
        let paidInstallments: Int?

        var remainingInterest: Decimal { schedule.reduce(0) { $0 + $1.interest } }
        var isPaidOff: Bool { remainingPrincipal <= 0 }
        var nextInstallment: Installment? { schedule.first }
        var lastInstallment: Installment? { schedule.last }
    }

    /// Resto máximo que se considera redondeo una vez pagadas todas las cuotas.
    private static let roundingTolerance: Decimal = 1
    private static let maximumInstallments = 600

    static func monthlyInterest(on principal: Decimal, annualRate: Decimal) -> Decimal {
        guard principal > 0, annualRate > 0 else { return 0 }
        return roundedToCents(principal * annualRate / 1200)
    }

    /// Fechas de cobro desde la próxima cuota hasta la última, ambas incluidas.
    static func paymentDates(
        from first: Date,
        through last: Date,
        calendar: Calendar
    ) -> [Date] {
        guard let firstMonth = calendar.dateInterval(of: .month, for: first)?.start else { return [] }
        // El último recibo puede conservar el día real si el primero cae en un mes corto.
        let anchorDay = max(
            calendar.component(.day, from: first),
            calendar.component(.day, from: last)
        )
        let count = min(max(monthIndex(last, calendar) - monthIndex(first, calendar) + 1, 1), maximumInstallments)
        return (0..<count).compactMap { index in
            if index == 0 { return calendar.startOfDay(for: first) }
            guard let month = calendar.date(byAdding: .month, value: index, to: firstMonth),
                  let days = calendar.range(of: .day, in: .month, for: month) else { return nil }
            return calendar.date(byAdding: .day, value: min(anchorDay, days.count) - 1, to: month)
        }
    }

    static func summary(
        terms: Terms,
        payments: [Payment],
        now: Date,
        calendar: Calendar
    ) -> Summary {
        let start = calendar.startOfDay(for: terms.nextPaymentDate)
        // Lo anterior a la próxima cuota ya está incluido en el dato del banco.
        let applied = payments
            .filter { $0.amount > 0 && calendar.startOfDay(for: $0.scheduledDate) >= start }
            .sorted { $0.scheduledDate < $1.scheduledDate }

        var balance = max(terms.outstandingPrincipal, 0)
        var paidMonths: Set<Int> = []
        for payment in applied {
            // Un segundo pago en el mismo mes ya no devenga otra mensualidad de interés.
            let isNewMonth = paidMonths.insert(monthIndex(payment.scheduledDate, calendar)).inserted
            let interest = isNewMonth ? monthlyInterest(on: balance, annualRate: terms.annualRate) : 0
            balance = max(balance + interest - payment.amount, 0)
        }

        let pendingDates = paymentDates(
            from: terms.nextPaymentDate, through: terms.finalPaymentDate, calendar: calendar
        ).filter { !paidMonths.contains(monthIndex($0, calendar)) }

        if pendingDates.isEmpty, balance <= roundingTolerance { balance = 0 }

        let schedule = schedule(
            principal: balance,
            annualRate: terms.annualRate,
            installmentAmount: terms.installmentAmount,
            dates: pendingDates
        )
        let today = calendar.startOfDay(for: now)
        let original = max(terms.initialAmount ?? terms.outstandingPrincipal, balance)
        let paidShare = original > 0 ? (original - balance) / original : 1

        return Summary(
            remainingPrincipal: balance,
            schedule: schedule,
            overdueCount: schedule.filter { $0.date < today }.count,
            progress: min(max((paidShare as NSDecimalNumber).doubleValue, 0), 1),
            paidInstallments: terms.totalInstallments.map { total in
                balance <= 0 ? total : min(max(total - pendingDates.count, 0), total)
            }
        )
    }

    static func schedule(
        principal: Decimal,
        annualRate: Decimal,
        installmentAmount: Decimal,
        dates: [Date]
    ) -> [Installment] {
        var balance = principal
        var installments: [Installment] = []
        for (index, date) in dates.enumerated() {
            guard balance > 0 else { break }
            let interest = monthlyInterest(on: balance, annualRate: annualRate)
            let settlement = balance + interest
            let amount = index == dates.count - 1 ? settlement : min(installmentAmount, settlement)
            balance = settlement - amount
            installments.append(Installment(
                date: date,
                amount: amount,
                interest: interest,
                principal: amount - interest,
                remainingPrincipal: balance
            ))
        }
        return installments
    }

    private static func monthIndex(_ date: Date, _ calendar: Calendar) -> Int {
        let components = calendar.dateComponents([.year, .month], from: date)
        return (components.year ?? 0) * 12 + (components.month ?? 0)
    }

    private static func roundedToCents(_ value: Decimal) -> Decimal {
        var source = value
        var result = Decimal()
        NSDecimalRound(&result, &source, 2, .plain)
        return result
    }
}
