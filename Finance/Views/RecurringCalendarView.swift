//
//  RecurringCalendarView.swift
//  Finance
//
//  Created by OpenCode on 18/02/2026.
//

import SwiftUI
import SwiftData
import Combine

/// De menos a más urgente: un día con varios pagos muestra el estado más alto.
private enum RecurringCalendarStatus: Int, CaseIterable {
    case skipped
    case confirmed
    case pending
    case overdue

    var title: String {
        switch self {
        case .skipped: return "Omitido"
        case .confirmed: return "Confirmado"
        case .pending: return "Pendiente"
        case .overdue: return "Vencido"
        }
    }

    var color: Color {
        switch self {
        case .skipped: return .secondary
        case .confirmed: return .green
        case .pending: return .financeAccent
        case .overdue: return .orange
        }
    }
}

private struct RecurringCalendarOccurrence: Identifiable {
    let rule: RecurringMovement
    let dueDate: Date
    let confirmedMovement: Movement?
    let isSkipped: Bool
    /// Solo en las cuotas de una deuda, donde la última puede ser distinta.
    var amountDue: Decimal?

    var isConfirmed: Bool {
        confirmedMovement != nil
    }

    var effectiveAmount: Decimal {
        confirmedMovement?.amount ?? amountDue ?? rule.amount
    }

    var id: String {
        "\(rule.id.uuidString)-\(Int(dueDate.timeIntervalSince1970))"
    }
}

private struct RecurringOccurrenceKey: Hashable {
    let ruleID: UUID
    let date: Date
}

private struct RecurringOccurrenceIntervalKey: Hashable {
    let start: Date
    let end: Date
    let includeConfirmed: Bool
}

private struct RecurringOccurrenceDataRevision: Equatable {
    let externalModelChangeGeneration: Int
    let movementCount: Int
    let latestMovementID: UUID?
    let latestMovementUpdatedAt: Date?
    let recurringCount: Int
    let latestRecurringID: UUID?
    let latestRecurringUpdatedAt: Date?
    let accountCount: Int
    let latestAccountID: UUID?
    let latestAccountUpdatedAt: Date?
}

private struct RecurringOccurrenceIndex {
    var movementsByRuleID: [UUID: [Movement]] = [:]
    var confirmedMovements: [RecurringOccurrenceKey: Movement] = [:]
    var skippedDatesByRuleID: [UUID: Set<Date>] = [:]
}

private final class RecurringOccurrenceIndexCache {
    var index: RecurringOccurrenceIndex?
    var revision: RecurringOccurrenceDataRevision?
    var occurrencesByInterval: [RecurringOccurrenceIntervalKey: [RecurringCalendarOccurrence]] = [:]
}

struct RecurringCalendarView: View {
    /// Día solicitado desde un aviso; se consume al mostrarlo.
    @Binding var navigationDate: Date?

    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(AppCurrency.storageKey) private var appCurrencyCode = AppCurrency.fallbackCode
    @AppStorage(HideBalances.storageKey) private var hideBalances = false
    @Query(sort: \RecurringMovement.updatedAt, order: .reverse) private var recurringMovements: [RecurringMovement]
    @Query(sort: \Movement.updatedAt, order: .reverse) private var movements: [Movement]
    @Query(sort: \BankAccount.updatedAt, order: .reverse) private var accounts: [BankAccount]

    @State private var selectedDate: Date = Date()
    @State private var showingDateJump = false
    @State private var showingActionAlert = false
    @State private var actionAlertMessage = ""
    @State private var occurrenceToEditAmount: RecurringCalendarOccurrence?
    @State private var movementToEdit: Movement?
    @State private var occurrenceToManage: RecurringCalendarOccurrence?
    @State private var showingOccurrenceActions = false
    @State private var occurrenceToRestore: RecurringCalendarOccurrence?
    @State private var showingRestoreOccurrenceConfirmation = false
    @State private var showingPausedRecurringMovements = false
    @State private var showingSkippedRecurringOccurrences = false
    @State private var occurrenceIndexCache = RecurringOccurrenceIndexCache()
    // Bumped by the external save notification so imports/syncs invalidate the
    // index even when replacement rows happen to retain the same timestamps.
    @State private var externalModelChangeGeneration = 0

    private var recurringCalendar: Calendar {
        RecurringMovementService.recurrenceCalendar
    }

    /// El mes visible siempre es el del día elegido.
    private var visibleMonth: Date { monthStart(for: selectedDate) }

    private var selectedDateOccurrences: [RecurringCalendarOccurrence] {
        occurrences(in: days(1, from: selectedDate), includeConfirmed: true)
    }

    /// Pendientes de los 90 días siguientes al elegido, sin repetir los de ese día.
    private var laterOccurrences: [RecurringCalendarOccurrence] {
        let nextDay = days(1, from: selectedDate).end
        return Array(occurrences(in: days(90, from: nextDay), includeConfirmed: false).prefix(12))
    }

    private var visibleMonthOccurrences: [RecurringCalendarOccurrence] {
        let end = recurringCalendar.date(byAdding: .month, value: 1, to: visibleMonth) ?? visibleMonth
        return occurrences(in: DateInterval(start: visibleMonth, end: end), includeConfirmed: true)
    }

    private func days(_ count: Int, from date: Date) -> DateInterval {
        let start = recurringCalendar.startOfDay(for: date)
        let end = recurringCalendar.date(byAdding: .day, value: count, to: start) ?? start
        return DateInterval(start: start, end: end)
    }

