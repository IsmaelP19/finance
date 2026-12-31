//
//  SubscriptionService.swift
//  Finance
//

import Foundation

/// Un recurrente marcado como suscripción, con su coste comparable y su historial.
struct Subscription: Identifiable, Equatable {
    struct Payment: Identifiable, Equatable {
        let id: UUID
        let date: Date
        let amount: Decimal
        /// Importe anterior, solo si este pago supone una subida clara.
        let raisedFrom: Decimal?
    }

    /// Otra regla activa con el mismo nombre y cuenta.
    struct Duplicate: Identifiable, Equatable {
        let id: UUID
        let amount: Decimal
        let frequency: RecurringMovementFrequency
        let nextDate: Date
    }

    let id: UUID
    let concept: String
    let accountName: String
    /// Lo que se cobra en la cuenta.
    let amount: Decimal
    /// Lo que pagas tú: menos que `amount` si la compartes.
    let ownAmount: Decimal
    let frequency: RecurringMovementFrequency
    let nextDate: Date
    /// Del más reciente al más antiguo.
    let payments: [Payment]
    let recentRaise: Payment?
    let duplicates: [Duplicate]

    var isShared: Bool { ownAmount < amount }
    var yearlyCost: Decimal { SubscriptionService.yearlyCost(of: ownAmount, frequency: frequency) }
    var yearlyCharge: Decimal { SubscriptionService.yearlyCost(of: amount, frequency: frequency) }
    var monthlyCost: Decimal { yearlyCost / 12 }
}

enum SubscriptionService {
    /// Con pagos en otra moneda el importe baila cada mes: eso no es una subida.
    static let minimumRaiseRate: Decimal = 0.05
    static let minimumRaiseAmount: Decimal = 0.5

    private struct HistoryEntry {
        let movement: Movement
        let day: Date
        let frequency: RecurringMovementFrequency
    }

    private struct SeriesKey: Hashable {
        let concept: String
        let accountID: UUID?

        init(_ rule: RecurringMovement) {
            concept = normalized(rule.concept)
            accountID = rule.account?.id
        }
    }

    static func yearlyCost(of amount: Decimal, frequency: RecurringMovementFrequency) -> Decimal {
        guard let monthInterval = frequency.monthInterval else { return amount * 52 }
        return amount * Decimal(12 / monthInterval)
    }

    /// Gastos recurrentes que siguen vivos y podrían marcarse como suscripción.
    static func candidates(
        in rules: [RecurringMovement],
        now: Date = Date(),
        calendar: Calendar = RecurringMovementService.recurrenceCalendar
    ) -> [RecurringMovement] {
        rules
            .filter {
                $0.type == .expense && $0.isActive && $0.debtId == nil && $0.hasActiveAccounts
                    && nextDate(of: $0, confirmed: [], now: now, calendar: calendar) != nil
            }
            .sorted { $0.concept.localizedCaseInsensitiveCompare($1.concept) == .orderedAscending }
    }

    /// Las que ya están en la categoría «Suscripciones».
    static func suggested(in candidates: [RecurringMovement]) -> [RecurringMovement] {
        candidates.filter {
            ["suscripcion", "suscripciones"].contains(normalized($0.category?.name ?? ""))
        }
    }

