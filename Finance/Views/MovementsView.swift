//
//  MovementsView.swift
//  Finance
//
//  Created by OpenCode on 12/02/2026.
//

import SwiftUI
import SwiftData

private enum MovementListTypeFilter: String, CaseIterable, Identifiable {
    case all
    case expense
    case income
    case transfer

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return "Todos"
        case .expense: return "Gastos"
        case .income: return "Ingresos"
        case .transfer: return "Transferencias"
        }
    }

    func matches(_ type: MovementType) -> Bool {
        switch self {
        case .all: return true
        case .expense: return type == .expense
        case .income: return type == .income
        case .transfer: return type == .transfer
        }
    }
}

private enum MovementCategoryFilter: Hashable {
    case category(UUID)
}

private enum MovementListDateFilter: String, CaseIterable, Identifiable {
    case all
    case currentMonth
    case previousMonth
    case last3Months
    case currentYear
    case previousYear
    case customMonth

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .all:
            return "Todo"
        case .currentMonth:
            return "Este mes"
        case .previousMonth:
            return "Mes anterior"
        case .last3Months:
            return "Últimos 3 meses"
        case .currentYear:
            return "Este año"
        case .previousYear:
            return "Año anterior"
        case .customMonth:
            return "Un mes concreto"
        }
    }
}

private struct MovementFilterSelection: Equatable {
    let accountID: UUID?
    let type: MovementListTypeFilter
    let categories: Set<MovementCategoryFilter>
    let date: MovementListDateFilter
}

private struct MovementListSummary {
    var totalIncome: Decimal = 0
    var totalExpense: Decimal = 0
    var movementCount: Int = 0
}

private struct MovementSummaryCollectionRevision: Equatable {
    let count: Int
    let latestID: UUID?
    let latestUpdatedAt: Date?
}

private struct MovementDayGroup: Identifiable {
    let id: Date
    var movements: [Movement]

    /// Neto del día con el mismo criterio que el total del periodo. Solo aporta si suma varios importes.
    var total: Decimal? {
        let amounts = movements
            .map { $0.statsIncomeAmount - $0.statsExpenseAmount }
            .filter { $0 != 0 }
        return amounts.count > 1 ? amounts.reduce(0, +) : nil
    }
}

private struct MovementEditingSelection: Identifiable {
    let id: UUID
    let movement: Movement
}

private struct MovementDetailSelection: Identifiable {
    let id: UUID
    let movement: Movement
}

private struct MovementArchivedAccountSnapshot {
    let movementID: UUID
    let accountID: UUID?
    let destinationAccountID: UUID?
    let reimbursementForID: UUID?
}

private struct MovementDetailSnapshot: Equatable {
    let id: UUID
    let concept: String
    let amount: Decimal
    let typeRaw: String
    let occurredAt: Date
    let accountID: UUID?
    let destinationAccountID: UUID?
    let categoryID: UUID?
    let personalAmount: Decimal?
    let reimbursementForID: UUID?
    let recurringRuleID: UUID?

    init(movement: Movement) {
        id = movement.id
        concept = movement.concept
        amount = movement.amount
        typeRaw = movement.typeRaw
        occurredAt = movement.occurredAt
        accountID = movement.account?.id
        destinationAccountID = movement.destinationAccount?.id
        categoryID = movement.category?.id
        personalAmount = movement.personalAmount
        reimbursementForID = movement.reimbursementForId
        recurringRuleID = movement.recurringRuleId
    }
}

private struct MovementDetailDismissContext {
    let movementCount: Int
    let latestCreatedAt: Date?
    let loadedMovementCount: Int
    let snapshot: MovementDetailSnapshot
}

private struct MovementSheetBaseline {
    let movementCount: Int
    let latestCreatedAt: Date?
    let loadedMovementCount: Int
}

private enum MovementSyncAction {
    case none
    case reconcileListAndRefreshHeader
    case insertNewMovementsAndRefreshHeader
    case reloadAll
}

private struct ReceiptScanPresentation: Identifiable {
    let id = UUID()
    let draft: ReceiptScanDraft
}

/// Pantalla principal de movimientos (gastos e ingresos).
struct MovementsView: View {
    private static let movementPageSize = 20
    private static let movementFetchBatchSize = 120
    private static let movementSummaryBatchSize = 60
    private static let dayFormatter = spanishFormatter("EEEE d 'de' MMMM")
    private static let dayWithYearFormatter = spanishFormatter("EEEE d 'de' MMMM 'de' yyyy")