    private var occurrenceDataRevision: RecurringOccurrenceDataRevision {
        // Every editor/service mutation that affects occurrence resolution also
        // bumps updatedAt. Reading the count and newest revision is O(1) and
        // invalidates the full cache without hashing all model fields per body.
        RecurringOccurrenceDataRevision(
            externalModelChangeGeneration: externalModelChangeGeneration,
            movementCount: movements.count,
            latestMovementID: movements.first?.id,
            latestMovementUpdatedAt: movements.first?.updatedAt,
            recurringCount: recurringMovements.count,
            latestRecurringID: recurringMovements.first?.id,
            latestRecurringUpdatedAt: recurringMovements.first?.updatedAt,
            accountCount: accounts.count,
            latestAccountID: accounts.first?.id,
            latestAccountUpdatedAt: accounts.first?.updatedAt
        )
    }

    private func refreshOccurrenceIndexIfNeeded() {
        let revision = occurrenceDataRevision
        guard occurrenceIndexCache.revision != revision else { return }

        var index = RecurringOccurrenceIndex()
        for movement in movements {
            guard let ruleID = movement.recurringRuleId else { continue }
            index.movementsByRuleID[ruleID, default: []].append(movement)

            let scheduledDate = movement.recurringScheduledAt ?? movement.occurredAt
            let key = RecurringOccurrenceKey(
                ruleID: ruleID,
                date: recurringCalendar.startOfDay(for: scheduledDate)
            )
            // Prefer the same newest-occurrence ordering used by the movement list
            // when malformed data duplicates an occurrence.
            if let existing = index.confirmedMovements[key] {
                if movement.occurredAt > existing.occurredAt
                    || (movement.occurredAt == existing.occurredAt && movement.createdAt > existing.createdAt) {
                    index.confirmedMovements[key] = movement
                }
            } else {
                index.confirmedMovements[key] = movement
            }
        }

        for rule in recurringMovements {
            index.skippedDatesByRuleID[rule.id] = Set(
                rule.skippedOccurrenceDates.map { recurringCalendar.startOfDay(for: $0) }
            )
        }

        occurrenceIndexCache.index = index
        occurrenceIndexCache.revision = revision
        occurrenceIndexCache.occurrencesByInterval.removeAll(keepingCapacity: true)
    }

    private var pausedRecurringMovements: [RecurringMovement] {
        recurringMovements.filter { recurring in
            !recurring.isActive && recurring.endDate == nil && recurring.hasActiveAccounts
        }
    }

    private var skippedRecurringOccurrences: [SkippedRecurringOccurrence] {
        RecurringMovementService.skippedOccurrences(
            for: recurringMovements,
            calendar: recurringCalendar
        )
    }

    private func statusByDay(_ occurrences: [RecurringCalendarOccurrence]) -> [Date: RecurringCalendarStatus] {
        occurrences.reduce(into: [:]) { result, occurrence in
            let day = recurringCalendar.startOfDay(for: occurrence.dueDate)
            let status = status(for: occurrence)
            if let current = result[day], current.rawValue >= status.rawValue { return }
            result[day] = status
        }
    }

    private func showDay(_ date: Date) {
        selectedDate = recurringCalendar.startOfDay(for: date)
    }

    private func moveMonth(by value: Int) {
        guard let month = recurringCalendar.date(byAdding: .month, value: value, to: visibleMonth) else { return }
        let isCurrentMonth = recurringCalendar.isDate(month, equalTo: Date(), toGranularity: .month)
        showDay(isCurrentMonth ? Date() : month)
    }

    private func monthStart(for date: Date) -> Date {
        recurringCalendar.date(
            from: recurringCalendar.dateComponents([.year, .month], from: date)
        ) ?? recurringCalendar.startOfDay(for: date)
    }

