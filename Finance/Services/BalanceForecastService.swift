//
//  BalanceForecastService.swift
//  Finance
//

import Foundation

/// Saldo previsto de una cuenta contando solo lo programado. No estima gastos
/// sin programar: el resultado es lo que falta para llegar, no el saldo futuro.
struct BalanceForecast: Identifiable, Equatable {
    struct Entry: Identifiable, Equatable {
        let id: String
        let concept: String
        /// Día previsto. Lo vencido cuenta como pendiente de hoy.
        let date: Date
        let isOverdue: Bool
        /// Con signo: negativo si sale dinero de la cuenta.
        let amount: Decimal
        let balanceAfter: Decimal
    }

    struct Shortfall: Equatable {
        /// Lo que hay que ingresar para no quedar en negativo en todo el periodo.
        let amount: Decimal
        /// Primer día que la cuenta termina en negativo.
        let date: Date
    }

    let accountID: UUID
    let accountName: String
    let startingBalance: Decimal
    let entries: [Entry]
    let lowestBalance: Decimal
    let shortfall: Shortfall?

    var id: UUID { accountID }
}

enum BalanceForecastService {
    static let horizonDays = 30
    /// Evita que un cargo de fin de mes sin confirmar desaparezca el día 1.
    private static let overdueLookbackDays = 7

    /// Una tarjeta en negativo es normal y una inversión no paga recibos.
    static func supports(_ account: BankAccount) -> Bool {
        account.isActive && account.accountType != .investment && account.accountType != .creditCard
    }

    /// Previsión de cada cuenta con algo programado, primero la que antes se queda corta.
    static func forecasts(
        accounts: [BankAccount],
        rules: [RecurringMovement],
        confirmedMovements: [Movement],
        now: Date = Date(),
        calendar: Calendar = RecurringMovementService.recurrenceCalendar
    ) -> [BalanceForecast] {
        let today = calendar.startOfDay(for: now)
        let pending = RecurringMovementService.pendingMovements(
            for: rules,
            confirmedMovements: confirmedMovements,
            now: now,
            horizonDays: horizonDays + 1,
            lookbackDays: overdueLookbackDays,
            calendar: calendar
        )

        return accounts
            .filter(supports)
            .compactMap { forecast(for: $0, pending: pending, today: today) }
            .sorted { lhs, rhs in
                switch (lhs.shortfall, rhs.shortfall) {
                case let (left?, right?) where left.date != right.date: return left.date < right.date
                case (_?, nil): return true
                case (nil, _?): return false
                default: return lhs.accountName.localizedCaseInsensitiveCompare(rhs.accountName) == .orderedAscending
                }
            }
    }

    private static func forecast(
        for account: BankAccount,
        pending: [PendingRecurringMovement],
        today: Date
    ) -> BalanceForecast? {
        let impacts = pending.compactMap { item -> (item: PendingRecurringMovement, date: Date, amount: Decimal)? in
            guard let amount = impact(of: item.rule, on: account) else { return nil }
            return (item, max(item.dueDate, today), amount)
        }
        // El orden real dentro de un día no se conoce: primero lo que entra.
        .sorted {
            if $0.date != $1.date { return $0.date < $1.date }
            if ($0.amount > 0) != ($1.amount > 0) { return $0.amount > 0 }
            return $0.item.id < $1.item.id
        }
        guard !impacts.isEmpty else { return nil }

        var balance = account.balance
        var entries: [BalanceForecast.Entry] = []
        for impact in impacts {
            balance += impact.amount
            entries.append(.init(
                id: impact.item.id,
                concept: impact.item.rule.concept,
                date: impact.date,
                isOverdue: impact.item.status == .overdue,
                amount: impact.amount,
                balanceAfter: balance
            ))
        }

        // Se mira el saldo al cierre de cada día, no entre dos apuntes del mismo día.
        let closings = entries.indices.filter {
            $0 == entries.count - 1 || entries[$0 + 1].date != entries[$0].date
        }.map { entries[$0] }
        let lowestBalance = closings.map(\.balanceAfter).min() ?? balance
        return BalanceForecast(
            accountID: account.id,
            accountName: account.name,
            startingBalance: account.balance,
            entries: entries,
            lowestBalance: lowestBalance,
            shortfall: closings.first { $0.balanceAfter < 0 }.map {
                .init(amount: -lowestBalance, date: $0.date)
            }
        )
    }

    private static func impact(of rule: RecurringMovement, on account: BankAccount) -> Decimal? {
        if rule.account?.id == account.id {
            return rule.type == .income ? rule.amount : -rule.amount
        }
        if rule.type == .transfer, rule.destinationAccount?.id == account.id {
            return rule.amount
        }
        return nil
    }
}