    private static func spanishFormatter(_ format: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "es_ES")
        formatter.dateFormat = format
        return formatter
    }

    @Binding var categoryNavigationRequest: CategoryMovementNavigationRequest?
    let isActiveTab: Bool

    @Environment(\.modelContext) private var modelContext
    @AppStorage(AppCurrency.storageKey) private var appCurrencyCode = AppCurrency.fallbackCode
    @AppStorage(HideBalances.storageKey) private var hideBalances = false
    @Query(sort: [SortDescriptor(\BankAccount.name)]) private var accounts: [BankAccount]
    @Query(sort: [SortDescriptor(\MovementCategory.name)]) private var categories: [MovementCategory]
    @Query(sort: \RecurringMovement.updatedAt, order: .reverse) private var recurringMovements: [RecurringMovement]
    @Query(filter: #Predicate<Movement> { $0.typeRaw == "income" && $0.reimbursementForId != nil })
    private var reimbursementIncomes: [Movement]
    @Query(filter: UncategorizedExpenseAttention.predicate, sort: \Movement.occurredAt, order: .reverse)
    private var uncategorizedExpenses: [Movement]

    @State private var showingAddMovement = false
    @State private var showingReceiptScanner = false
    @State private var pendingReceiptScanDraft: ReceiptScanDraft?
    @State private var receiptScanPresentation: ReceiptScanPresentation?
    @State private var shouldOpenManualMovementAfterScannerDismiss = false
    @State private var movementToView: MovementDetailSelection?
    @State private var movementToEdit: MovementEditingSelection?
    @State private var selectedAccountFilterID: UUID?
    @State private var selectedTypeFilter: MovementListTypeFilter = .all
    @State private var selectedCategoryFilters: Set<MovementCategoryFilter> = []
    @State private var selectedDateFilter: MovementListDateFilter = .currentMonth
    @State private var selectedMonth: Int = Calendar.current.component(.month, from: Date())
    @State private var selectedYear: Int = Calendar.current.component(.year, from: Date())
    @State private var showingPeriodSheet = false
    @State private var showingAccountFilterSheet = false
    @State private var showingFiltersSheet = false
    @State private var searchText = ""
    @State private var showingPendingAlert = false
    @State private var pendingAlertMessage = ""
    @State private var pendingRecurringToEditAmount: PendingRecurringMovement?
    @State private var pendingRecurringToManage: PendingRecurringMovement?
    @State private var showingPendingRecurringActions = false
    @State private var isPendingRecurringExpanded = false
    @State private var loadedMovements: [Movement] = []
    @State private var sourceFetchOffset = 0
    @State private var hasMoreSourceMovements = true
    @State private var isLoadingMovementPage = false
    @State private var pendingFilteredMovements: [Movement] = []
    @State private var hasAnyMovements = false
    @State private var summary = MovementListSummary()
    @State private var recurringConfirmationMovements: [Movement] = []
    @State private var searchReloadTask: Task<Void, Never>?
    @State private var summaryReloadTask: Task<Void, Never>?
    @State private var isSummaryLoading = true
    @State private var availablePeriodYears: [Int] = [Calendar.current.component(.year, from: Date())]
    @State private var reloadToken = UUID()
    @State private var movementDetailDismissContext: MovementDetailDismissContext?
    @State private var movementToDeleteAfterDetail: Movement?
    @State private var archivedAccountMovementSnapshots: [MovementArchivedAccountSnapshot] = []
    @State private var addMovementBaseline: MovementSheetBaseline?
    @State private var editMovementDismissContext: MovementDetailDismissContext?
    @State private var ignoredNavigationFilterSelection: MovementFilterSelection?
    @State private var ignoreNextSearchChange = false
    @State private var hasAppeared = false
    @State private var skipNextAppearReload = false
    @State private var lastAppliedCategoryNavigationRequestID: UUID?

    private var calendar: Calendar { .current }

    private var filterSelection: MovementFilterSelection {
        MovementFilterSelection(
            accountID: selectedAccountFilterID,
            type: selectedTypeFilter,
            categories: selectedCategoryFilters,
            date: selectedDateFilter
        )
    }

    private var trimmedSearchText: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var monthOptions: [(Int, String)] {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "es_ES")
        let symbols = formatter.monthSymbols ?? []
        return symbols.enumerated().map { ($0.offset + 1, $0.element.sentenceCased) }
    }

    private var activeDateInterval: DateInterval? {
        let now = Date()

        switch selectedDateFilter {
        case .all:
            return nil
        case .currentMonth:
            return monthInterval(for: now)
        case .previousMonth:
            guard let previous = calendar.date(byAdding: .month, value: -1, to: now) else { return nil }
            return monthInterval(for: previous)
        case .last3Months:
            guard let start = calendar.date(byAdding: .month, value: -3, to: now) else { return nil }
            return DateInterval(start: start, end: now)
        case .currentYear:
            return yearInterval(for: calendar.component(.year, from: now))
        case .previousYear:
            return yearInterval(for: calendar.component(.year, from: now) - 1)
        case .customMonth:
            return monthInterval(month: selectedMonth, year: selectedYear)
        }
    }

    private var activePeriodLabel: String {
        guard selectedDateFilter == .customMonth else { return selectedDateFilter.displayName }
        return "\(monthName(for: selectedMonth)) de \(selectedYear)"
    }

    private var selectedAccountFilter: BankAccount? {
        activeAccounts.first { $0.id == selectedAccountFilterID }
    }

    private var activeAccounts: [BankAccount] {
        accounts.filter(\.isActive)
    }

    private var pendingRecurringMovements: [PendingRecurringMovement] {
        let allPending = RecurringMovementService.pendingMovements(
            for: recurringMovements,
            confirmedMovements: recurringConfirmationMovements,
            horizonDays: 5
        )

        guard let selectedAccountFilterID else {
            return allPending
        }

        return allPending.filter { pending in
            pending.rule.account?.id == selectedAccountFilterID
                || pending.rule.destinationAccount?.id == selectedAccountFilterID
        }
    }

    private var movementCount: Int {
        summary.movementCount
    }

    private var periodSummaryText: String {
        var parts: [String] = []
        if summary.totalExpense > 0 {
            parts.append("Gastos \(summary.totalExpense.masked(hideBalances, code: appCurrencyCode))")
        }
        if summary.totalIncome > 0 {
            parts.append("Ingresos \(summary.totalIncome.masked(hideBalances, code: appCurrencyCode))")
        }
        if parts.isEmpty, movementCount > 0 {
            parts.append(movementCount == 1 ? "1 movimiento" : "\(movementCount) movimientos")
        }
        return parts.joined(separator: " · ")
    }

    /// Quedan movimientos por cargar: el último día visible puede estar a medias.
    private var canLoadMoreMovements: Bool {
        !pendingFilteredMovements.isEmpty
            || (hasMoreSourceMovements && (isSummaryLoading || loadedMovements.count < movementCount))
    }

    private var movementDayGroups: [MovementDayGroup] {
        loadedMovements.reduce(into: []) { groups, movement in
            let day = calendar.startOfDay(for: movement.occurredAt)
            if groups.last?.id == day {
                groups[groups.count - 1].movements.append(movement)
            } else {
                groups.append(MovementDayGroup(id: day, movements: [movement]))
            }
        }
    }

    private var archivedAccountIDs: Set<UUID> {
        Set(accounts.filter(\.isArchived).map(\.id))
    }

    var body: some View {
        NavigationStack {
            movementsList
        }
    }

    private var movementsList: some View {
        List {
            if !activeAccounts.isEmpty {
                filtersHeader
                    .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 8, trailing: 16))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }

            if !uncategorizedExpenses.isEmpty {
                UncategorizedExpensesAttentionBanner(count: uncategorizedExpenses.count) {
                    reloadMovements()
                }
                .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 8, trailing: 16))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }

            pendingRecurringSection

            if !loadedMovements.isEmpty {
                movementRowsSection
            } else if !isSummaryLoading {
                if hasAnyMovements {
                    filteredEmptyState
                } else if pendingRecurringMovements.isEmpty {
                    noMovementsState
                }
            }
        }
        .financeGlassListContainer()
        .navigationTitle("Movimientos")
        // Con título grande y buscador fijo, iOS lo coloca bajo los botones al abrir la pestaña.
        .navigationBarTitleDisplayMode(.inline)
        .searchable(
            text: $searchText,
            placement: .navigationBarDrawer(displayMode: .always),
            prompt: "Buscar movimientos"
        )
        .onAppear {
            hasAppeared = true
            pruneCategorySelections()
            clearArchivedAccountFilterIfNeeded()
            refreshArchivedAccountMovementSnapshots()
            if skipNextAppearReload {
                skipNextAppearReload = false
            } else if let request = categoryNavigationRequest, isActiveTab {
                applyCategoryNavigationRequest(request)
            } else {
                reloadMovements(refreshAvailableYears: true)
            }
        }
        .onDisappear {
            hasAppeared = false
            skipNextAppearReload = false
            searchReloadTask?.cancel()
            searchReloadTask = nil
            summaryReloadTask?.cancel()
            summaryReloadTask = nil
        }
        .onChange(of: filterSelection) { oldValue, newValue in
            if let ignoredNavigationFilterSelection {
                self.ignoredNavigationFilterSelection = nil
                guard ignoredNavigationFilterSelection != newValue else { return }
            }

            if oldValue.type != newValue.type, newValue.type == .transfer {
                selectedCategoryFilters.removeAll()
            } else if oldValue.type != newValue.type {
                pruneCategorySelections()
            }

            if oldValue.accountID != newValue.accountID {
                clearArchivedAccountFilterIfNeeded()
            }

            if filterSelection == newValue {
                reloadMovements()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: AutomaticMovementSync.didChangeMovements)) { _ in
            if hasAppeared { reloadMovements(refreshAvailableYears: true) }
        }
        .onChange(of: accounts.map(\.isArchived)) { _, _ in
            clearArchivedAccountFilterIfNeeded()
            refreshArchivedAccountMovementSnapshots()
            reloadMovements()
        }
        .onChange(of: categories.map(\.id)) { _, _ in
            pruneCategorySelections()
        }
        .onChange(of: searchText) { _, _ in
            if ignoreNextSearchChange {
                ignoreNextSearchChange = false
            } else {
                scheduleSearchReload()
            }
        }
        .onChange(of: categoryNavigationRequest) { _, request in
            guard isActiveTab, hasAppeared, let request else { return }
            applyCategoryNavigationRequest(request)
            skipNextAppearReload = true
        }
        .onChange(of: isActiveTab) { _, isActive in
            guard isActive, hasAppeared, let request = categoryNavigationRequest else { return }
            applyCategoryNavigationRequest(request)
            skipNextAppearReload = true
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

            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        presentAddMovement()
                    } label: {
                        Label("Añadir movimiento", systemImage: "plus")
                    }

                    Button {
                        pendingReceiptScanDraft = nil
                        receiptScanPresentation = nil
                        shouldOpenManualMovementAfterScannerDismiss = false
                        showingReceiptScanner = true
                    } label: {
                        Label("Escanear ticket", systemImage: "doc.viewfinder")
                    }
                    .disabled(activeAccounts.isEmpty)
                } label: {
                    Image(systemName: "plus")
                        .financeToolbarIconStyle()
                }
                .accessibilityLabel("Añadir movimiento")
                .disabled(activeAccounts.isEmpty)
            }
        }
        .sheet(isPresented: $showingAddMovement, onDismiss: {
            handleAddMovementDismiss()
        }) {
            AddMovementView()
        }
        .sheet(isPresented: $showingReceiptScanner, onDismiss: {
            if let pendingReceiptScanDraft {
                self.pendingReceiptScanDraft = nil
                addMovementBaseline = currentMovementSheetBaseline()
                receiptScanPresentation = ReceiptScanPresentation(draft: pendingReceiptScanDraft)
                return
            }

            guard shouldOpenManualMovementAfterScannerDismiss else { return }
            shouldOpenManualMovementAfterScannerDismiss = false
            presentAddMovement()
        }) {
            ReceiptScanFlowView(
                recognize: { images in
                    try await ReceiptOCRService().scan(images: images)
                },
                onComplete: { draft in
                    pendingReceiptScanDraft = draft
                },
                onManualEntry: {
                    shouldOpenManualMovementAfterScannerDismiss = true
                }
            )
        }
        .sheet(item: $receiptScanPresentation, onDismiss: {
            handleAddMovementDismiss()
        }) { presentation in
            AddMovementView(receiptScanDraft: presentation.draft)
        }
        .sheet(isPresented: $showingPeriodSheet) {
            MovementPeriodSheet(
                selection: selectedDateFilter,
                month: selectedMonth,
                year: selectedYear,
                monthOptions: monthOptions,
                availableYears: availablePeriodYears,
                onSelect: { selectedDateFilter = $0 },
                onSelectMonth: applyCustomPeriod
            )
        }
        .sheet(isPresented: $showingAccountFilterSheet) {
            MovementAccountPickerSheet(
                selection: Binding(
                    get: { selectedAccountFilter },
                    set: { selectedAccountFilterID = $0?.id }
                ),
                allowsAllAccounts: true
            )
        }
        .sheet(isPresented: $showingFiltersSheet) {
            MovementFiltersSheet(
                type: selectedTypeFilter,
                selectedCategories: selectedCategoryFilters,
                categories: categories
            ) { type, selectedCategories in
                selectedTypeFilter = type
                selectedCategoryFilters = selectedCategories
            }
        }
        .sheet(item: $movementToView, onDismiss: {
            if let movement = movementToDeleteAfterDetail {
                movementToDeleteAfterDetail = nil
                movementDetailDismissContext = nil
                deleteMovement(movement)
            } else {
                reloadMovementsIfNeededAfterDetailDismiss()
            }
        }) { selection in
            MovementDetailView(
                movement: selection.movement,
                currencyCode: appCurrencyCode,
                onDelete: { movementToDeleteAfterDetail = selection.movement }
            )
        }
        .sheet(item: $movementToEdit, onDismiss: {
            handleEditMovementDismiss()
        }) { selection in
            AddMovementView(movementToEdit: selection.movement)
        }
        .sheet(item: $pendingRecurringToEditAmount) { pending in
            RecurringOccurrenceAmountEditor(
                concept: pending.rule.concept,
                scheduledDate: pending.dueDate,
                suggestedAmount: pending.rule.amount,
                currencyCode: appCurrencyCode
            ) { amount, applyToFuture in
                try confirmPendingRecurring(
                    pending,
                    amount: amount,
                    applyToFuture: applyToFuture
                )
            }
        }
        .confirmationDialog(
            "Movimiento pendiente",
            isPresented: $showingPendingRecurringActions,
            titleVisibility: .visible,
            presenting: pendingRecurringToManage
        ) { pending in
            Button("Confirmar") {
                confirmPendingRecurringImmediately(pending)
            }
            Button("Cambiar importe y confirmar") {
                pendingRecurringToEditAmount = pending
            }
            Button("Omitir solo esta vez") {
                skipPendingRecurring(pending)
            }
            if pending.rule.isActive && pending.rule.endDate == nil {
                Button("Pausar recurrencia") {
                    pausePendingRecurring(pending)
                }
            }
            Button(pending.rule.automaticToggleTitle) {
                toggleAutomaticRegistration(pending)
            }
            Button("Finalizar recurrencia", role: .destructive) {
                endPendingRecurring(pending)
            }
            Button("Cancelar", role: .cancel) {}
        } message: { pending in
            Text("\(pending.rule.concept) · \(pending.dueDate.asSpanishShortDate())")
        }
        .alert("Acción no disponible", isPresented: $showingPendingAlert) {
            Button("Aceptar", role: .cancel) {}
        } message: {
            Text(pendingAlertMessage)
        }
    }

    @ViewBuilder
    private var pendingRecurringSection: some View {
        let pendingMovements = pendingRecurringMovements
        if !pendingMovements.isEmpty {
            PendingRecurringSummaryRow(
                pendingMovements: pendingMovements,
                isExpanded: isPendingRecurringExpanded
            ) {
                withAnimation { isPendingRecurringExpanded.toggle() }
            }
            .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)

            if isPendingRecurringExpanded {
                ForEach(pendingMovements) { pending in
                    pendingRecurringRow(pending)
                }
            }
        }
    }

    private var noMovementsState: some View {
        FinanceEmptyStateContent(
            activeAccounts.isEmpty ? "Sin cuentas" : "Sin movimientos",
            systemImage: activeAccounts.isEmpty ? "building.columns" : "arrow.left.arrow.right.circle",
            description: Text(activeAccounts.isEmpty
                              ? "Crea una cuenta en Cuentas para registrar movimientos"
                              : "Pulsa + para registrar tu primer gasto, ingreso o transferencia")
        )
        .financeGlassCenteredEmptyListRow(minHeight: 360)
    }

    private var filteredEmptyState: some View {
        FinanceEmptyStateContent(
            "No hay movimientos",
            systemImage: "magnifyingglass",
            description: Text("Prueba con otro periodo, otra cuenta o menos filtros")
        )
        .financeGlassCenteredEmptyListRow(minHeight: isPendingRecurringExpanded ? 160 : 360)
    }

    @ViewBuilder
    private func pendingRecurringRow(_ pending: PendingRecurringMovement) -> some View {
        PendingRecurringMovementRowView(
            pending: pending,
            currencyCode: appCurrencyCode,
            hideBalances: hideBalances
        )
        .contentShape(Rectangle())
        .onTapGesture {
            pendingRecurringToManage = pending
            showingPendingRecurringActions = true
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Permite confirmarlo, cambiar el importe u omitirlo")
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16))
        .contextMenu {
            Button("Confirmar", systemImage: "checkmark") {
                confirmPendingRecurringImmediately(pending)
            }
            Button("Editar importe", systemImage: "pencil") {
                pendingRecurringToEditAmount = pending
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button {
                confirmPendingRecurringImmediately(pending)
            } label: {
                Label("Confirmar", systemImage: "checkmark.circle.fill")
            }
            .tint(.green)
        }
        .swipeActions(edge: .leading, allowsFullSwipe: false) {
            Button {
                pendingRecurringToEditAmount = pending
            } label: {
                Label("Editar importe", systemImage: "pencil")
            }
            .tint(.financeAccent)

            Button {
                pendingRecurringToManage = pending
                showingPendingRecurringActions = true
            } label: {
                Label("Gestionar", systemImage: "ellipsis.circle")
            }
        }
    }

    private var movementRowsSection: some View {
        let groups = movementDayGroups
        let partialDay = canLoadMoreMovements ? groups.last?.id : nil

        return Group {
            ForEach(groups) { group in
                Section {
                    ForEach(group.movements) { movement in
                        movementRow(for: movement)
                    }
                } header: {
                    dayHeader(for: group, isPartial: group.id == partialDay)
                }
            }

            if loadedMovements.count < movementCount {
                movementPaginationRow
            }
        }
        .animation(.snappy(duration: 0.28, extraBounce: 0.04), value: loadedMovements.map(\.id))
    }

    private func dayHeader(for group: MovementDayGroup, isPartial: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(dayTitle(for: group.id))
                .fontWeight(.semibold)
                .foregroundStyle(Color.primary)

            Spacer(minLength: 8)

            if !isPartial, let total = group.total {
                Text(total.masked(hideBalances, code: appCurrencyCode))
                    .monospacedDigit()
                    .foregroundStyle(Color.secondary)
                    .lineLimit(1)
                    .accessibilityLabel("Total del día: \(total.masked(hideBalances, code: appCurrencyCode))")
            }
        }
        .font(.subheadline)
        .textCase(nil)
        .padding(.top, 8)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private func movementRow(for movement: Movement) -> some View {
        MovementRowView(
            movement: movement,
            currencyCode: appCurrencyCode,
            hideBalances: hideBalances
        )
        .transition(.asymmetric(
            insertion: .move(edge: .top).combined(with: .opacity),
            removal: .opacity
        ))
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityValue(movement.type == .transfer
                            ? movement.type.displayName
                            : movement.category?.name ?? "Sin categoría")
        .accessibilityHint("Abre el detalle del movimiento")
        .onTapGesture {
            presentMovementDetail(for: movement)
        }
        .swipeActions(edge: .leading, allowsFullSwipe: false) {
            if !movementTouchesArchivedAccount(movement) {
                Button {
                    presentEditMovement(for: movement)
                } label: {
                    Label("Editar", systemImage: "pencil")
                }
                .tint(.financeAccent)
            }
        }
        .swipeActions(edge: .trailing) {
            Button(role: .destructive) {
                deleteMovement(movement)
            } label: {
                Label("Eliminar", systemImage: "trash")
            }
            .tint(.red)
        }
    }

    private func dayTitle(for date: Date) -> String {
        if calendar.isDateInToday(date) { return "Hoy" }
        if calendar.isDateInYesterday(date) { return "Ayer" }
        let isCurrentYear = calendar.isDate(date, equalTo: Date(), toGranularity: .year)
        let formatter = isCurrentYear ? Self.dayFormatter : Self.dayWithYearFormatter
        return formatter.string(from: date).sentenceCased
    }

    private var movementPaginationRow: some View {
        HStack {
            Spacer()
            ProgressView()
            Spacer()
        }
        .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 14, trailing: 16))
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
        .onAppear {
            loadNextMovementPage()
        }
    }

    private func deleteMovement(_ movement: Movement) {
        CrashReportService.shared.recordBreadcrumb("MovementsView.deleteMovement")

        guard !movementTouchesArchivedAccount(movement) else {
            pendingAlertMessage = "No se puede eliminar un movimiento asociado a una cuenta archivada. Sus movimientos se conservan solo como histórico."
            showingPendingAlert = true
            return
        }

        var rebuildError: Error?
        withAnimation {
            unlinkReimbursementsLinkedToDeletedMovement(movement)
            if let account = movement.account {
                switch movement.type {
                case .expense:
                    account.balance += movement.amount
                case .income:
                    account.balance -= movement.amount
                case .transfer:
                    let sourceInvestedAmountBeforeImpact = account.effectiveInvestedAmount
                    account.balance += movement.amount
                    if account.isInvestmentAccount {
                        account.investedAmount = sourceInvestedAmountBeforeImpact + movement.amount
                    }
                    if let destination = movement.destinationAccount {
                        let destinationInvestedAmountBeforeImpact = destination.effectiveInvestedAmount
                        destination.balance -= movement.amount
                        if destination.isInvestmentAccount {
                            destination.investedAmount = max(0, destinationInvestedAmountBeforeImpact - movement.amount)
                        }
                        destination.updatedAt = Date()
                    }
                }

                account.updatedAt = Date()
            }
            RecurringMovementService.skipAutomaticOccurrence(of: movement, rules: recurringMovements)
            modelContext.delete(movement)
            do {
                _ = try MovementBalanceService.rebuild(in: modelContext)
                try modelContext.save()
            } catch {
                modelContext.rollback()
                rebuildError = error
                CrashReportService.shared.recordDiagnosticEvent(
                    "MovementBalanceService.rebuild failed error=\(error.localizedDescription)"
                )
            }
        }

        if let rebuildError {
            pendingAlertMessage = "No se pudo reconstruir el historial de saldos: \(rebuildError.localizedDescription)"
            showingPendingAlert = true
            return
        }

        reloadMovements(refreshAvailableYears: true)
    }

    private func unlinkReimbursementsLinkedToDeletedMovement(_ deletedMovement: Movement) {
        guard deletedMovement.type == .expense else { return }

        for movement in reimbursementIncomes where movement.reimbursementForId == deletedMovement.id {
            movement.reimbursementForId = nil
            movement.updatedAt = Date()
        }
    }

    private func reloadMovements(refreshAvailableYears: Bool = false) {
        searchReloadTask?.cancel()
        searchReloadTask = nil

        summaryReloadTask?.cancel()
        summaryReloadTask = nil

        let token = UUID()
        reloadToken = token
        isSummaryLoading = true
        summary = MovementListSummary()

        resetMovementPagination()
        loadNextMovementPage()
        startSummaryReload(token: token, refreshAvailableYears: refreshAvailableYears)
    }

    private func applyCategoryNavigationRequest(_ request: CategoryMovementNavigationRequest) {
        guard lastAppliedCategoryNavigationRequestID != request.id else { return }
        lastAppliedCategoryNavigationRequestID = request.id

        let targetType: MovementListTypeFilter
        let targetDate: MovementListDateFilter
        switch request.scope {
        case .all:
            targetType = .all
            targetDate = .all
        case .currentMonthExpenses:
            targetType = .expense
            targetDate = .currentMonth
        }

        let targetSelection = MovementFilterSelection(
            accountID: nil,
            type: targetType,
            categories: [.category(request.categoryID)],
            date: targetDate
        )
        if filterSelection != targetSelection {
            ignoredNavigationFilterSelection = targetSelection
        }
        if !searchText.isEmpty {
            ignoreNextSearchChange = true
        }

        selectedAccountFilterID = nil
        selectedTypeFilter = targetType
        selectedCategoryFilters = targetSelection.categories
        selectedDateFilter = targetDate
        searchText = ""
        categoryNavigationRequest = nil
        reloadMovements(refreshAvailableYears: true)
    }

    private func refreshSummaryAndRecurringStateSilently(refreshAvailableYears: Bool = false) {
        summaryReloadTask?.cancel()
        summaryReloadTask = nil

        let token = UUID()
        reloadToken = token
        startSummaryReload(token: token, refreshAvailableYears: refreshAvailableYears)
    }

    private func presentAddMovement() {
        addMovementBaseline = currentMovementSheetBaseline()
        showingAddMovement = true
    }

    private func handleAddMovementDismiss() {
        defer {
            addMovementBaseline = nil
            receiptScanPresentation = nil
        }
        guard let baseline = addMovementBaseline else {
            reloadMovements(refreshAvailableYears: true)
            return
        }

        applyMovementSyncAction(syncAction(afterDismissFrom: baseline), baseline: baseline)
    }

    private func presentEditMovement(for movement: Movement) {
        guard !movementTouchesArchivedAccount(movement) else {
            pendingAlertMessage = "No se puede editar un movimiento asociado a una cuenta archivada. Sus movimientos se conservan solo como histórico."
            showingPendingAlert = true
            return
        }

        guard let baseline = currentMovementSheetBaseline() else {
            editMovementDismissContext = nil
            movementToEdit = MovementEditingSelection(id: movement.id, movement: movement)
            return
        }

        editMovementDismissContext = MovementDetailDismissContext(
            movementCount: baseline.movementCount,
            latestCreatedAt: baseline.latestCreatedAt,
            loadedMovementCount: baseline.loadedMovementCount,
            snapshot: MovementDetailSnapshot(movement: movement)
        )
        movementToEdit = MovementEditingSelection(id: movement.id, movement: movement)
    }

    private func handleEditMovementDismiss() {
        defer { editMovementDismissContext = nil }
        guard let context = editMovementDismissContext else {
            reloadMovements(refreshAvailableYears: true)
            return
        }

        applyMovementSyncAction(syncAction(afterDismissFrom: context), baseline: MovementSheetBaseline(
            movementCount: context.movementCount,
            latestCreatedAt: context.latestCreatedAt,
            loadedMovementCount: context.loadedMovementCount
        ))
    }

    private func presentMovementDetail(for movement: Movement) {
        guard let baseline = currentMovementSheetBaseline() else {
            movementDetailDismissContext = nil
            movementToView = MovementDetailSelection(id: movement.id, movement: movement)
            return
        }

        movementDetailDismissContext = MovementDetailDismissContext(
            movementCount: baseline.movementCount,
            latestCreatedAt: baseline.latestCreatedAt,
            loadedMovementCount: baseline.loadedMovementCount,
            snapshot: MovementDetailSnapshot(movement: movement)
        )
        movementToView = MovementDetailSelection(id: movement.id, movement: movement)
    }

    private func reloadMovementsIfNeededAfterDetailDismiss() {
        defer { movementDetailDismissContext = nil }

        guard let context = movementDetailDismissContext else {
            reloadMovements(refreshAvailableYears: true)
            return
        }

        applyMovementSyncAction(syncAction(afterDismissFrom: context), baseline: MovementSheetBaseline(
            movementCount: context.movementCount,
            latestCreatedAt: context.latestCreatedAt,
            loadedMovementCount: context.loadedMovementCount
        ))
    }

    private func currentMovementSheetBaseline() -> MovementSheetBaseline? {
        guard let movementCount = currentMovementCount() else { return nil }
        return MovementSheetBaseline(
            movementCount: movementCount,
            latestCreatedAt: currentLatestMovementCreatedAt(),
            loadedMovementCount: loadedMovements.count
        )
    }

    private func currentMovementCount() -> Int? {
        do {
            return try modelContext.fetchCount(FetchDescriptor<Movement>())
        } catch {
            return nil
        }
    }

    private func currentLatestMovementCreatedAt() -> Date? {
        do {
            var descriptor = FetchDescriptor<Movement>(
                sortBy: [SortDescriptor(\Movement.createdAt, order: .reverse)]
            )
            descriptor.fetchLimit = 1
            return try modelContext.fetch(descriptor).first?.createdAt
        } catch {
            return nil
        }
    }

    private func fetchMovement(id: UUID) -> Movement? {
        do {
            var descriptor = FetchDescriptor<Movement>(predicate: #Predicate { $0.id == id })
            descriptor.fetchLimit = 1
            return try modelContext.fetch(descriptor).first
        } catch {
            return nil
        }
    }

    private func syncAction(afterDismissFrom baseline: MovementSheetBaseline) -> MovementSyncAction {
        guard let currentCount = currentMovementCount() else { return .reloadAll }
        if currentCount < baseline.movementCount { return .reloadAll }
        if currentCount > baseline.movementCount { return .insertNewMovementsAndRefreshHeader }

        let currentLatestCreatedAt = currentLatestMovementCreatedAt()
        if currentLatestCreatedAt != baseline.latestCreatedAt { return .insertNewMovementsAndRefreshHeader }
        return .none
    }

    private func syncAction(afterDismissFrom context: MovementDetailDismissContext) -> MovementSyncAction {
        guard let currentCount = currentMovementCount() else { return .reloadAll }
        if currentCount < context.movementCount { return .reloadAll }
        if currentCount > context.movementCount { return .insertNewMovementsAndRefreshHeader }

        guard let currentMovement = fetchMovement(id: context.snapshot.id) else {
            return .reloadAll
        }

        let currentSnapshot = MovementDetailSnapshot(movement: currentMovement)
        return movementChangeAction(from: context.snapshot, to: currentSnapshot)
    }

    private func movementChangeAction(from previous: MovementDetailSnapshot, to current: MovementDetailSnapshot) -> MovementSyncAction {
        if previous == current { return .none }

        if previous.concept != current.concept {
            return trimmedSearchText.isEmpty ? .none : .reconcileListAndRefreshHeader
        }

        let hasStructuralChange = previous.amount != current.amount
            || previous.typeRaw != current.typeRaw
            || previous.occurredAt != current.occurredAt
            || previous.accountID != current.accountID
            || previous.destinationAccountID != current.destinationAccountID
            || previous.categoryID != current.categoryID
            || previous.personalAmount != current.personalAmount
            || previous.reimbursementForID != current.reimbursementForID
            || previous.recurringRuleID != current.recurringRuleID

        return hasStructuralChange ? .reconcileListAndRefreshHeader : .none
    }

    private func applyMovementSyncAction(_ action: MovementSyncAction, baseline: MovementSheetBaseline) {
        switch action {
        case .none:
            return
        case .reconcileListAndRefreshHeader:
            reconcileLoadedMovements(preferredVisibleCount: baseline.loadedMovementCount)
            refreshSummaryAndRecurringStateSilently(refreshAvailableYears: true)
        case .insertNewMovementsAndRefreshHeader:
            reloadMovements(refreshAvailableYears: true)
        case .reloadAll:
            reloadMovements(refreshAvailableYears: true)
        }
    }

    private func reconcileLoadedMovements(preferredVisibleCount: Int) {
        let targetVisibleCount = targetVisibleMovementCount(from: preferredVisibleCount)
        let existingIDs = Set(loadedMovements.map(\.id))
        pendingFilteredMovements.removeAll { existingIDs.contains($0.id) }

        let reconciledMovements = Array(
            Dictionary(grouping: loadedMovements.filter { matchesActiveFilters($0) }, by: \.id)
                .values
                .compactMap(\.first)
                .sorted(by: movementSortsBefore)
        )

        loadedMovements = Array(reconciledMovements.prefix(targetVisibleCount))

        if reconciledMovements.count > targetVisibleCount {
            let overflow = Array(reconciledMovements.dropFirst(targetVisibleCount))
            let overflowIDs = Set(overflow.map(\.id))
            pendingFilteredMovements = overflow + pendingFilteredMovements.filter { !overflowIDs.contains($0.id) }
        }

        if loadedMovements.count < targetVisibleCount {
            loadNextMovementPage()
        }
    }

    private func mergeVisibleMovements(_ newVisibleMovements: [Movement], preferredVisibleCount: Int) {
        guard !newVisibleMovements.isEmpty else { return }

        loadedMovements.append(contentsOf: newVisibleMovements)
        loadedMovements = Array(
            Dictionary(grouping: loadedMovements, by: \.id)
                .values
                .compactMap(\.first)
                .sorted(by: movementSortsBefore)
        )
        hasAnyMovements = true

        if loadedMovements.count > preferredVisibleCount {
            let overflow = Array(loadedMovements.dropFirst(preferredVisibleCount))
            loadedMovements = Array(loadedMovements.prefix(preferredVisibleCount))

            let loadedIDs = Set(loadedMovements.map(\.id))
            let overflowUnique = overflow.filter { !loadedIDs.contains($0.id) }
            let overflowUniqueIDs = Set(overflowUnique.map(\.id))
            pendingFilteredMovements.removeAll { loadedIDs.contains($0.id) }
            pendingFilteredMovements = overflowUnique + pendingFilteredMovements.filter { !overflowUniqueIDs.contains($0.id) }
        }
    }

    private func targetVisibleMovementCount(from preferredVisibleCount: Int) -> Int {
        preferredVisibleCount == 0 ? Self.movementPageSize : preferredVisibleCount
    }

    private func movementSortsBefore(_ lhs: Movement, _ rhs: Movement) -> Bool {
        if lhs.occurredAt != rhs.occurredAt {
            return lhs.occurredAt > rhs.occurredAt
        }
        if lhs.createdAt != rhs.createdAt {
            return lhs.createdAt > rhs.createdAt
        }
        return lhs.id.uuidString < rhs.id.uuidString
    }

    private func startSummaryReload(token: UUID, refreshAvailableYears: Bool) {
        summaryReloadTask = Task(priority: .utility) { @MainActor in
            await reloadMovementSummaryAndRecurringState(token: token, refreshAvailableYears: refreshAvailableYears)
        }
    }

    private func scheduleSearchReload() {
        searchReloadTask?.cancel()
        searchReloadTask = Task {
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }

            await MainActor.run {
                reloadMovements()
            }
        }
    }

    @MainActor
    private func reloadMovementSummaryAndRecurringState(token: UUID, refreshAvailableYears: Bool) async {
        var computedSummary = MovementListSummary()
        var refreshedAvailableYears: [Int]?

        do {
            if Task.isCancelled || token != reloadToken { return }

            let confirmations = try fetchRecurringConfirmationMovements()

            if refreshAvailableYears {
                refreshedAvailableYears = try fetchAvailablePeriodYears()
            }

            let initialCollectionRevision = try currentMovementSummaryRevision()

            var summaryOffset = 0
            var summaryFetchedCount = 0
            while true {
                if Task.isCancelled || token != reloadToken { return }

                let batch = try fetchMovementsForSummaryBatch(
                    offset: summaryOffset,
                    limit: Self.movementSummaryBatchSize
                )
                summaryFetchedCount += batch.count

                guard try currentMovementSummaryRevision() == initialCollectionRevision else {
                    if token == reloadToken, !Task.isCancelled {
                        reloadMovements(refreshAvailableYears: refreshAvailableYears)
                    }
                    return
                }

                for movement in batch {
                    if Task.isCancelled || token != reloadToken { return }

                    guard matchesActiveFilters(movement) else { continue }
                    computedSummary.movementCount += 1

                    switch movement.type {
                    case .income:
                        computedSummary.totalIncome += movement.statsIncomeAmount
                    case .expense:
                        computedSummary.totalExpense += movement.statsExpenseAmount
                    case .transfer:
                        break
                    }
                }

                guard batch.count == Self.movementSummaryBatchSize else { break }
                summaryOffset += batch.count
                await Task.yield()
            }

            guard !Task.isCancelled, token == reloadToken else { return }
            summary = computedSummary
            recurringConfirmationMovements = confirmations
            hasAnyMovements = (currentMovementCount() ?? summaryFetchedCount) > 0
            if let refreshedAvailableYears {
                availablePeriodYears = refreshedAvailableYears
            }
            isSummaryLoading = false
        } catch {
            guard !Task.isCancelled, token == reloadToken else { return }
            summary = MovementListSummary()
            recurringConfirmationMovements = []
            hasAnyMovements = false
            if refreshAvailableYears {
                availablePeriodYears = Array(Set([calendar.component(.year, from: Date()), selectedYear])).sorted(by: >)
            }
            isSummaryLoading = false
        }
    }

    private func resetMovementPagination() {
        loadedMovements = []
        sourceFetchOffset = 0
        hasMoreSourceMovements = true
        isLoadingMovementPage = false
        pendingFilteredMovements = []
    }

    private func loadNextMovementPage() {
        guard !isLoadingMovementPage else { return }
        guard hasMoreSourceMovements || !pendingFilteredMovements.isEmpty else { return }

        isLoadingMovementPage = true
        defer { isLoadingMovementPage = false }

        let targetCount = loadedMovements.count + Self.movementPageSize

        while loadedMovements.count < targetCount {
            if !pendingFilteredMovements.isEmpty {
                let missing = targetCount - loadedMovements.count
                let chunk = Array(pendingFilteredMovements.prefix(missing))
                loadedMovements.append(contentsOf: chunk)
                pendingFilteredMovements.removeFirst(chunk.count)
                continue
            }

            guard hasMoreSourceMovements else { break }

            guard let batch = try? fetchMovementBatch(offset: sourceFetchOffset, limit: Self.movementFetchBatchSize) else {
                hasMoreSourceMovements = false
                break
            }

            sourceFetchOffset += batch.count

            if batch.count < Self.movementFetchBatchSize {
                hasMoreSourceMovements = false
            }

            let matches = batch.filter { movement in
                matchesActiveFilters(movement)
            }

            let missing = targetCount - loadedMovements.count
            let visibleChunk = Array(matches.prefix(missing))
            loadedMovements.append(contentsOf: visibleChunk)

            if !loadedMovements.isEmpty {
                hasAnyMovements = true
            }

            if matches.count > missing {
                pendingFilteredMovements.append(contentsOf: matches.dropFirst(missing))
            }

            if batch.isEmpty {
                hasMoreSourceMovements = false
            }
        }

        if loadedMovements.isEmpty, !hasMoreSourceMovements {
            hasAnyMovements = false
        }
    }

    private func fetchMovementBatch(offset: Int, limit: Int) throws -> [Movement] {
        var descriptor = FetchDescriptor<Movement>(
            sortBy: [
                SortDescriptor(\Movement.occurredAt, order: .reverse),
                SortDescriptor(\Movement.createdAt, order: .reverse),
                SortDescriptor(\Movement.id, order: .forward)
            ]
        )
        descriptor.fetchOffset = offset
        descriptor.fetchLimit = limit
        return try modelContext.fetch(descriptor)
    }

    private func fetchMovementsForSummaryBatch(offset: Int, limit: Int) throws -> [Movement] {
        var descriptor: FetchDescriptor<Movement>
        if let interval = activeDateInterval {
            let start = interval.start
            let end = interval.end
            descriptor = FetchDescriptor<Movement>(
                predicate: #Predicate { movement in
                    movement.occurredAt >= start && movement.occurredAt < end
                }
            )
        } else {
            descriptor = FetchDescriptor<Movement>()
        }

        descriptor.sortBy = [
            SortDescriptor(\Movement.occurredAt, order: .reverse),
            SortDescriptor(\Movement.createdAt, order: .reverse),
            SortDescriptor(\Movement.id, order: .forward)
        ]
        descriptor.fetchOffset = offset
        descriptor.fetchLimit = limit
        return try modelContext.fetch(descriptor)
    }

    private func currentMovementSummaryRevision() throws -> MovementSummaryCollectionRevision {
        let count = try modelContext.fetchCount(FetchDescriptor<Movement>())
        var descriptor = FetchDescriptor<Movement>(
            sortBy: [SortDescriptor(\Movement.updatedAt, order: .reverse)]
        )
        descriptor.fetchLimit = 1
        let latest = try modelContext.fetch(descriptor).first
        return MovementSummaryCollectionRevision(
            count: count,
            latestID: latest?.id,
            latestUpdatedAt: latest?.updatedAt
        )
    }

    private func fetchRecurringConfirmationMovements() throws -> [Movement] {
        let descriptor = FetchDescriptor<Movement>(
            predicate: #Predicate { movement in
                movement.recurringRuleId != nil
            }
        )
        return try modelContext.fetch(descriptor)
    }

    private func fetchAvailablePeriodYears() throws -> [Int] {
        let descriptor = FetchDescriptor<Movement>()
        let movements = try modelContext.fetch(descriptor)
        let discoveredYears = movements.reduce(into: Set([calendar.component(.year, from: Date()), selectedYear])) { years, movement in
            years.insert(calendar.component(.year, from: movement.occurredAt))
        }
        return discoveredYears.sorted(by: >)
    }

    private func matchesActiveFilters(_ movement: Movement) -> Bool {
        guard matchesDateFilter(movement) else { return false }
        guard matchesAccountAndTypeFilters(movement) else { return false }
        guard matchesCategoryFilters(movement) else { return false }
        guard !trimmedSearchText.isEmpty else { return true }
        return matchesSearch(movement, query: trimmedSearchText)
    }

    private func matchesDateFilter(_ movement: Movement) -> Bool {
        guard let activeDateInterval else { return true }
        return movement.occurredAt >= activeDateInterval.start && movement.occurredAt < activeDateInterval.end
    }

    private func matchesAccountAndTypeFilters(_ movement: Movement) -> Bool {
        if let selectedAccountFilterID {
            let belongsToSelectedAccount = movement.account?.id == selectedAccountFilterID
                || movement.destinationAccount?.id == selectedAccountFilterID
            guard belongsToSelectedAccount else { return false }
        }

        return selectedTypeFilter.matches(movement.type)
    }

    private func matchesCategoryFilters(_ movement: Movement) -> Bool {
        if selectedTypeFilter == .transfer {
            return true
        }

        guard !selectedCategoryFilters.isEmpty else {
            return true
        }

        guard let categoryID = movement.category?.id else {
            return false
        }

        return selectedCategoryFilters.contains(.category(categoryID))
    }

    private func confirmPendingRecurring(
        _ pending: PendingRecurringMovement,
        amount: Decimal,
        applyToFuture: Bool
    ) throws {
        do {
            let movement = try RecurringMovementService.confirmOccurrence(
                rule: pending.rule,
                dueDate: pending.dueDate,
                amount: amount,
                applyToFuture: applyToFuture,
                currencyCode: appCurrencyCode,
                in: modelContext
            )
            recurringConfirmationMovements.append(movement)
            HapticFeedback.success()
            if matchesActiveFilters(movement) {
                mergeVisibleMovements([movement], preferredVisibleCount: targetVisibleMovementCount(from: loadedMovements.count))
            }
            refreshSummaryAndRecurringStateSilently(refreshAvailableYears: true)
        } catch {
            modelContext.rollback()
            CrashReportService.shared.recordDiagnosticEvent(
                "RecurringMovementService.confirmOccurrence failed error=\(error.localizedDescription)"
            )
            throw error
        }
    }

    private func confirmPendingRecurringImmediately(_ pending: PendingRecurringMovement) {
        do {
            try confirmPendingRecurring(pending, amount: pending.rule.amount, applyToFuture: false)
        } catch {
            pendingAlertMessage = "No se pudo confirmar el movimiento recurrente: \(error.localizedDescription)"
            showingPendingAlert = true
        }
    }

    private func skipPendingRecurring(_ pending: PendingRecurringMovement) {
        do {
            try RecurringMovementService.skipOccurrence(
                rule: pending.rule,
                dueDate: pending.dueDate,
                in: modelContext
            )
            HapticFeedback.success()
            refreshSummaryAndRecurringStateSilently()
        } catch {
            modelContext.rollback()
            pendingAlertMessage = "No se pudo omitir la ocurrencia: \(error.localizedDescription)"
            showingPendingAlert = true
        }
    }

    private func endPendingRecurring(_ pending: PendingRecurringMovement) {
        do {
            try RecurringMovementService.endRecurrence(
                pending.rule,
                before: pending.dueDate,
                in: modelContext
            )
            HapticFeedback.success()
            refreshSummaryAndRecurringStateSilently()
        } catch {
            modelContext.rollback()
            pendingAlertMessage = "No se pudo finalizar la recurrencia: \(error.localizedDescription)"
            showingPendingAlert = true
        }
    }

    private func pausePendingRecurring(_ pending: PendingRecurringMovement) {
        do {
            try RecurringMovementService.pauseRecurrence(pending.rule, in: modelContext)
            HapticFeedback.success()
            refreshSummaryAndRecurringStateSilently()
        } catch {
            modelContext.rollback()
            pendingAlertMessage = "No se pudo pausar la recurrencia: \(error.localizedDescription)"
            showingPendingAlert = true
        }
    }

    private func toggleAutomaticRegistration(_ pending: PendingRecurringMovement) {
        do {
            try AutomaticMovementService.setAutomatic(
                !pending.rule.registersAutomatically, for: pending.rule, from: pending.dueDate, in: modelContext
            )
            HapticFeedback.success()
        } catch {
            modelContext.rollback()
            pendingAlertMessage = "No se pudo cambiar el registro automático: \(error.localizedDescription)"
            showingPendingAlert = true
        }
    }

    private func matchesSearch(_ movement: Movement, query: String) -> Bool {
        let normalizedQuery = normalizeForSearch(query)
        guard !normalizedQuery.isEmpty else { return true }

        let currencyAmount = movement.amount.asCurrency(code: appCurrencyCode)
        let rawAmount = movement.amount.asEditableAmount()
        let signedRawAmount = movement.signedAmount.asEditableAmount()

        let candidates: [String] = [
            movement.concept,
            movement.notes,
            movement.type.displayName,
            movement.category?.name ?? "",
            movement.account?.name ?? "Cuenta eliminada",
            movement.account?.bankDisplayName ?? "",
            movement.destinationAccount?.name ?? "Cuenta eliminada",
            movement.destinationAccount?.bankDisplayName ?? "",
            movement.occurredAt.asSpanishShortDate(),
            movement.occurredAt.asSpanishDateTime(),
            currencyAmount,
            rawAmount,
            signedRawAmount
        ]

        return candidates
            .map(normalizeForSearch)
            .contains { $0.contains(normalizedQuery) }
    }

    private func normalizeForSearch(_ text: String) -> String {
        text
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func monthName(for month: Int) -> String {
        monthOptions.first(where: { $0.0 == month })?.1 ?? "Mes"
    }

    private var advancedFiltersCount: Int {
        (selectedTypeFilter == .all ? 0 : 1) + (selectedTypeFilter == .transfer ? 0 : selectedCategoryFilters.count)
    }

    private func applyCustomPeriod(month: Int, year: Int) {
        selectedMonth = month
        selectedYear = year

        if selectedDateFilter == .customMonth {
            reloadMovements()
        } else {
            selectedDateFilter = .customMonth
        }
    }

    private func movementTouchesArchivedAccount(_ movement: Movement) -> Bool {
        if movement.account?.isArchived == true || movement.destinationAccount?.isArchived == true {
            return true
        }

        guard movement.type == .income, let reimbursementForId = movement.reimbursementForId else { return false }
        return archivedAccountMovementSnapshots.contains { snapshot in
            snapshot.movementID == reimbursementForId
            && snapshot.accountID.map { archivedAccountIDs.contains($0) } == true
        }
    }

    private func refreshArchivedAccountMovementSnapshots() {
        let archivedIDs = archivedAccountIDs
        guard !archivedIDs.isEmpty else {
            archivedAccountMovementSnapshots = []
            return
        }

        var descriptor = FetchDescriptor<Movement>()
        descriptor.includePendingChanges = true

        do {
            let fetchedMovements = try modelContext.fetch(descriptor)
            archivedAccountMovementSnapshots = fetchedMovements.map { movement in
                MovementArchivedAccountSnapshot(
                    movementID: movement.id,
                    accountID: movement.account?.id,
                    destinationAccountID: movement.destinationAccount?.id,
                    reimbursementForID: movement.reimbursementForId
                )
            }
        } catch {
            archivedAccountMovementSnapshots = []
        }
    }

    private func clearArchivedAccountFilterIfNeeded() {
        guard let selectedAccountFilterID else { return }
        if !activeAccounts.contains(where: { $0.id == selectedAccountFilterID }) {
            self.selectedAccountFilterID = nil
        }
    }

    private func monthInterval(for date: Date) -> DateInterval? {
        let start = calendar.date(from: calendar.dateComponents([.year, .month], from: date))
        guard let start else { return nil }
        guard let end = calendar.date(byAdding: .month, value: 1, to: start) else { return nil }
        return DateInterval(start: start, end: end)
    }

    private func monthInterval(month: Int, year: Int) -> DateInterval? {
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = 1

        guard let start = calendar.date(from: components) else { return nil }
        guard let end = calendar.date(byAdding: .month, value: 1, to: start) else { return nil }
        return DateInterval(start: start, end: end)
    }

    private func yearInterval(for year: Int) -> DateInterval? {
        var components = DateComponents()
        components.year = year
        components.month = 1
        components.day = 1

        guard let start = calendar.date(from: components) else { return nil }
        guard let end = calendar.date(byAdding: .year, value: 1, to: start) else { return nil }
        return DateInterval(start: start, end: end)
    }

    private var filtersHeader: some View {
        VStack(alignment: .leading, spacing: 8) {
            ViewThatFits(in: .horizontal) {
                filterButtons
                ScrollView(.horizontal, showsIndicators: false) { filterButtons }
            }

            Text(periodSummaryText)
                .font(.subheadline)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .opacity(isSummaryLoading ? 0 : 1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var filterButtons: some View {
        HStack(spacing: 8) {
            MovementFilterButton(title: activePeriodLabel, isActive: selectedDateFilter != .currentMonth) {
                showingPeriodSheet = true
            }
            .accessibilityLabel("Periodo")
            .accessibilityValue(activePeriodLabel)

            MovementFilterButton(
                title: selectedAccountFilter?.name ?? "Cuentas",
                isActive: selectedAccountFilter != nil
            ) {
                showingAccountFilterSheet = true
            }
            .accessibilityLabel("Cuenta")
            .accessibilityValue(selectedAccountFilter?.name ?? "Todas las cuentas")

            MovementFilterButton(
                title: advancedFiltersCount > 0 ? "Filtros · \(advancedFiltersCount)" : "Filtros",
                isActive: advancedFiltersCount > 0
            ) {
                showingFiltersSheet = true
            }
            .accessibilityLabel("Filtros")
            .accessibilityValue(advancedFiltersCount == 0
                                ? "Ninguno"
                                : advancedFiltersCount == 1 ? "1 activo" : "\(advancedFiltersCount) activos")
        }
    }

    private func pruneCategorySelections() {
        let validFilters = Set(categories.map { MovementCategoryFilter.category($0.id) })
        selectedCategoryFilters = selectedCategoryFilters.intersection(validFilters)
    }
}

private struct MovementFilterButton: View {
    let title: String
    let isActive: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(title)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.semibold))
            }
            .font(.subheadline.weight(.medium))
            .foregroundStyle(isActive ? Color.financeAccent : Color.primary)
            .padding(.horizontal, 14)
            .frame(minHeight: 36)
            .background(isActive ? Color.financeAccent.opacity(0.14) : Color.financeSurface, in: Capsule())
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Fila de selección con marca de verificación.
private struct MovementFilterOptionRow<Icon: View>: View {
    let title: String
    let isSelected: Bool
    let action: () -> Void
    @ViewBuilder let icon: Icon

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                icon
                Text(title)
                    .foregroundStyle(.primary)
                Spacer(minLength: 8)
                if isSelected {
                    Image(systemName: "checkmark")
                        .fontWeight(.semibold)
                        .foregroundStyle(Color.financeAccent)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

extension MovementFilterOptionRow where Icon == EmptyView {
    init(title: String, isSelected: Bool, action: @escaping () -> Void) {
        self.init(title: title, isSelected: isSelected, action: action) { EmptyView() }
    }
}

private struct MovementFiltersSheet: View {
    @Environment(\.dismiss) private var dismiss

    let categories: [MovementCategory]
    let onApply: (MovementListTypeFilter, Set<MovementCategoryFilter>) -> Void
    private let hasActiveFilters: Bool

    @State private var type: MovementListTypeFilter
    @State private var selectedCategories: Set<MovementCategoryFilter>

    init(
        type: MovementListTypeFilter,
        selectedCategories: Set<MovementCategoryFilter>,
        categories: [MovementCategory],
        onApply: @escaping (MovementListTypeFilter, Set<MovementCategoryFilter>) -> Void
    ) {
        self.categories = categories
        self.onApply = onApply
        hasActiveFilters = type != .all || !selectedCategories.isEmpty
        _type = State(initialValue: type)
        _selectedCategories = State(initialValue: selectedCategories)
    }

    var body: some View {
        NavigationStack {
            Form {
                if hasActiveFilters {
                    Section {
                        Button("Quitar filtros") {
                            onApply(.all, [])
                            dismiss()
                        }
                    }
                    .financeGlassFormSection()
                }

                Section {
                    ForEach(MovementListTypeFilter.allCases) { option in
                        MovementFilterOptionRow(title: option.title, isSelected: type == option) {
                            type = option
                        }
                    }
                } header: {
                    FinanceGlassSectionHeader(title: "Tipo")
                }
                .financeGlassFormSection()

                if type != .transfer {
                    categoriesSection
                }
            }
            .financeFormContainer()
            .navigationTitle("Filtros")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    FinanceCancelButton { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    FinanceConfirmButton("Aplicar filtros") {
                        onApply(type, type == .transfer ? [] : selectedCategories)
                        dismiss()
                    }
                }
            }
        }
    }

    private var categoriesSection: some View {
        Section {
            MovementFilterOptionRow(title: "Todas", isSelected: selectedCategories.isEmpty) {
                selectedCategories.removeAll()
            }

            ForEach(categories) { category in
                let filter = MovementCategoryFilter.category(category.id)
                MovementFilterOptionRow(title: category.name, isSelected: selectedCategories.contains(filter)) {
                    if selectedCategories.remove(filter) == nil {
                        selectedCategories.insert(filter)
                    }
                } icon: {
                    CategoryIconView(iconRaw: category.iconRaw, color: category.color, size: 28)
                }
            }
        } header: {
            FinanceGlassSectionHeader(title: "Categorías")
        }
        .financeGlassFormSection()
    }
}

private struct MovementPeriodSheet: View {
    @Environment(\.dismiss) private var dismiss

    let selection: MovementListDateFilter
    let monthOptions: [(Int, String)]
    let availableYears: [Int]
    let onSelect: (MovementListDateFilter) -> Void
    let onSelectMonth: (Int, Int) -> Void

    @State private var month: Int
    @State private var year: Int

    init(
        selection: MovementListDateFilter,
        month: Int,
        year: Int,
        monthOptions: [(Int, String)],
        availableYears: [Int],
        onSelect: @escaping (MovementListDateFilter) -> Void,
        onSelectMonth: @escaping (Int, Int) -> Void
    ) {
        self.selection = selection
        self.monthOptions = monthOptions
        self.availableYears = availableYears
        self.onSelect = onSelect
        self.onSelectMonth = onSelectMonth
        _month = State(initialValue: month)
        _year = State(initialValue: availableYears.contains(year) ? year : availableYears.first ?? year)
    }

    private var monthTitle: String {
        let name = monthOptions.first { $0.0 == month }?.1 ?? "Mes"
        return "\(name.lowercased()) de \(year)"
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(MovementListDateFilter.allCases.filter { $0 != .customMonth }) { option in
                        MovementFilterOptionRow(title: option.displayName, isSelected: selection == option) {
                            onSelect(option)
                            dismiss()
                        }
                    }
                }
                .financeGlassFormSection()

                Section {
                    Picker("Mes", selection: $month) {
                        ForEach(monthOptions, id: \.0) { value, name in
                            Text(name).tag(value)
                        }
                    }
                    Picker("Año", selection: $year) {
                        ForEach(availableYears, id: \.self) { value in
                            Text(verbatim: String(value)).tag(value)
                        }
                    }
                    Button("Ver \(monthTitle)") {
                        onSelectMonth(month, year)
                        dismiss()
                    }
                } header: {
                    FinanceGlassSectionHeader(title: MovementListDateFilter.customMonth.displayName)
                }
                .pickerStyle(.navigationLink)
                .financeGlassFormSection()
            }
            .financeFormContainer()
            .navigationTitle("Periodo")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    FinanceCancelButton { dismiss() }
                }
            }
        }
    }
}