    var body: some View {
        NavigationStack {
            List {
                calendarSection
                selectedDaySection
                laterSection
                resolvedSection
            }
            .financeFormContainer()
            .navigationTitle("Calendario")
            .onAppear {
                invalidateOccurrenceCache()
                refreshOccurrenceIndexIfNeeded()
                if let navigationDate {
                    showDay(navigationDate)
                    self.navigationDate = nil
                }
            }
            .onChange(of: navigationDate) { _, newValue in
                guard let newValue else { return }
                navigationDate = nil
                showDay(newValue)
            }
            .onChange(of: occurrenceDataRevision) { _, _ in
                refreshOccurrenceIndexIfNeeded()
            }
            .onChange(of: scenePhase) { _, newPhase in
                guard newPhase == .active else { return }
                // Imports/restores can replace rows while the view remains in
                // memory; rebuild when the app becomes active again.
                invalidateOccurrenceCache()
                refreshOccurrenceIndexIfNeeded()
            }
            .onReceive(
                NotificationCenter.default.publisher(
                    for: ModelContext.didSave
                )
                .receive(on: RunLoop.main)
            ) { notification in
                // ModelContext.didSave identifies the originating context, so
                // ignore unrelated stores while still catching imports/syncs
                // that save through this view's context. scenePhase remains the
                // fallback for replacement paths that emit no save notification.
                guard let savedContext = notification.object as? ModelContext,
                      savedContext == modelContext else { return }
                externalModelChangeGeneration &+= 1
                invalidateOccurrenceCache()
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        hideBalances.toggle()
                    } label: {
                        Image(systemName: hideBalances ? "eye.slash" : "eye")
                            .financeToolbarIconStyle()
                    }
                    .accessibilityLabel(hideBalances ? "Mostrar saldos" : "Ocultar saldos")
                }

                if !recurringCalendar.isDateInToday(selectedDate) {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Hoy") { showDay(Date()) }
                            .accessibilityLabel("Ir a hoy")
                    }
                }
            }
            .sheet(isPresented: $showingDateJump) {
                RecurringCalendarDateJumpSheet(date: selectedDate, onSelect: showDay)
            }
            .sheet(item: $occurrenceToEditAmount) { occurrence in
                amountEditor(for: occurrence)
            }
            .sheet(item: $movementToEdit, onDismiss: invalidateOccurrenceCache) { movement in
                AddMovementView(movementToEdit: movement)
            }
            .sheet(isPresented: $showingPausedRecurringMovements, onDismiss: invalidateOccurrenceCache) {
                PausedRecurringMovementsSheet(
                    currencyCode: appCurrencyCode,
                    hideBalances: hideBalances
                )
            }
            .sheet(isPresented: $showingSkippedRecurringOccurrences, onDismiss: invalidateOccurrenceCache) {
                SkippedRecurringMovementsSheet(
                    currencyCode: appCurrencyCode,
                    hideBalances: hideBalances
                )
            }
            .confirmationDialog(
                "Gestionar recurrencia",
                isPresented: $showingOccurrenceActions,
                titleVisibility: .visible,
                presenting: occurrenceToManage
            ) { occurrence in
                occurrenceManagementActions(for: occurrence)
            } message: { occurrence in
                occurrenceManagementMessage(for: occurrence)
            }
            .confirmationDialog(
                "¿Restaurar ocurrencia?",
                isPresented: $showingRestoreOccurrenceConfirmation,
                titleVisibility: .visible,
                presenting: occurrenceToRestore
            ) { occurrence in
                Button("Restaurar") {
                    restoreSkippedOccurrence(occurrence)
                }
                Button("Cancelar", role: .cancel) {}
            } message: { occurrence in
                if occurrence.rule.isActive || occurrence.rule.endDate != nil {
                    Text("\(occurrence.rule.concept) volverá a aparecer como pendiente el \(occurrence.dueDate.asSpanishShortDate()).")
                } else {
                    Text("Se quitará la omisión de \(occurrence.rule.concept), pero la recurrencia está pausada y esta ocurrencia puede dejar de aparecer.")
                }
            }
            .alert("Acción no disponible", isPresented: $showingActionAlert) {
                Button("Aceptar", role: .cancel) {}
            } message: {
                actionAlertText
            }
        }
    }

    private func amountEditor(for occurrence: RecurringCalendarOccurrence) -> some View {
        RecurringOccurrenceAmountEditor(
            concept: occurrence.rule.concept,
            scheduledDate: occurrence.dueDate,
            suggestedAmount: occurrence.effectiveAmount,
            currencyCode: appCurrencyCode
        ) { amount, applyToFuture in
            try confirmOccurrenceWithAmount(
                occurrence,
                amount: amount,
                applyToFuture: applyToFuture
            )
        }
    }

    private var calendarSection: some View {
        let occurrences = visibleMonthOccurrences
        let expenses = occurrences.filter { $0.rule.type == .expense && !$0.isSkipped }
        let incomes = occurrences.filter { $0.rule.type == .income && !$0.isSkipped }

        return Section {
            RecurringMonthCalendar(
                month: visibleMonth,
                selectedDate: selectedDate,
                statusByDay: statusByDay(occurrences),
                calendar: recurringCalendar,
                onSelect: showDay,
                onMoveMonth: moveMonth,
                onJump: { showingDateJump = true }
            )
            .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 12, trailing: 12))

            RecurringMonthlySummaryCard(
                expenseTotal: expenses.reduce(0) { $0 + $1.effectiveAmount },
                incomeTotal: incomes.reduce(0) { $0 + $1.effectiveAmount },
                expenseCount: expenses.count,
                currencyCode: appCurrencyCode,
                hideBalances: hideBalances
            )
        }
        .financeGlassFormSection()
    }

    private var selectedDaySection: some View {
        let occurrences = selectedDateOccurrences

        return Section {
            if occurrences.isEmpty {
                Text("Nada previsto este día")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(occurrences) { interactiveOccurrenceRow($0) }
            }
        } header: {
            FinanceGlassSectionHeader(
                title: selectedDate.formatted(
                    .dateTime.weekday(.wide).day().month(.wide).locale(Locale(identifier: "es_ES"))
                ).sentenceCased
            )
        }
        .financeGlassFormSection()
    }

    private var laterSection: some View {
        let occurrences = laterOccurrences

        return Section {
            if occurrences.isEmpty {
                Text("Nada pendiente en los 90 días siguientes")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(occurrences) { interactiveOccurrenceRow($0, showsDate: true) }
            }
        } header: {
            FinanceGlassSectionHeader(title: "Después")
        }
        .financeGlassFormSection()
    }

    @ViewBuilder
    private var resolvedSection: some View {
        let pausedCount = pausedRecurringMovements.count
        let skippedCount = skippedRecurringOccurrences.count

        if pausedCount + skippedCount > 0 {
            Section {
                if pausedCount > 0 {
                    FinanceSelectionRow("En pausa", value: "\(pausedCount)") {
                        showingPausedRecurringMovements = true
                    }
                }
                if skippedCount > 0 {
                    FinanceSelectionRow("Omitidos", value: "\(skippedCount)") {
                        showingSkippedRecurringOccurrences = true
                    }
                }
            }
            .financeGlassFormSection()
        }
    }

    private func interactiveOccurrenceRow(
        _ occurrence: RecurringCalendarOccurrence,
        showsDate: Bool = false
    ) -> some View {
        InteractiveRecurringCalendarRow(
            occurrence: occurrence,
            currencyCode: appCurrencyCode,
            hideBalances: hideBalances,
            status: status(for: occurrence),
            showsDate: showsDate,
            onConfirm: {
                confirmOccurrenceImmediately(occurrence)
            },
            onManage: {
                occurrenceToManage = occurrence
                showingOccurrenceActions = true
            },
            onEditAmount: {
                occurrenceToEditAmount = occurrence
            },
            onEditMovement: { movement in
                movementToEdit = movement
            },
            onRestoreSkipped: {
                occurrenceToRestore = occurrence
                showingRestoreOccurrenceConfirmation = true
            }
        )
    }

    @ViewBuilder
    private func occurrenceManagementActions(for occurrence: RecurringCalendarOccurrence) -> some View {
        Button("Omitir solo esta ocurrencia") {
            skipOccurrence(occurrence)
        }
        if occurrence.rule.isActive && occurrence.rule.endDate == nil {
            Button("Pausar recurrencia") {
                pauseRecurrence(occurrence)
            }
        } else if occurrence.rule.endDate == nil {
            Button("Reactivar recurrencia") {
                resumeRecurrence(occurrence)
            }
        }
        Button(occurrence.rule.automaticToggleTitle) {
            toggleAutomaticRegistration(occurrence)
        }
        Button("Finalizar recurrencia", role: .destructive) {
            endRecurrence(occurrence)
        }
        Button("Cancelar", role: .cancel) {}
    }

    private func occurrenceManagementMessage(for occurrence: RecurringCalendarOccurrence) -> Text {
        Text("\(occurrence.rule.concept) · \(occurrence.dueDate.asSpanishShortDate())")
    }

    private var actionAlertText: Text {
        Text(actionAlertMessage)
    }

    private func occurrences(in interval: DateInterval, includeConfirmed: Bool) -> [RecurringCalendarOccurrence] {
        refreshOccurrenceIndexIfNeeded()
        let intervalKey = RecurringOccurrenceIntervalKey(
            start: interval.start,
            end: interval.end,
            includeConfirmed: includeConfirmed
        )
        if let cachedOccurrences = occurrenceIndexCache.occurrencesByInterval[intervalKey] {
            return cachedOccurrences
        }

        let index = occurrenceIndexCache.index ?? RecurringOccurrenceIndex()
        var results: [RecurringCalendarOccurrence] = []

        for rule in recurringMovements {
            var dueDateSet = Set<Date>()

            if (rule.isActive && rule.hasActiveAccounts) || rule.endDate != nil {
                let scheduledDates = RecurringMovementService.dueDates(
                    of: rule,
                    in: interval,
                    calendar: recurringCalendar
                )
                dueDateSet.formUnion(scheduledDates.map { recurringCalendar.startOfDay(for: $0) })
            }

            for movement in index.movementsByRuleID[rule.id] ?? [] {
                let scheduledDate = movement.recurringScheduledAt ?? movement.occurredAt
                let normalizedDate = recurringCalendar.startOfDay(for: scheduledDate)
                if normalizedDate >= interval.start, normalizedDate < interval.end {
                    dueDateSet.insert(normalizedDate)
                }
            }

            for normalizedDate in index.skippedDatesByRuleID[rule.id] ?? [] {
                if normalizedDate >= interval.start, normalizedDate < interval.end {
                    dueDateSet.insert(normalizedDate)
                }
            }

            for dueDate in dueDateSet {
                let key = RecurringOccurrenceKey(ruleID: rule.id, date: dueDate)
                let confirmedMovement = index.confirmedMovements[key]
                let skipped = index.skippedDatesByRuleID[rule.id]?.contains(dueDate) == true

                if includeConfirmed || (confirmedMovement == nil && !skipped) {
                    results.append(
                        RecurringCalendarOccurrence(
                            rule: rule,
                            dueDate: dueDate,
                            confirmedMovement: confirmedMovement,
                            isSkipped: skipped,
                            amountDue: rule.debtId == nil || confirmedMovement != nil
                                ? nil
                                : DebtService.amountDue(for: rule, on: dueDate, in: modelContext)
                        )
                    )
                }
            }
        }

        let sortedResults = results.sorted { lhs, rhs in
            lhs.dueDate < rhs.dueDate
        }
        if occurrenceIndexCache.occurrencesByInterval.count >= 8,
           let staleKey = occurrenceIndexCache.occurrencesByInterval.keys.first {
            occurrenceIndexCache.occurrencesByInterval.removeValue(forKey: staleKey)
        }
        occurrenceIndexCache.occurrencesByInterval[intervalKey] = sortedResults
        return sortedResults
    }

    private func status(for occurrence: RecurringCalendarOccurrence) -> RecurringCalendarStatus {
        if occurrence.isConfirmed {
            return .confirmed
        }
        if occurrence.isSkipped {
            return .skipped
        }

        let today = recurringCalendar.startOfDay(for: Date())
        let dueDate = recurringCalendar.startOfDay(for: occurrence.dueDate)

        return dueDate < today ? .overdue : .pending
    }

    private func confirmOccurrenceWithAmount(
        _ occurrence: RecurringCalendarOccurrence,
        amount: Decimal,
        applyToFuture: Bool
    ) throws {
        do {
            _ = try RecurringMovementService.confirmOccurrence(
                rule: occurrence.rule,
                dueDate: occurrence.dueDate,
                amount: amount,
                applyToFuture: applyToFuture,
                currencyCode: appCurrencyCode,
                in: modelContext,
                calendar: recurringCalendar
            )
            invalidateOccurrenceCache()
            HapticFeedback.success()
        } catch {
            modelContext.rollback()
            CrashReportService.shared.recordDiagnosticEvent(
                "RecurringMovementService.confirmOccurrence failed error=\(error.localizedDescription)"
            )
            throw error
        }
    }

    private func confirmOccurrenceImmediately(_ occurrence: RecurringCalendarOccurrence) {
        do {
            try confirmOccurrenceWithAmount(occurrence, amount: occurrence.effectiveAmount, applyToFuture: false)
        } catch {
            actionAlertMessage = "No se pudo confirmar el movimiento recurrente: \(error.localizedDescription)"
            showingActionAlert = true
        }
    }

    private func skipOccurrence(_ occurrence: RecurringCalendarOccurrence) {
        do {
            try RecurringMovementService.skipOccurrence(
                rule: occurrence.rule,
                dueDate: occurrence.dueDate,
                in: modelContext,
                calendar: recurringCalendar
            )
            invalidateOccurrenceCache()
            HapticFeedback.success()
        } catch {
            modelContext.rollback()
            actionAlertMessage = "No se pudo omitir la ocurrencia: \(error.localizedDescription)"
            showingActionAlert = true
        }
    }

    private func restoreSkippedOccurrence(_ occurrence: RecurringCalendarOccurrence) {
        do {
            try RecurringMovementService.restoreSkippedOccurrence(
                rule: occurrence.rule,
                dueDate: occurrence.dueDate,
                in: modelContext,
                calendar: recurringCalendar
            )
            invalidateOccurrenceCache()
            HapticFeedback.success()
            occurrenceToRestore = nil
        } catch {
            modelContext.rollback()
            actionAlertMessage = "No se pudo restaurar la ocurrencia: \(error.localizedDescription)"
            showingActionAlert = true
        }
    }

    private func endRecurrence(_ occurrence: RecurringCalendarOccurrence) {
        do {
            try RecurringMovementService.endRecurrence(
                occurrence.rule,
                before: occurrence.dueDate,
                in: modelContext,
                calendar: recurringCalendar
            )
            invalidateOccurrenceCache()
            HapticFeedback.success()
        } catch {
            modelContext.rollback()
            actionAlertMessage = "No se pudo finalizar la recurrencia: \(error.localizedDescription)"
            showingActionAlert = true
        }
    }

    private func pauseRecurrence(_ occurrence: RecurringCalendarOccurrence) {
        do {
            try RecurringMovementService.pauseRecurrence(occurrence.rule, in: modelContext)
            invalidateOccurrenceCache()
            HapticFeedback.success()
        } catch {
            modelContext.rollback()
            actionAlertMessage = "No se pudo pausar la recurrencia: \(error.localizedDescription)"
            showingActionAlert = true
        }
    }

    private func resumeRecurrence(_ occurrence: RecurringCalendarOccurrence) {
        do {
            try RecurringMovementService.resumeRecurrence(occurrence.rule, in: modelContext)
            invalidateOccurrenceCache()
            HapticFeedback.success()
        } catch {
            modelContext.rollback()
            actionAlertMessage = "No se pudo reactivar la recurrencia: \(error.localizedDescription)"
            showingActionAlert = true
        }
    }

    private func toggleAutomaticRegistration(_ occurrence: RecurringCalendarOccurrence) {
        do {
            try AutomaticMovementService.setAutomatic(
                !occurrence.rule.registersAutomatically,
                for: occurrence.rule, from: occurrence.dueDate, in: modelContext
            )
            invalidateOccurrenceCache()
            HapticFeedback.success()
        } catch {
            modelContext.rollback()
            actionAlertMessage = "No se pudo cambiar el registro automático: \(error.localizedDescription)"
            showingActionAlert = true
        }
    }

    private func invalidateOccurrenceCache() {
        occurrenceIndexCache.revision = nil
        occurrenceIndexCache.occurrencesByInterval.removeAll(keepingCapacity: true)
    }

}

