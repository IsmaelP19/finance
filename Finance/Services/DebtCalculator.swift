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
        /// Una amortización: baja solo capital y no cuenta como la cuota del mes.
        var isEarlyRepayment = false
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

    /// Lo que queda por pagar en una fecha, para dibujarlo.
    struct BalancePoint: Equatable, Sendable {
        let date: Date
        let balance: Decimal
    }

    /// Cómo ha bajado la deuda y cómo bajará si se paga cada cuota.
    struct Evolution: Equatable, Sendable {
        /// Del inicio, si se conoce, a la última cuota confirmada.
        let paid: [BalancePoint]
        /// De ahí a la última cuota. El primer punto es el último de `paid`.
        let pending: [BalancePoint]
        /// Hasta aquí la curva es aproximada: solo se conocen sus extremos.
        let estimatedUntil: Date?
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
        let (balances, paidMonths) = confirmedBalances(terms: terms, payments: payments, calendar: calendar)
        var balance = balances.last?.balance ?? max(terms.outstandingPrincipal, 0)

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

    /// Completa un préstamo a partir de la cuota, las fechas y el interés.
    ///
    /// Sin más datos, supone que todas las cuotas son iguales. Con el importe pedido, la diferencia
    /// va a la última cuota; con lo que queda según el banco, se calcula hacia atrás lo que se pidió.
    /// - Returns: `nil` si `nextPaymentDate` no está entre el primer y el último pago.
    static func completedTerms(
        installmentAmount: Decimal,
        annualRate: Decimal,
        firstPaymentDate: Date,
        nextPaymentDate: Date,
        finalPaymentDate: Date,
        initialAmount: Decimal? = nil,
        outstandingPrincipal: Decimal? = nil,
        calendar: Calendar
    ) -> Terms? {
        let dates = paymentDates(from: firstPaymentDate, through: finalPaymentDate, calendar: calendar)
        let paidCount = monthIndex(nextPaymentDate, calendar) - monthIndex(firstPaymentDate, calendar)
        guard finalPaymentDate >= firstPaymentDate, dates.indices.contains(paidCount) else { return nil }

        let initial = initialAmount ?? startingPrincipal(
            endingAt: outstandingPrincipal ?? 0,
            after: outstandingPrincipal == nil ? dates.count : paidCount,
            installmentAmount: installmentAmount,
            annualRate: annualRate
        )
        let outstanding: Decimal
        if let outstandingPrincipal {
            outstanding = outstandingPrincipal
        } else if paidCount == 0 {
            outstanding = initial
        } else {
            let past = schedule(
                principal: initial, annualRate: annualRate, installmentAmount: installmentAmount, dates: dates
            )
            outstanding = past.indices.contains(paidCount - 1) ? past[paidCount - 1].remainingPrincipal : 0
        }
        return Terms(
            outstandingPrincipal: outstanding,
            annualRate: annualRate,
            installmentAmount: installmentAmount,
            nextPaymentDate: nextPaymentDate,
            finalPaymentDate: finalPaymentDate,
            initialAmount: initial,
            totalInstallments: dates.count
        )
    }

    /// Lo que había que deber para que, tras `count` cuotas iguales, quede `balance`.
    private static func startingPrincipal(
        endingAt balance: Decimal,
        after count: Int,
        installmentAmount: Decimal,
        annualRate: Decimal
    ) -> Decimal {
        guard count > 0 else { return balance }
        guard annualRate > 0 else { return balance + installmentAmount * Decimal(count) }
        let rate = annualRate / 1200
        var principal = balance
        for _ in 0..<count {
            // Se redondea para que los decimales no crezcan en cada vuelta.
            principal = rounded((principal + installmentAmount) / (1 + rate), scale: 12)
        }
        return roundedToCents(principal)
    }

    /// Cómo queda el préstamo antes y después de adelantar capital.
    struct EarlyRepayment: Equatable, Sendable {
        let before: Summary
        let after: Summary
        /// La cuota a partir de ahora. Solo cambia si se pide pagar menos cada mes.
        let installmentAmount: Decimal

        var savedInterest: Decimal { max(before.remainingInterest - after.remainingInterest, 0) }
    }

    /// Con la misma cuota se termina antes; con `lowersInstallment` se mantienen los meses y baja la cuota.
    /// Una cuota final más alta que las demás se respeta al recalcular la cuota.
    static func earlyRepayment(
        of principal: Decimal,
        on date: Date,
        lowersInstallment: Bool,
        terms: Terms,
        payments: [Payment],
        now: Date,
        calendar: Calendar
    ) -> EarlyRepayment {
        let before = summary(terms: terms, payments: payments, now: now, calendar: calendar)
        let payments = payments + [Payment(scheduledDate: date, amount: principal, isEarlyRepayment: true)]
        var terms = terms
        var after = summary(terms: terms, payments: payments, now: now, calendar: calendar)
        if lowersInstallment, !after.isPaidOff, let last = before.lastInstallment {
            terms.installmentAmount = levelInstallment(
                principal: after.remainingPrincipal,
                annualRate: terms.annualRate,
                count: before.schedule.count,
                finalAmount: last.amount > terms.installmentAmount * Decimal(string: "1.1")! ? last.amount : nil
            )
            after = summary(terms: terms, payments: payments, now: now, calendar: calendar)
        }
        return EarlyRepayment(before: before, after: after, installmentAmount: terms.installmentAmount)
    }

    /// Intereses de los días pasados desde la última cuota, que el banco cobra al cancelar.
    static func accruedInterest(
        on principal: Decimal,
        annualRate: Decimal,
        nextPaymentDate: Date,
        until date: Date,
        calendar: Calendar
    ) -> Decimal {
        guard principal > 0, annualRate > 0,
              let last = calendar.date(byAdding: .month, value: -1, to: calendar.startOfDay(for: nextPaymentDate)),
              let days = calendar.dateComponents([.day], from: last, to: calendar.startOfDay(for: date)).day
        else { return 0 }
        return roundedToCents(principal * annualRate * Decimal(min(max(days, 0), 31)) / 36500)
    }

    static func percentage(_ rate: Decimal, of amount: Decimal) -> Decimal {
        roundedToCents(amount * rate / 100)
    }

    /// Cuota constante que liquida `principal` en `count` meses.
    private static func levelInstallment(
        principal: Decimal,
        annualRate: Decimal,
        count: Int,
        finalAmount: Decimal?
    ) -> Decimal {
        let rate = (annualRate as NSDecimalNumber).doubleValue / 1200
        let balance = (principal as NSDecimalNumber).doubleValue
        func installment(_ balance: Double, _ count: Int) -> Double {
            rate > 0 ? balance * rate / (1 - pow(1 + rate, -Double(count))) : balance / Double(count)
        }
        if let finalAmount, count > 1 {
            let today = (finalAmount as NSDecimalNumber).doubleValue * pow(1 + rate, -Double(count))
            if balance > today { return roundedToCents(Decimal(installment(balance - today, count - 1))) }
        }
        return roundedToCents(Decimal(installment(balance, max(count, 1))))
    }

    /// Lo que queda tras cada cuota confirmada y los meses que ya están pagados.
    private static func confirmedBalances(
        terms: Terms,
        payments: [Payment],
        calendar: Calendar
    ) -> (balances: [BalancePoint], paidMonths: Set<Int>) {
        let start = calendar.startOfDay(for: terms.nextPaymentDate)
        // Lo anterior a la próxima cuota ya está incluido en el dato del banco.
        let applied = payments
            .filter {
                $0.amount > 0 && ($0.isEarlyRepayment || calendar.startOfDay(for: $0.scheduledDate) >= start)
            }
            .sorted { $0.scheduledDate < $1.scheduledDate }

        var balance = max(terms.outstandingPrincipal, 0)
        var balances: [BalancePoint] = []
        var paidMonths: Set<Int> = []
        for payment in applied {
            if payment.isEarlyRepayment {
                // Dos puntos el mismo día para que la gráfica baje de golpe.
                balances.append(BalancePoint(date: payment.scheduledDate, balance: balance))
                balance = max(balance - payment.amount, 0)
                balances.append(BalancePoint(date: payment.scheduledDate, balance: balance))
                continue
            }
            // Un segundo pago en el mismo mes ya no devenga otra mensualidad de interés.
            let isNewMonth = paidMonths.insert(monthIndex(payment.scheduledDate, calendar)).inserted
            let interest = isNewMonth ? monthlyInterest(on: balance, annualRate: terms.annualRate) : 0
            balance = max(balance + interest - payment.amount, 0)
            balances.append(BalancePoint(date: payment.scheduledDate, balance: balance))
        }
        return (balances, paidMonths)
    }

    /// `summary` debe ser el de las mismas condiciones y pagos.
    static func evolution(
        terms: Terms,
        payments: [Payment],
        summary: Summary,
        calendar: Calendar
    ) -> Evolution {
        var paid = estimatedHistory(terms: terms, calendar: calendar)
        let estimatedUntil = paid.count > 1 ? paid.last?.date : nil
        let start = paid.last?.date ?? .distantPast
        paid += confirmedBalances(terms: terms, payments: payments, calendar: calendar).balances
            .map { BalancePoint(date: max($0.date, start), balance: $0.balance) }
        if summary.isPaidOff, let last = paid.popLast() {
            paid.append(BalancePoint(date: last.date, balance: 0))
        }

        // Con cuotas adelantadas, lo pendiente puede empezar antes del último pago.
        let current = paid.last
        let pending = summary.schedule
            .filter { installment in current.map { installment.date > $0.date } ?? true }
            .map { BalancePoint(date: $0.date, balance: $0.remainingPrincipal) }
        return Evolution(
            paid: paid,
            pending: pending.isEmpty ? [] : (current.map { [$0] } ?? []) + pending,
            estimatedUntil: estimatedUntil
        )
    }

    /// Del importe pedido a lo que quedaba al apuntar la deuda. Solo se conocen esos dos datos:
    /// entre ellos se usa la cuota constante que lleva de uno a otro con el interés del préstamo.
    /// Sin el importe pedido o el total de cuotas, solo el punto de partida conocido.
    private static func estimatedHistory(terms: Terms, calendar: Calendar) -> [BalancePoint] {
        let outstanding = max(terms.outstandingPrincipal, 0)
        func date(monthsBefore months: Int) -> Date {
            calendar.date(byAdding: .month, value: -months, to: terms.nextPaymentDate) ?? terms.nextPaymentDate
        }
        let known = BalancePoint(date: date(monthsBefore: 1), balance: outstanding)

        guard let initial = terms.initialAmount, let total = terms.totalInstallments, initial > outstanding else {
            return [known]
        }
        let pendingCount = paymentDates(
            from: terms.nextPaymentDate, through: terms.finalPaymentDate, calendar: calendar
        ).count
        let paidCount = min(total - pendingCount, maximumInstallments)
        guard paidCount > 0 else { return [known] }

        let rate = (terms.annualRate as NSDecimalNumber).doubleValue / 1200
        let start = (initial as NSDecimalNumber).doubleValue
        let end = (outstanding as NSDecimalNumber).doubleValue
        let growth = pow(1 + rate, Double(paidCount))
        let installment = rate > 0
            ? (start * growth - end) * rate / (growth - 1)
            : (start - end) / Double(paidCount)

        var balance = start
        var points = [BalancePoint(date: date(monthsBefore: paidCount + 1), balance: initial)]
        for index in stride(from: paidCount, to: 1, by: -1) {
            balance = balance * (1 + rate) - installment
            points.append(BalancePoint(date: date(monthsBefore: index), balance: roundedToCents(Decimal(balance))))
        }
        return points + [known]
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
        rounded(value, scale: 2)
    }

    private static func rounded(_ value: Decimal, scale: Int) -> Decimal {
        var source = value
        var result = Decimal()
        NSDecimalRound(&result, &source, scale, .plain)
        return result
    }
}
