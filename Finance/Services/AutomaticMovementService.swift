//
//  AutomaticMovementService.swift
//  Finance
//

import Foundation
import SwiftData

/// Anota los gastos, ingresos y transferencias recurrentes que el usuario ha marcado
/// como automáticos, porque su banco ya los hace solos. La app no mueve dinero: solo refleja lo que hace el banco. iOS no asegura
/// ejecutar código un día concreto, así que se anotan al abrir la app con la fecha
/// que correspondía.
@MainActor
enum AutomaticMovementService {
    /// Movimiento ya apuntado, a mano o desde Wallet, que podría ser el que toca anotar.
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
        /// Movimientos que no se pudieron anotar. Siguen pendientes.
        var failedConcepts: [String] = []
    }

    /// Días de margen, antes y después, para reconocer un movimiento ya apuntado.
    static let duplicateToleranceDays = 4

    static func registerDueMovements(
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
        let debts = Dictionary(
            try modelContext.fetch(FetchDescriptor<Debt>()).map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )

        let due = rules.flatMap { rule -> [(rule: RecurringMovement, date: Date)] in
            let start = calendar.startOfDay(for: rule.autoRegisterFrom ?? today)
            guard start < tomorrow else { return [] }
            return RecurringMovementService.dueDates(
                of: rule, in: DateInterval(start: start, end: tomorrow), calendar: calendar
            )
            .filter { !isFinalInstallment(of: rule, dueDate: $0, debts: debts, calendar: calendar) }
            .map { (rule, $0) }
        }.sorted { $0.date < $1.date }

        for (rule, dueDate) in due {
            guard !RecurringMovementService.isOccurrenceConfirmed(
                ruleID: rule.id, dueDate: dueDate, movements: movements, calendar: calendar
            ), !RecurringMovementService.isOccurrenceSkipped(rule: rule, dueDate: dueDate, calendar: calendar) else {
                continue
            }

            if let match = matchingMovement(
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
                    "AutomaticMovementService.register failed error=\(error.localizedDescription)"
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

    /// El movimiento ya apuntado pasa a ser el de esa fecha. No cambia saldos.
    static func link(
        _ duplicate: PossibleDuplicate,
        in modelContext: ModelContext,
        calendar: Calendar = RecurringMovementService.recurrenceCalendar
    ) throws {
        duplicate.movement.recurringRuleId = duplicate.rule.id
        duplicate.movement.debtId = duplicate.rule.debtId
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

    /// La última cuota puede llevar otro importe, así que la confirma el usuario.
    private static func isFinalInstallment(
        of rule: RecurringMovement,
        dueDate: Date,
        debts: [UUID: Debt],
        calendar: Calendar
    ) -> Bool {
        guard let debtID = rule.debtId, let debt = debts[debtID] else { return false }
        return calendar.compare(dueDate, to: debt.finalPaymentDate, toGranularity: .month) != .orderedAscending
    }

    private static func matchingMovement(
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
                $0.type == rule.type
                    && $0.recurringRuleId == nil
                    && $0.debtId == nil
                    && $0.reimbursementForId == nil
                    && $0.amount == rule.amount
                    && $0.account?.id == rule.account?.id
                    && (rule.type != .transfer || $0.destinationAccount?.id == rule.destinationAccount?.id)
                    && !excludedIDs.contains($0.id)
                    && distance($0) <= duplicateToleranceDays
            }
            .min { distance($0) < distance($1) }
    }
}