/// Mes en una rejilla baja, con un punto por día según lo más urgente que tenga.
private struct RecurringMonthCalendar: View {
    let month: Date
    let selectedDate: Date
    let statusByDay: [Date: RecurringCalendarStatus]
    let calendar: Calendar
    let onSelect: (Date) -> Void
    let onMoveMonth: (Int) -> Void
    let onJump: () -> Void

    private static let locale = Locale(identifier: "es_ES")

    private var weekdays: [(id: Int, short: String)] {
        let symbols = calendar.veryShortStandaloneWeekdaySymbols
        return (0..<7).map { offset in
            let index = (calendar.firstWeekday - 1 + offset) % 7
            return (index, symbols[index])
        }
    }

    /// Semanas completas del mes; `nil` en los huecos.
    private var weeks: [[Date?]] {
        let dayCount = calendar.range(of: .day, in: .month, for: month)?.count ?? 0
        let leading = (calendar.component(.weekday, from: month) - calendar.firstWeekday + 7) % 7
        var cells: [Date?] = Array(repeating: nil, count: leading)
        cells += (0..<dayCount).map { calendar.date(byAdding: .day, value: $0, to: month) }
        cells += Array(repeating: nil, count: (7 - cells.count % 7) % 7)
        return stride(from: 0, to: cells.count, by: 7).map { Array(cells[$0..<($0 + 7)]) }
    }

