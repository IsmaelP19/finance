//
//  AutomaticTransferService.swift
//  Finance
//

import Foundation
import SwiftData

/// Anota las transferencias recurrentes que el usuario ya tiene programadas en su
/// banco. La app no mueve dinero: solo refleja lo que hace el banco. iOS no asegura
/// ejecutar código un día concreto, así que se anotan al abrir la app con la fecha
/// que correspondía.
@MainActor
enum AutomaticTransferService {
    /// Transferencia ya apuntada a mano que podría ser la misma que toca anotar.
    struct PossibleDuplicate: Identifiable {
        let rule: RecurringMovement
        let dueDate: Date
        let movement: Movement

        var id: String {
            "\(rule.id.uuidString)-\(Int(dueDate.timeIntervalSince1970))"
        }
    }

    struct Outcome {
        var registered: [Movement] = []
        var possibleDuplicates: [PossibleDuplicate] = []
        /// Transferencias que no se pudieron anotar. Siguen pendientes.
        var failedConcepts: [String] = []
    }

    /// Días de margen, antes y después, para reconocer una transferencia apuntada a mano.
    static let duplicateToleranceDays = 4

    static func registerDueTransfers(
        currencyCode: String,
        in modelContext: ModelContext,
        now: Date = Date(),
        calendar: Calendar = RecurringMovementService.recurrenceCalendar
    ) throws -> Outcome {
        var outcome = Outcome()
        let rules = try modelContext.fetch(FetchDescriptor<RecurringMovement>())
            .filter { $0.registersAutomatically && $0.hasActiveAccounts && ($0.isActive || $0.endDate != nil) }
        guard !rules.isEmpty else { return outcome }

        let today = calendar.startOfDay(for: now)
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: today) ?? now
        var movements = try modelContext.fetch(FetchDescriptor<Movement>())

        let due = rules.flatMap { rule -> [(rule: RecurringMovement, date: Date)] in
            let start = calendar.startOfDay(for: rule.autoRegisterFrom ?? today)
            guard start < tomorrow else { return [] }
            return RecurringMovementService.dueDates(
                of: rule, in: DateInterval(start: start, end: tomorrow), calendar: calendar
            ).map { (rule, $0) }
        }.sorted { $0.date < $1.date }

        for (rule, dueDate) in due {
            guard !RecurringMovementService.isOccurrenceConfirmed(
                ruleID: rule.id, dueDate: dueDate, movements: movements, calendar: calendar
            ), !RecurringMovementService.isOccurrenceSkipped(rule: rule, dueDate: dueDate, calendar: calendar) else {
                continue
            }

            if let match = matchingManualTransfer(
                for: rule, dueDate: dueDate, in: movements,
                excluding: Set(outcome.possibleDuplicates.map(\.movement.id)), calendar: calendar
            ) {
                outcome.possibleDuplicates.append(
                    PossibleDuplicate(rule: rule, dueDate: dueDate, movement: match)
                )
                continue
            }

            do {
                let movement = try register(
                    rule: rule, dueDate: dueDate, currencyCode: currencyCode,
                    in: modelContext, now: now, calendar: calendar
                )
                movements.append(movement)
                outcome.registered.append(movement)
            } catch {
                modelContext.rollback()
                outcome.failedConcepts.append(rule.concept)
                CrashReportService.shared.recordDiagnosticEvent(
                    "AutomaticTransferService.register failed error=\(error.localizedDescription)"
                )
            }
        }
        return outcome
    }

    static func register(
        rule: RecurringMovement,
        dueDate: Date,
        currencyCode: String,
        in modelContext: ModelContext,
        now: Date = Date(),
        calendar: Calendar = RecurringMovementService.recurrenceCalendar
    ) throws -> Movement {
        // A mediodía para que un cambio de zona horaria no la mueva de día.
        let noon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: dueDate) ?? dueDate
        return try RecurringMovementService.confirmOccurrence(
            rule: rule,
            dueDate: dueDate,
            amount: rule.amount,
            applyToFuture: false,
            currencyCode: currencyCode,
            occurredAt: min(noon, now),
            in: modelContext,
            calendar: calendar
        )
    }

    /// La transferencia apuntada a mano pasa a ser la de esa fecha. No cambia saldos.
    static func link(
        _ duplicate: PossibleDuplicate,
        in modelContext: ModelContext,
        calendar: Calendar = RecurringMovementService.recurrenceCalendar
    ) throws {
        duplicate.movement.recurringRuleId = duplicate.rule.id
        duplicate.movement.recurringScheduledAt = calendar.startOfDay(for: duplicate.dueDate)
        duplicate.movement.updatedAt = Date()
        duplicate.rule.updatedAt = Date()
        try modelContext.save()
    }

    static func setAutomatic(
        _ isAutomatic: Bool,
        for rule: RecurringMovement,
        from dueDate: Date,
        in modelContext: ModelContext,
        calendar: Calendar = RecurringMovementService.recurrenceCalendar
    ) throws {
        rule.autoRegisterFrom = isAutomatic ? calendar.startOfDay(for: dueDate) : nil
        rule.updatedAt = Date()
        try modelContext.save()
    }

    private static func matchingManualTransfer(
        for rule: RecurringMovement,
        dueDate: Date,
        in movements: [Movement],
        excluding excludedIDs: Set<UUID>,
        calendar: Calendar
    ) -> Movement? {
        func distance(_ movement: Movement) -> Int {
            abs(calendar.dateComponents(
                [.day], from: dueDate, to: calendar.startOfDay(for: movement.occurredAt)
            ).day ?? .max)
        }
        return movements
            .filter {
                $0.type == .transfer
                    && $0.recurringRuleId == nil
                    && $0.amount == rule.amount
                    && $0.account?.id == rule.account?.id
                    && $0.destinationAccount?.id == rule.destinationAccount?.id
                    && !excludedIDs.contains($0.id)
                    && distance($0) <= duplicateToleranceDays
            }
            .min { distance($0) < distance($1) }
    }
}