    /// Suscripciones activas, de la más cara a la más barata al año. Si dos se llaman
    /// igual y usan la misma cuenta, solo cuenta la más antigua y la otra se señala.
    static func subscriptions(
        rules: [RecurringMovement],
        movements: [Movement],
        now: Date = Date(),
        calendar: Calendar = RecurringMovementService.recurrenceCalendar
    ) -> [Subscription] {
        let marked = candidates(in: rules, now: now, calendar: calendar).filter(\.isSubscription)
        guard !marked.isEmpty else { return [] }

        let movementsByRule = Dictionary(
            grouping: movements.filter { $0.recurringRuleId != nil && $0.type == .expense },
            by: { $0.recurringRuleId ?? UUID() }
        )
        // Al cambiar de precio una regla se divide en dos: el historial une todas.
        let rulesBySeries = Dictionary(grouping: rules.filter { $0.type == .expense }, by: { SeriesKey($0) })

        return Dictionary(grouping: marked, by: { SeriesKey($0) }).compactMap { key, group -> Subscription? in
            let upcoming = group.compactMap { rule -> (rule: RecurringMovement, date: Date)? in
                let confirmed = (movementsByRule[rule.id] ?? []).map { scheduledDay(of: $0, calendar: calendar) }
                return nextDate(of: rule, confirmed: Set(confirmed), now: now, calendar: calendar).map { (rule, $0) }
            }
            .sorted {
                $0.rule.startDate == $1.rule.startDate
                    ? $0.rule.id.uuidString < $1.rule.id.uuidString
                    : $0.rule.startDate < $1.rule.startDate
            }
            guard let main = upcoming.first else { return nil }

            let history = (rulesBySeries[key] ?? [])
                .flatMap { rule in
                    (movementsByRule[rule.id] ?? []).map {
                        HistoryEntry(movement: $0, day: scheduledDay(of: $0, calendar: calendar), frequency: rule.frequency)
                    }
                }
                .sorted { $0.day < $1.day }
            let payments = payments(in: history)
            let yearAgo = calendar.date(byAdding: .year, value: -1, to: now) ?? now
            return Subscription(
                id: main.rule.id,
                concept: main.rule.concept,
                accountName: main.rule.account?.name ?? "",
                amount: main.rule.amount,
                ownAmount: ownAmount(of: main.rule.amount, lastPayments: history.suffix(2).map(\.movement)),
                frequency: main.rule.frequency,
                nextDate: main.date,
                payments: payments,
                recentRaise: payments.first { payment in
                    // Si después volvió a bajar, ya no es una subida.
                    guard let previous = payment.raisedFrom, let latest = payments.first else { return false }
                    return payment.date >= yearAgo && latest.amount > previous
                },
                duplicates: upcoming.dropFirst().map {
                    .init(id: $0.rule.id, amount: $0.rule.amount, frequency: $0.rule.frequency, nextDate: $0.date)
                }
            )
        }
        .sorted {
            $0.yearlyCost == $1.yearlyCost
                ? $0.concept.localizedCaseInsensitiveCompare($1.concept) == .orderedAscending
                : $0.yearlyCost > $1.yearlyCost
        }
    }

    // MARK: - Cálculos

    /// El reparto se indica en cada pago, a veces días después de confirmarlo: por eso
    /// vale también el del penúltimo. Con dos pagos seguidos sin repartir, ya no se comparte.
    private static func ownAmount(of amount: Decimal, lastPayments: [Movement]) -> Decimal {
        guard let shared = lastPayments.last(where: \.isSharedExpense),
              let own = shared.normalizedPersonalAmount else { return amount }
        // Si ha cambiado el precio, se mantiene la proporción.
        return shared.amount == amount ? own : amount * own / shared.amount
    }

    private static func payments(in history: [HistoryEntry]) -> [Subscription.Payment] {
        history.indices.map { index in
            let current = history[index]
            var raisedFrom: Decimal?
            // Pasar de mensual a anual cambia el importe, pero no es una subida.
            if index > 0, history[index - 1].frequency == current.frequency {
                let previous = history[index - 1].movement.amount
                let increase = current.movement.amount - previous
                if increase >= minimumRaiseAmount, increase >= previous * minimumRaiseRate {
                    raisedFrom = previous
                }
            }
            return Subscription.Payment(
                id: current.movement.id,
                date: current.day,
                amount: current.movement.amount,
                raisedFrom: raisedFrom
            )
        }
        .reversed()
    }

    /// Primer cobro sin confirmar ni omitir, desde hoy.
    private static func nextDate(
        of rule: RecurringMovement,
        confirmed: Set<Date>,
        now: Date,
        calendar: Calendar
    ) -> Date? {
        let today = calendar.startOfDay(for: now)
        let skipped = Set(rule.skippedOccurrenceDates.map { calendar.startOfDay(for: $0) })
        // Casi siempre está en los dos meses siguientes: solo si no, se busca más lejos.
        for months in [2, 36] {
            guard let end = calendar.date(byAdding: .month, value: months, to: today) else { return nil }
            let next = RecurringMovementService.dueDates(
                of: rule, in: DateInterval(start: today, end: end), calendar: calendar
            ).first { !confirmed.contains($0) && !skipped.contains($0) }
            if let next { return next }
        }
        return nil
    }

    private static func scheduledDay(of movement: Movement, calendar: Calendar) -> Date {
        calendar.startOfDay(for: movement.recurringScheduledAt ?? movement.occurredAt)
    }

    private static func normalized(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "es_ES"))
    }
}