    var body: some View {
        VStack(spacing: 4) {
            header

            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    ForEach(weekdays, id: \.id) { weekday in
                        Text(weekday.short)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity)
                    }
                }
                .padding(.bottom, 4)
                .accessibilityHidden(true)

                ForEach(Array(weeks.enumerated()), id: \.offset) { _, week in
                    HStack(spacing: 0) {
                        ForEach(Array(week.enumerated()), id: \.offset) { _, day in
                            if let day {
                                dayCell(day)
                            } else {
                                Color.clear.frame(maxWidth: .infinity, minHeight: 44)
                            }
                        }
                    }
                }
            }
            .contentShape(Rectangle())
            .simultaneousGesture(monthSwipe)

            legend
        }
    }

    private var header: some View {
        HStack(spacing: 0) {
            Text(month.formatted(.dateTime.month(.wide).year().locale(Self.locale)).sentenceCased)
                .font(.headline)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .padding(.leading, 8)
                .accessibilityAddTraits(.isHeader)

            headerButton("Ir a otra fecha", systemImage: "chevron.down", action: onJump)

            Spacer(minLength: 0)

            headerButton("Mes anterior", systemImage: "chevron.left") { onMoveMonth(-1) }
            headerButton("Mes siguiente", systemImage: "chevron.right") { onMoveMonth(1) }
        }
    }

    private func headerButton(_ label: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.financeAccent)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(label)
    }

    /// Toque en vez de botón: al deslizar para cambiar de mes no debe elegirse un día.
    private func dayCell(_ day: Date) -> some View {
        let isSelected = calendar.isDate(day, inSameDayAs: selectedDate)
        let isToday = calendar.isDateInToday(day)
        let status = statusByDay[calendar.startOfDay(for: day)]

        return VStack(spacing: 2) {
            Text("\(calendar.component(.day, from: day))")
                .font(.callout.weight(isSelected || isToday ? .semibold : .regular))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .foregroundStyle(isSelected ? Color.white : (isToday ? Color.financeAccent : Color.primary))
                .frame(width: 32, height: 32)
                .background(isSelected ? Color.financeAccent : Color.clear, in: Circle())

            Circle()
                .fill(status?.color ?? .clear)
                .frame(width: 5, height: 5)
        }
        .frame(maxWidth: .infinity, minHeight: 44)
        .contentShape(Rectangle())
        .onTapGesture { onSelect(day) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(day.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(Self.locale)))
        .accessibilityValue([isToday ? "Hoy" : nil, status?.title].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    private var monthSwipe: some Gesture {
        DragGesture(minimumDistance: 24)
            .onEnded { value in
                let width = value.translation.width
                guard abs(width) > 50, abs(width) > abs(value.translation.height) * 1.5 else { return }
                onMoveMonth(width < 0 ? 1 : -1)
            }
    }

    private var legend: some View {
        HStack(spacing: 12) {
            ForEach(RecurringCalendarStatus.allCases.reversed(), id: \.self) { status in
                HStack(spacing: 5) {
                    Circle()
                        .fill(status.color)
                        .frame(width: 6, height: 6)
                    Text(status.title)
                }
            }
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .frame(maxWidth: .infinity)
        .accessibilityHidden(true)
    }
}

private struct RecurringCalendarDateJumpSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State var date: Date
    let onSelect: (Date) -> Void

    var body: some View {
        NavigationStack {
            DatePicker("Fecha", selection: $date, displayedComponents: .date)
                .datePickerStyle(.wheel)
                .labelsHidden()
                .environment(\.locale, Locale(identifier: "es_ES"))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .financeGlassPageBackground()
                .navigationTitle("Ir a una fecha")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        FinanceCancelButton { dismiss() }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        FinanceConfirmButton("Ir a esta fecha") {
                            onSelect(date)
                            dismiss()
                        }
                    }
                }
        }
        .presentationDetents([.height(340)])
    }
}