/// Resume los pendientes en una fila que despliega la lista.
private struct PendingRecurringSummaryRow: View {
    let pendingMovements: [PendingRecurringMovement]
    let isExpanded: Bool
    let action: () -> Void

    private var automaticCount: Int {
        pendingMovements.filter(\.isScheduledAutomatically).count
    }

    private var overdueCount: Int {
        pendingMovements.filter { $0.status == .overdue }.count
    }

    private var title: String {
        let manualCount = pendingMovements.count - automaticCount
        let isOnlyPayments = pendingMovements.allSatisfy { $0.rule.type == .expense }
        let noun = isOnlyPayments ? "pago" : "movimiento"

        if manualCount == 0 {
            return automaticCount == 1
                ? "1 \(noun) se anotará solo"
                : "\(automaticCount) \(noun)s se anotarán solos"
        }
        return manualCount == 1 ? "1 \(noun) pendiente" : "\(manualCount) \(noun)s pendientes"
    }

    private var detail: String? {
        var parts: [String] = []
        if overdueCount > 0 {
            parts.append(overdueCount == 1 ? "1 vencido" : "\(overdueCount) vencidos")
        }
        if automaticCount > 0, automaticCount < pendingMovements.count {
            parts.append(automaticCount == 1 ? "1 más se anotará solo" : "\(automaticCount) más se anotarán solos")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: "clock")
                    .font(.body.weight(.medium))
                    .foregroundStyle(overdueCount > 0 ? Color.orange : Color.financeAccent)
                    .frame(width: 36)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                    if let detail {
                        Text(detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer(minLength: 8)

                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityValue(isExpanded ? "Desplegado" : "Plegado")
    }
}

/// Fila de dos líneas: icono de la categoría, concepto e importe; debajo, el detalle.
private struct MovementRowLayout: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    let type: MovementType
    let category: MovementCategory?
    let concept: String
    let detail: Text
    let amount: Decimal
    let currencyCode: String
    let hideBalances: Bool

    private var amountText: String {
        let text = (type == .transfer ? amount : amount * type.signMultiplier)
            .masked(hideBalances, code: currencyCode)
        return type == .income && !hideBalances ? "+\(text)" : text
    }

    private var amountColor: Color {
        switch type {
        case .expense: return .primary
        case .income: return .green
        case .transfer: return .secondary
        }
    }

    var body: some View {
        let titleLayout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))

