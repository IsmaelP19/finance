//
//  RecurringMovementService.swift
//  Finance
//
//  Created by OpenCode on 17/02/2026.
//

import Foundation
import SwiftData

enum PendingRecurringMovementStatus {
    case overdue
    case dueToday
    case upcoming

    var priority: Int {
        switch self {
        case .overdue:
            return 0
        case .dueToday:
            return 1
        case .upcoming:
            return 2
        }
    }

    var displayName: String {
        switch self {
        case .overdue:
            return "Vencido"
        case .dueToday:
            return "Hoy"
        case .upcoming:
            return "Próximo"
        }
    }
}

struct PendingRecurringMovement: Identifiable {
    let rule: RecurringMovement
    let dueDate: Date
    let status: PendingRecurringMovementStatus

    var id: String {
        "\(rule.id.uuidString)-\(Int(dueDate.timeIntervalSince1970))"
    }

    /// Se anotará sola al llegar el día: no requiere nada del usuario.
    var isScheduledAutomatically: Bool {
        rule.registersAutomatically && status == .upcoming
    }
}

struct SkippedRecurringOccurrence: Identifiable {
    let rule: RecurringMovement
    let dueDate: Date

    var id: String {
        "\(rule.id.uuidString)-\(Int(dueDate.timeIntervalSince1970))"
    }
}

enum RecurringMovementServiceError: LocalizedError {
    case invalidAmount
    case missingAccount
    case sameAccounts
    case inactiveAccount
    case occurrenceAlreadyResolved
    case occurrenceNotSkipped
    case recurrenceNotActive
    case recurrenceNotPaused

    var errorDescription: String? {
        switch self {
        case .invalidAmount:
            return "El importe debe ser mayor que cero."
        case .missingAccount:
            return "La cuenta asociada ya no está disponible. Edita la recurrencia para continuar."
        case .sameAccounts:
            return "La cuenta de origen y la de destino no pueden ser la misma."
        case .inactiveAccount:
            return "La cuenta asociada está archivada. Finaliza o edita la recurrencia para continuar."
        case .occurrenceAlreadyResolved:
            return "Esta ocurrencia ya estaba confirmada u omitida."
        case .occurrenceNotSkipped:
            return "Esta ocurrencia no está omitida."
        case .recurrenceNotActive:
            return "Solo se puede pausar una recurrencia activa y abierta."
        case .recurrenceNotPaused:
            return "Solo se puede reactivar una recurrencia pausada."
        }
    }
}

enum RecurringMovementService {
    private struct OccurrenceKey: Hashable {
        let ruleID: UUID
        let date: Date
    }