private struct InteractiveRecurringCalendarRow: View {
    let occurrence: RecurringCalendarOccurrence
    let currencyCode: String
    let hideBalances: Bool
    let status: RecurringCalendarStatus
    let showsDate: Bool
    let onConfirm: () -> Void
    let onManage: () -> Void
    let onEditAmount: () -> Void
    let onEditMovement: (Movement) -> Void
    let onRestoreSkipped: () -> Void

    var body: some View {
        Button {
            if occurrence.isSkipped {
                onRestoreSkipped()
                return
            }

            if let confirmedMovement = occurrence.confirmedMovement {
                onEditMovement(confirmedMovement)
            } else {
                onEditAmount()
            }
        } label: {
            RecurringCalendarRow(
                occurrence: occurrence,
                currencyCode: currencyCode,
                hideBalances: hideBalances,
                status: status,
                dateText: showsDate
                    ? occurrence.dueDate.formatted(
                        .dateTime.day().month(.abbreviated).locale(Locale(identifier: "es_ES"))
                    )
                    : nil
            )
        }
        .buttonStyle(.plain)
        .accessibilityHint(
            occurrence.isConfirmed
                ? "Pulsa para editar el movimiento"
                : occurrence.isSkipped
                    ? "Pulsa para restaurar la ocurrencia omitida"
                    : "Pulsa para editar el importe"
        )
        .contextMenu {
            if occurrence.isSkipped {
                Button(action: onRestoreSkipped) {
                    Label("Restaurar ocurrencia", systemImage: "arrow.uturn.backward")
                }
            } else if occurrence.isConfirmed, let confirmedMovement = occurrence.confirmedMovement {
                Button {
                    onEditMovement(confirmedMovement)
                } label: {
                    Label("Editar movimiento", systemImage: "pencil")
                }
            } else if !occurrence.isConfirmed && !occurrence.isSkipped {
                Button(action: onEditAmount) {
                    Label("Editar importe", systemImage: "pencil")
                }
                Button(action: onConfirm) {
                    Label("Confirmar", systemImage: "checkmark.circle.fill")
                }
                Button(action: onManage) {
                    Label("Gestionar", systemImage: "ellipsis.circle")
                }
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            if occurrence.isSkipped {
                Button(action: onRestoreSkipped) {
                    Label("Restaurar", systemImage: "arrow.uturn.backward")
                }
                .tint(.financeAccent)
            } else if !occurrence.isConfirmed {
                Button(action: onConfirm) {
                    Label("Confirmar", systemImage: "checkmark.circle.fill")
                }
                .tint(.green)
            }
        }
        .swipeActions(edge: .leading, allowsFullSwipe: false) {
            if !occurrence.isConfirmed && !occurrence.isSkipped {
                Button(action: onEditAmount) {
                    Label("Editar importe", systemImage: "pencil")
                }
                .tint(.financeAccent)

                Button(action: onManage) {
                    Label("Gestionar", systemImage: "ellipsis.circle")
                }
            }
        }
    }
}

private struct PausedRecurringCalendarRow: View {
    let recurring: RecurringMovement
    let currencyCode: String
    let hideBalances: Bool
    let onResumeRequest: () -> Void