        HStack(spacing: 12) {
            icon

            VStack(alignment: .leading, spacing: 2) {
                titleLayout {
                    Text(concept)
                        .foregroundStyle(.primary)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 1)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    Text(amountText)
                        .fontWeight(.medium)
                        .monospacedDigit()
                        .foregroundStyle(amountColor)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .layoutPriority(1)
                }
                .font(.body)

                detail
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 1)
            }
        }
    }

    @ViewBuilder
    private var icon: some View {
        if type != .transfer, let category {
            CategoryIconView(iconRaw: category.iconRaw, color: category.color, size: 36)
        } else {
            Image(systemName: type == .transfer ? "arrow.left.arrow.right" : "tag")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 36, height: 36)
                .background(Color.secondary.opacity(0.14), in: RoundedRectangle(cornerRadius: 36 * 0.24))
                .accessibilityHidden(true)
        }
    }
}

private struct PendingRecurringMovementRowView: View {
    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "es_ES")
        formatter.dateFormat = "d MMM"
        return formatter
    }()

    let pending: PendingRecurringMovement
    let currencyCode: String
    let hideBalances: Bool

    private var statusText: String {
        let day = Self.dayFormatter.string(from: pending.dueDate)
        if pending.isScheduledAutomatically { return "\(day), automático" }
        switch pending.status {
        case .overdue: return "Venció el \(day)"
        case .dueToday: return "Hoy"
        case .upcoming: return day
        }
    }

    var body: some View {
        let status = Text(statusText)
            .foregroundStyle(pending.status == .overdue ? Color.orange : Color.secondary)

        MovementRowLayout(
            type: pending.rule.type,
            category: pending.rule.category,
            concept: pending.rule.concept,
            detail: Text("\(status) · \(pending.rule.accountsText)"),
            amount: pending.rule.amount,
            currencyCode: currencyCode,
            hideBalances: hideBalances
        )
    }
}

private struct MovementRowView: View {
    let movement: Movement
    let currencyCode: String
    let hideBalances: Bool

    private var accountText: String {
        let account = movement.account?.name ?? "Cuenta eliminada"
        guard movement.type == .transfer else { return account }
        return "\(account) → \(movement.destinationAccount?.name ?? "Cuenta eliminada")"
    }

    /// Solo cuando el importe no es, o no del todo, un gasto o ingreso propio.
    private var ownershipText: String? {
        if movement.isReimbursementIncome {
            // El concepto propuesto ya empieza por «Reembolso: …».
            return movement.concept.localizedCaseInsensitiveContains("reembolso") ? nil : "Reembolso"
        }
        guard movement.isSharedExpense, let ownPart = movement.normalizedPersonalAmount else { return nil }
        return ownPart == 0
            ? "No cuenta como gasto"
            : "Tu parte: \(ownPart.masked(hideBalances, code: currencyCode))"
    }

    var body: some View {
        MovementRowLayout(
            type: movement.type,
            category: movement.category,
            concept: movement.concept,
            detail: Text([ownershipText, accountText].compactMap { $0 }.joined(separator: " · ")),
            amount: movement.amount,
            currencyCode: currencyCode,
            hideBalances: hideBalances
        )
    }
}