    nonisolated static var recurrenceCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "es_ES")
        calendar.timeZone = .autoupdatingCurrent
        return calendar
    }

    static func skippedOccurrences(
        for rules: [RecurringMovement],
        calendar: Calendar = recurrenceCalendar
    ) -> [SkippedRecurringOccurrence] {
        rules
            .flatMap { rule in
                rule.skippedOccurrenceDates.map { skippedDate in
                    SkippedRecurringOccurrence(
                        rule: rule,
                        dueDate: calendar.startOfDay(for: skippedDate)
                    )
                }
            }
            .sorted { lhs, rhs in
                if lhs.dueDate != rhs.dueDate {
                    return lhs.dueDate > rhs.dueDate
                }
                return lhs.rule.id.uuidString < rhs.rule.id.uuidString
            }
    }

    /// - Parameter lookbackDays: días atrás en los que se buscan vencidos, además
    ///   del mes en curso que siempre se incluye.
    static func pendingMovements(
        for rules: [RecurringMovement],
        confirmedMovements: [Movement],
        now: Date = Date(),
        horizonDays: Int = 90,
        lookbackDays: Int = 0,
        calendar: Calendar = recurrenceCalendar
    ) -> [PendingRecurringMovement] {
        let today = calendar.startOfDay(for: now)
        let pendingInterval = pendingWindow(
            for: now, horizonDays: horizonDays, lookbackDays: lookbackDays, calendar: calendar
        )

        let confirmedOccurrences = Set(
            confirmedMovements.compactMap { movement -> OccurrenceKey? in
                guard let ruleID = movement.recurringRuleId else { return nil }
                let scheduledDate = movement.recurringScheduledAt ?? movement.occurredAt
                return OccurrenceKey(
                    ruleID: ruleID,
                    date: calendar.startOfDay(for: scheduledDate)
                )
            }
        )
        var pending: [PendingRecurringMovement] = []

        for rule in rules {
            guard rule.isActive || rule.endDate != nil else { continue }
            guard rule.hasActiveAccounts else { continue }
            let skippedOccurrences = Set(
                rule.skippedOccurrenceDates.map { calendar.startOfDay(for: $0) }
            )

            let dueDates = dueDates(of: rule, in: pendingInterval, calendar: calendar)

            for dueDate in dueDates {
                let occurrenceKey = OccurrenceKey(ruleID: rule.id, date: dueDate)
                guard !confirmedOccurrences.contains(occurrenceKey) else {
                    continue
                }
                guard !skippedOccurrences.contains(dueDate) else {
                    continue
                }

                let status: PendingRecurringMovementStatus
                if dueDate < today {
                    status = .overdue
                } else if calendar.isDate(dueDate, inSameDayAs: today) {
                    status = .dueToday
                } else {
                    status = .upcoming
                }

                pending.append(PendingRecurringMovement(rule: rule, dueDate: dueDate, status: status))
            }
        }

        return pending.sorted { lhs, rhs in
            if lhs.status.priority != rhs.status.priority {
                return lhs.status.priority < rhs.status.priority
            }
            return lhs.dueDate < rhs.dueDate
        }
    }

    static func dueDates(
        of rule: RecurringMovement,
        in interval: DateInterval,
        calendar: Calendar = recurrenceCalendar
    ) -> [Date] {
        let normalizedStart = calendar.startOfDay(for: rule.startDate)
        guard normalizedStart < interval.end else { return [] }

        let normalizedRuleEnd = rule.endDate.map { calendar.startOfDay(for: $0) }
        if let normalizedRuleEnd, normalizedRuleEnd < interval.start {
            return []
        }

        var dueDates: [Date] = []
        let maxIterations = 10000
        let firstRelevantDate = max(interval.start, normalizedStart)
        var occurrenceIndex = firstOccurrenceIndex(
            onOrAfter: firstRelevantDate,
            frequency: rule.frequency,
            startDate: normalizedStart,
            anchorDay: rule.dayOfMonth,
            calendar: calendar
        )

        // Keep the historical iteration cap while skipping occurrences that
        // are necessarily before the requested interval.
        guard occurrenceIndex < maxIterations else { return [] }

        while occurrenceIndex < maxIterations {
            guard let candidate = dateForOccurrence(
                at: occurrenceIndex,
                frequency: rule.frequency,
                startDate: normalizedStart,
                anchorDay: rule.dayOfMonth,
                calendar: calendar
            ) else {
                break
            }

            if candidate >= interval.end {
                break
            }

            if let normalizedRuleEnd, candidate > normalizedRuleEnd {
                break
            }

            if candidate >= firstRelevantDate {
                dueDates.append(candidate)
            }

            occurrenceIndex += 1
        }

        return dueDates
    }

    private static func firstOccurrenceIndex(
        onOrAfter date: Date,
        frequency: RecurringMovementFrequency,
        startDate: Date,
        anchorDay: Int,
        calendar: Calendar
    ) -> Int {
        let estimatedIndex: Int

        switch frequency {
        case .weekly:
            let days = calendar.dateComponents([.day], from: startDate, to: date).day ?? 0
            estimatedIndex = days / 7
        case .monthly:
            let startComponents = calendar.dateComponents([.year, .month], from: startDate)
            let targetComponents = calendar.dateComponents([.year, .month], from: date)
            estimatedIndex =
                ((targetComponents.year ?? startComponents.year ?? 0) - (startComponents.year ?? 0)) * 12
                + (targetComponents.month ?? startComponents.month ?? 0) - (startComponents.month ?? 0)
        case .yearly:
            estimatedIndex =
                (calendar.component(.year, from: date) - calendar.component(.year, from: startDate))
        }

        var index = max(estimatedIndex, 0)

        while index > 0,
              let previousDate = dateForOccurrence(
                  at: index - 1,
                  frequency: frequency,
                  startDate: startDate,
                  anchorDay: anchorDay,
                  calendar: calendar
              ),
              previousDate >= date {
            index -= 1
        }

        while let occurrenceDate = dateForOccurrence(
            at: index,
            frequency: frequency,
            startDate: startDate,
            anchorDay: anchorDay,
            calendar: calendar
        ), occurrenceDate < date {
            index += 1
        }

        return index
    }

    private static func pendingWindow(
        for date: Date,
        horizonDays: Int,
        lookbackDays: Int,
        calendar: Calendar
    ) -> DateInterval {
        let startComponents = calendar.dateComponents([.year, .month], from: date)
        let monthStart = calendar.date(from: startComponents) ?? calendar.startOfDay(for: date)
        let reference = calendar.startOfDay(for: date)
        let start = min(
            monthStart,
            calendar.date(byAdding: .day, value: -max(lookbackDays, 0), to: reference) ?? monthStart
        )
        let safeHorizonDays = max(horizonDays, 1)
        let end = calendar.date(byAdding: .day, value: safeHorizonDays, to: reference) ?? date
        return DateInterval(start: start, end: end)
    }

    private static func dateForOccurrence(
        at index: Int,
        frequency: RecurringMovementFrequency,
        startDate: Date,
        anchorDay: Int,
        calendar: Calendar
    ) -> Date? {
        guard index >= 0 else { return nil }

        switch frequency {
        case .weekly:
            return calendar.date(byAdding: .day, value: index * 7, to: startDate)
        case .monthly:
            guard let targetMonth = calendar.date(byAdding: .month, value: index, to: startDate) else {
                return nil
            }
            return anchoredDate(
                in: targetMonth,
                month: calendar.component(.month, from: targetMonth),
                day: anchorDay,
                calendar: calendar
            )
        case .yearly:
            guard let targetYear = calendar.date(byAdding: .year, value: index, to: startDate) else {
                return nil
            }
            return anchoredDate(
                in: targetYear,
                month: calendar.component(.month, from: startDate),
                day: anchorDay,
                calendar: calendar
            )
        }
    }

    private static func anchoredDate(
        in referenceDate: Date,
        month: Int,
        day: Int,
        calendar: Calendar
    ) -> Date? {
        var components = calendar.dateComponents([.era, .year], from: referenceDate)
        components.month = month
        components.day = 1

        guard let firstDay = calendar.date(from: components),
              let validDays = calendar.range(of: .day, in: .month, for: firstDay) else {
            return nil
        }

        components.day = min(max(day, validDays.lowerBound), validDays.upperBound - 1)
        return calendar.date(from: components).map { calendar.startOfDay(for: $0) }
    }

    static func isOccurrenceConfirmed(
        ruleID: UUID,
        dueDate: Date,
        movements: [Movement],
        calendar: Calendar = recurrenceCalendar
    ) -> Bool {
        confirmedMovement(
            ruleID: ruleID,
            dueDate: dueDate,
            movements: movements,
            calendar: calendar
        ) != nil
    }

    static func confirmedMovement(
        ruleID: UUID,
        dueDate: Date,
        movements: [Movement],
        calendar: Calendar = recurrenceCalendar
    ) -> Movement? {
        movements.first { movement in
            guard movement.recurringRuleId == ruleID else { return false }
            if let scheduled = movement.recurringScheduledAt {
                return calendar.isDate(scheduled, inSameDayAs: dueDate)
            }
            return calendar.isDate(movement.occurredAt, inSameDayAs: dueDate)
        }
    }

    static func isOccurrenceSkipped(
        rule: RecurringMovement,
        dueDate: Date,
        calendar: Calendar = recurrenceCalendar
    ) -> Bool {
        rule.skippedOccurrenceDates.contains { skippedDate in
            calendar.isDate(skippedDate, inSameDayAs: dueDate)
        }
    }

    static func effectiveAmount(
        rule: RecurringMovement,
        dueDate: Date,
        movements: [Movement],
        calendar: Calendar = recurrenceCalendar
    ) -> Decimal {
        confirmedMovement(
            ruleID: rule.id,
            dueDate: dueDate,
            movements: movements,
            calendar: calendar
        )?.amount ?? rule.amount
    }

    @MainActor
    static func confirmOccurrence(
        rule: RecurringMovement,
        dueDate: Date,
        amount: Decimal,
        applyToFuture: Bool,
        currencyCode: String,
        occurredAt: Date = Date(),
        in modelContext: ModelContext,
        calendar: Calendar = recurrenceCalendar
    ) throws -> Movement {
        guard amount > 0 else {
            throw RecurringMovementServiceError.invalidAmount
        }
        guard let account = rule.account else {
            throw RecurringMovementServiceError.missingAccount
        }
        if rule.type == .transfer {
            guard let destination = rule.destinationAccount else {
                throw RecurringMovementServiceError.missingAccount
            }
            guard destination.id != account.id else {
                throw RecurringMovementServiceError.sameAccounts
            }
        }
        guard rule.hasActiveAccounts else {
            throw RecurringMovementServiceError.inactiveAccount
        }

        let movements = try modelContext.fetch(FetchDescriptor<Movement>())
        guard !isOccurrenceConfirmed(
            ruleID: rule.id,
            dueDate: dueDate,
            movements: movements,
            calendar: calendar
        ), !isOccurrenceSkipped(rule: rule, dueDate: dueDate, calendar: calendar) else {
            throw RecurringMovementServiceError.occurrenceAlreadyResolved
        }

        let movementRule: RecurringMovement
        if applyToFuture {
            movementRule = ruleForFutureChanges(
                from: rule,
                boundaryDate: dueDate,
                movements: movements,
                in: modelContext,
                calendar: calendar
            )
            movementRule.amount = amount
        } else {
            movementRule = rule
        }

        account.currency = currencyCode
        switch movementRule.type {
        case .expense:
            account.balance -= amount
        case .income:
            account.balance += amount
        case .transfer:
            applyTransfer(of: amount, from: account, to: movementRule.destinationAccount, currencyCode: currencyCode)
        }
        account.updatedAt = Date()

        let movement = Movement(
            concept: movementRule.concept,
            amount: amount,
            type: movementRule.type,
            occurredAt: occurredAt,
            account: account,
            destinationAccount: movementRule.type == .transfer ? movementRule.destinationAccount : nil,
            category: movementRule.type == .transfer ? nil : movementRule.category,
            notes: movementRule.notes,
            resultingBalance: account.balance,
            recurringRuleId: movementRule.id,
            recurringScheduledAt: calendar.startOfDay(for: dueDate)
        )

        movement.debtId = movementRule.debtId
        modelContext.insert(movement)
        movementRule.updatedAt = Date()
        _ = try MovementBalanceService.rebuild(in: modelContext)
        try modelContext.save()
        return movement
    }

    private static func applyTransfer(
        of amount: Decimal,
        from source: BankAccount,
        to destination: BankAccount?,
        currencyCode: String
    ) {
        let sourceInvested = source.effectiveInvestedAmount
        source.balance -= amount
        if source.isInvestmentAccount {
            source.investedAmount = max(0, sourceInvested - amount)
        }
        guard let destination else { return }
        let destinationInvested = destination.effectiveInvestedAmount
        destination.currency = currencyCode
        destination.balance += amount
        if destination.isInvestmentAccount {
            destination.investedAmount = destinationInvested + amount
        }
        destination.updatedAt = Date()
    }

    @MainActor
    static func skipOccurrence(
        rule: RecurringMovement,
        dueDate: Date,
        in modelContext: ModelContext,
        calendar: Calendar = recurrenceCalendar
    ) throws {
        let movements = try modelContext.fetch(FetchDescriptor<Movement>())
        guard !isOccurrenceConfirmed(
            ruleID: rule.id,
            dueDate: dueDate,
            movements: movements,
            calendar: calendar
        ) else {
            throw RecurringMovementServiceError.occurrenceAlreadyResolved
        }

        guard !isOccurrenceSkipped(rule: rule, dueDate: dueDate, calendar: calendar) else {
            return
        }

        rule.skippedOccurrenceDates.append(calendar.startOfDay(for: dueDate))
        rule.updatedAt = Date()
        try modelContext.save()
    }

    /// Al borrar una transferencia anotada sola se omite su fecha: si no, la app
    /// volvería a anotarla en la siguiente apertura. No guarda el contexto.
    static func skipAutomaticOccurrence(
        of movement: Movement,
        rules: [RecurringMovement],
        calendar: Calendar = recurrenceCalendar
    ) {
        guard let rule = rules.first(where: { $0.id == movement.recurringRuleId }),
              rule.registersAutomatically else { return }
        let dueDate = calendar.startOfDay(for: movement.recurringScheduledAt ?? movement.occurredAt)
        guard !isOccurrenceSkipped(rule: rule, dueDate: dueDate, calendar: calendar) else { return }
        rule.skippedOccurrenceDates.append(dueDate)
        rule.updatedAt = Date()
    }

    @MainActor
    static func restoreSkippedOccurrence(
        rule: RecurringMovement,
        dueDate: Date,
        in modelContext: ModelContext,
        calendar: Calendar = recurrenceCalendar
    ) throws {
        guard isOccurrenceSkipped(rule: rule, dueDate: dueDate, calendar: calendar) else {
            throw RecurringMovementServiceError.occurrenceNotSkipped
        }

        let normalizedDueDate = calendar.startOfDay(for: dueDate)
        rule.skippedOccurrenceDates = rule.skippedOccurrenceDates.filter { skippedDate in
            calendar.startOfDay(for: skippedDate) != normalizedDueDate
        }
        rule.updatedAt = Date()
        try modelContext.save()
    }

    @MainActor
    static func endRecurrence(
        _ rule: RecurringMovement,
        before dueDate: Date,
        in modelContext: ModelContext,
        calendar: Calendar = recurrenceCalendar
    ) throws {
        let boundary = calendar.startOfDay(for: dueDate)
        rule.endDate = calendar.date(byAdding: .day, value: -1, to: boundary)
        rule.isActive = false
        rule.updatedAt = Date()
        try modelContext.save()
    }

    @MainActor
    static func pauseRecurrence(
        _ rule: RecurringMovement,
        in modelContext: ModelContext
    ) throws {
        guard rule.isActive, rule.endDate == nil else {
            throw RecurringMovementServiceError.recurrenceNotActive
        }

        rule.isActive = false
        rule.endDate = nil
        rule.updatedAt = Date()
        try modelContext.save()
    }

    @MainActor
    static func resumeRecurrence(
        _ rule: RecurringMovement,
        in modelContext: ModelContext,
        now: Date = Date(),
        calendar: Calendar = recurrenceCalendar
    ) throws {
        guard !rule.isActive, rule.endDate == nil else {
            throw RecurringMovementServiceError.recurrenceNotPaused
        }

        if let nextOccurrenceDate = nextOccurrenceDate(
            for: rule,
            after: now,
            calendar: calendar
        ) {
            rule.startDate = nextOccurrenceDate
        }
        rule.isActive = true
        rule.updatedAt = Date()
        try modelContext.save()
    }

    private static func nextOccurrenceDate(
        for rule: RecurringMovement,
        after date: Date,
        calendar: Calendar
    ) -> Date? {
        let start = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: date)) ?? date
        let end = calendar.date(byAdding: .year, value: 2, to: start) ?? start
        return dueDates(
            of: rule,
            in: DateInterval(start: start, end: end),
            calendar: calendar
        ).first
    }

    @MainActor
    static func ruleForFutureChanges(
        from rule: RecurringMovement,
        boundaryDate: Date,
        movements: [Movement],
        in modelContext: ModelContext,
        calendar: Calendar = recurrenceCalendar
    ) -> RecurringMovement {
        let boundary = calendar.startOfDay(for: boundaryDate)
        let currentStart = calendar.startOfDay(for: rule.startDate)
        guard boundary > currentStart else {
            return rule
        }

        let previousEndDate = rule.endDate
        let previousSkippedDates = rule.skippedOccurrenceDates
        let futureRule = RecurringMovement(
            concept: rule.concept,
            amount: rule.amount,
            type: rule.type,
            frequency: rule.frequency,
            dayOfMonth: rule.dayOfMonth,
            startDate: boundary,
            endDate: previousEndDate,
            account: rule.account,
            destinationAccount: rule.destinationAccount,
            category: rule.category,
            notes: rule.notes,
            isActive: true,
            skippedOccurrenceDates: previousSkippedDates.filter {
                calendar.startOfDay(for: $0) >= boundary
            },
            autoRegisterFrom: rule.autoRegisterFrom
        )

        futureRule.debtId = rule.debtId

        rule.skippedOccurrenceDates = previousSkippedDates.filter {
            calendar.startOfDay(for: $0) < boundary
        }
        rule.endDate = calendar.date(byAdding: .day, value: -1, to: boundary)
        rule.isActive = false
        rule.updatedAt = Date()

        for movement in movements where movement.recurringRuleId == rule.id {
            let scheduledDate = movement.recurringScheduledAt ?? movement.occurredAt
            if calendar.startOfDay(for: scheduledDate) >= boundary {
                movement.recurringRuleId = futureRule.id
                movement.updatedAt = Date()
            }
        }

        modelContext.insert(futureRule)
        return futureRule
    }
}