    private var amountText: String {
        switch recurring.type {
        case .expense:
            return (-recurring.amount).masked(hideBalances, code: currencyCode)
        case .income:
            let amount = recurring.amount.masked(hideBalances, code: currencyCode)
            return hideBalances ? amount : "+\(amount)"
        case .transfer:
            return recurring.amount.masked(hideBalances, code: currencyCode)
        }
    }

    var body: some View {
        Button(action: onResumeRequest) {
            RecurringMovementRowContent(
                rule: recurring,
                amountText: amountText,
                dateText: "Desde \(recurring.startDate.asSpanishShortDate())"
            )
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button(action: onResumeRequest) {
                Label("Reactivar recurrencia", systemImage: "play.fill")
            }
        }
        .accessibilityLabel("Reactivar recurrencia: \(recurring.concept)")
        .accessibilityHint("Pulsa para solicitar confirmación de reactivación")
    }
}

private struct PausedRecurringMovementsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \RecurringMovement.updatedAt, order: .reverse) private var recurringMovements: [RecurringMovement]

    let currencyCode: String
    let hideBalances: Bool

    @State private var showingError = false
    @State private var errorMessage = ""
    @State private var recurringToConfirmResume: RecurringMovement?
    @State private var showingResumeConfirmation = false

    private var pausedRecurringMovements: [RecurringMovement] {
        recurringMovements.filter { recurring in
            !recurring.isActive && recurring.endDate == nil && recurring.hasActiveAccounts
        }
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(pausedRecurringMovements) { recurring in
                    PausedRecurringCalendarRow(
                        recurring: recurring,
                        currencyCode: currencyCode,
                        hideBalances: hideBalances,
                        onResumeRequest: {
                            recurringToConfirmResume = recurring
                            showingResumeConfirmation = true
                        }
                    )
                    .financeGlassFormSection()
                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                        Button {
                            resumeRecurrence(recurring)
                        } label: {
                            Label("Reactivar", systemImage: "play.fill")
                        }
                        .tint(.green)
                    }
                }
            }
            .financeFormContainer()
            .navigationTitle("En pausa")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    FinanceCloseButton { dismiss() }
                }
            }
            .confirmationDialog(
                "¿Reactivar recurrencia?",
                isPresented: $showingResumeConfirmation,
                titleVisibility: .visible,
                presenting: recurringToConfirmResume
            ) { recurring in
                Button("Reactivar") {
                    resumeRecurrence(recurring)
                }
                Button("Cancelar", role: .cancel) {}
            } message: { recurring in
                Text("\(recurring.concept) volverá a generar sus próximas ocurrencias.")
            }
            .alert("Acción no disponible", isPresented: $showingError) {
                Button("Aceptar", role: .cancel) {}
            } message: {
                Text(errorMessage)
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func resumeRecurrence(_ recurring: RecurringMovement) {
        do {
            let shouldDismiss = pausedRecurringMovements.count == 1
            try RecurringMovementService.resumeRecurrence(recurring, in: modelContext)
            HapticFeedback.success()
            if shouldDismiss {
                dismiss()
            }
        } catch {
            modelContext.rollback()
            errorMessage = "No se pudo reactivar la recurrencia: \(error.localizedDescription)"
            showingError = true
        }
    }
}

private struct SkippedRecurringCalendarRow: View {
    let occurrence: RecurringCalendarOccurrence
    let currencyCode: String
    let hideBalances: Bool
    let onRestoreRequest: () -> Void

    var body: some View {
        Button(action: onRestoreRequest) {
            RecurringCalendarRow(
                occurrence: occurrence,
                currencyCode: currencyCode,
                hideBalances: hideBalances,
                status: nil,
                dateText: occurrence.dueDate.asSpanishShortDate()
            )
        }
        .buttonStyle(.plain)
        .accessibilityHint("Pulsa para solicitar confirmación de restauración")
        .contextMenu {
            Button(action: onRestoreRequest) {
                Label("Restaurar ocurrencia", systemImage: "arrow.uturn.backward")
            }
        }
    }
}

private struct SkippedRecurringMovementsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \RecurringMovement.updatedAt, order: .reverse) private var recurringMovements: [RecurringMovement]

    let currencyCode: String
    let hideBalances: Bool

    @State private var skippedOccurrenceToRestore: RecurringCalendarOccurrence?
    @State private var showingRestoreConfirmation = false
    @State private var showingError = false
    @State private var errorMessage = ""

    private var skippedOccurrences: [SkippedRecurringOccurrence] {
        RecurringMovementService.skippedOccurrences(
            for: recurringMovements,
            calendar: RecurringMovementService.recurrenceCalendar
        )
    }

    var body: some View {
        NavigationStack {
            List {
                if skippedOccurrences.isEmpty {
                    FinanceEmptyStateContent(
                        "No hay ocurrencias omitidas",
                        systemImage: "checkmark.circle",
                        description: Text("Cuando omitas una ocurrencia recurrente, aparecerá aquí para que puedas restaurarla.")
                    )
                    .financeGlassClearListRow()
                } else {
                    ForEach(skippedOccurrences) { skippedOccurrence in
                        let occurrence = RecurringCalendarOccurrence(
                            rule: skippedOccurrence.rule,
                            dueDate: skippedOccurrence.dueDate,
                            confirmedMovement: nil,
                            isSkipped: true
                        )

                        SkippedRecurringCalendarRow(
                            occurrence: occurrence,
                            currencyCode: currencyCode,
                            hideBalances: hideBalances,
                            onRestoreRequest: {
                                skippedOccurrenceToRestore = occurrence
                                showingRestoreConfirmation = true
                            }
                        )
                        .financeGlassFormSection()
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button {
                                skippedOccurrenceToRestore = occurrence
                                showingRestoreConfirmation = true
                            } label: {
                                Label("Restaurar", systemImage: "arrow.uturn.backward")
                            }
                            .tint(.financeAccent)
                        }
                    }
                }
            }
            .financeFormContainer()
            .navigationTitle("Omitidos")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    FinanceCloseButton { dismiss() }
                }
            }
            .confirmationDialog(
                "¿Restaurar ocurrencia?",
                isPresented: $showingRestoreConfirmation,
                titleVisibility: .visible,
                presenting: skippedOccurrenceToRestore
            ) { occurrence in
                Button("Restaurar") {
                    restoreSkippedOccurrence(occurrence)
                }
                Button("Cancelar", role: .cancel) {}
            } message: { occurrence in
                if occurrence.rule.isActive || occurrence.rule.endDate != nil {
                    Text("\(occurrence.rule.concept) volverá a aparecer como pendiente el \(occurrence.dueDate.asSpanishShortDate()).")
                } else {
                    Text("Se quitará la omisión de \(occurrence.rule.concept), pero la recurrencia está pausada y esta ocurrencia puede dejar de aparecer.")
                }
            }
            .alert("Acción no disponible", isPresented: $showingError) {
                Button("Aceptar", role: .cancel) {}
            } message: {
                Text(errorMessage)
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func restoreSkippedOccurrence(_ occurrence: RecurringCalendarOccurrence) {
        do {
            try RecurringMovementService.restoreSkippedOccurrence(
                rule: occurrence.rule,
                dueDate: occurrence.dueDate,
                in: modelContext,
                calendar: RecurringMovementService.recurrenceCalendar
            )
            HapticFeedback.success()
            skippedOccurrenceToRestore = nil
        } catch {
            modelContext.rollback()
            errorMessage = "No se pudo restaurar la ocurrencia: \(error.localizedDescription)"
            showingError = true
        }
    }
}

private struct RecurringCalendarRow: View {
    let occurrence: RecurringCalendarOccurrence
    let currencyCode: String
    let hideBalances: Bool
    let status: RecurringCalendarStatus?
    let dateText: String?

    private var amountText: String {
        switch occurrence.rule.type {
        case .expense:
            return (-occurrence.effectiveAmount).masked(hideBalances, code: currencyCode)
        case .income:
            let amount = occurrence.effectiveAmount.masked(hideBalances, code: currencyCode)
            return hideBalances ? amount : "+\(amount)"
        case .transfer:
            return occurrence.effectiveAmount.masked(hideBalances, code: currencyCode)
        }
    }

    /// Lo pendiente a mano es lo normal y no se señala.
    private var visibleStatus: (title: String, color: Color)? {
        guard let status else { return nil }
        guard status == .pending else {
            return (status.title, status.color)
        }
        let isAutomatic = occurrence.rule.registersAutomatically(
            on: occurrence.dueDate, calendar: RecurringMovementService.recurrenceCalendar
        )
        return isAutomatic ? ("Automático", .secondary) : nil
    }

    var body: some View {
        RecurringMovementRowContent(
            rule: occurrence.rule,
            amountText: amountText,
            status: visibleStatus,
            dateText: dateText
        )
    }
}

#Preview {
    RecurringCalendarView(navigationDate: .constant(nil))
        .modelContainer(
            for: [
                Bank.self,
                BankAccount.self,
                MovementCategory.self,
                Movement.self,
                InvestmentSnapshot.self,
                RecurringMovement.self,
                Debt.self
            ],
            inMemory: true
        )
}
