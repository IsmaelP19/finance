//
//  AddMovementView.swift
//  Finance
//
//  Created by OpenCode on 12/02/2026.
//

import SwiftUI
import SwiftData

private enum RecurringMovementEditScope: String, CaseIterable, Identifiable {
    case occurrenceOnly
    case thisAndFuture

    var id: String { rawValue }

    var title: String {
        switch self {
        case .occurrenceOnly:
            return "Solo este"
        case .thisAndFuture:
            return "Este y futuros"
        }
    }
}

/// Formulario para crear movimientos (gasto o ingreso).
struct AddMovementView: View {
    private static let scannedExpenseConcept = "Gasto escaneado"

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @AppStorage(AppCurrency.storageKey) private var appCurrencyCode = AppCurrency.fallbackCode

    @Query(sort: [SortDescriptor(\BankAccount.name)]) private var accounts: [BankAccount]
    @Query(sort: [SortDescriptor(\MovementCategory.name)]) private var categories: [MovementCategory]
    @Query(sort: \RecurringMovement.updatedAt, order: .reverse) private var recurringMovements: [RecurringMovement]
    @Query(sort: \Movement.occurredAt, order: .reverse) private var movements: [Movement]
    @Query private var linkedReimbursementIncomes: [Movement]
    @Query(sort: \Budget.createdAt) private var budgets: [Budget]

    @State private var selectedAccount: BankAccount?
    @State private var selectedDestinationAccount: BankAccount?
    @State private var movementType: MovementType = .expense
    @State private var amountText: String = ""
    @State private var amountExpression: String = ""
    @State private var concept: String = ""
    @State private var selectedCategory: MovementCategory?
    /// La categoría la ha puesto la app por el concepto: cambia con él hasta que se elija otra.
    @State private var isCategorySuggested = false
    @State private var categoryHistories: [MovementType: ConceptCategoryHistory] = [:]
    @State private var isCreatingNewCategory = false
    @State private var occurredAt: Date = Date()
    @State private var notes: String = ""
    @State private var isRecurring = false
    @State private var recurringFrequency: RecurringMovementFrequency = .monthly
    @State private var recurringStartDate: Date = Date()
    @State private var recurringHasEndDate = false
    @State private var recurringEndDate: Date = Date()
    @State private var registersAutomatically = false
    @State private var isSubscription = false
    @State private var recurringEditScope: RecurringMovementEditScope = .occurrenceOnly
    @State private var isSharedExpense = false
    @State private var personalAmountText: String = ""
    @State private var personalAmountExpression: String = ""
    @State private var isReimbursementIncome = false
    @State private var selectedReimbursementExpense: Movement?
    @State private var showingQuickReimbursementSheet = false
    @State private var activePicker: MovementEditorPicker?
    @FocusState private var heroFocusedField: MovementDraftHeroField?
    @FocusState private var personalAmountFocused: Bool

    @State private var amountCalculatorError: String?
    @State private var amountCalculatorErrorHaptic = 0
    @State private var hasConfirmedReceiptAmount = false
    @State private var hasConfirmedReceiptCurrencyMismatch = false

    @State private var showingValidationAlert = false
    @State private var validationMessage = ""
    @State private var didLoadExistingData = false

    private var recurringCalendar: Calendar {
        RecurringMovementService.recurrenceCalendar
    }

    private let movementToEdit: Movement?
    private let preselectedType: MovementType?
    private let preselectedAccountID: UUID?
    private let prefilledConcept: String?
    private let linkedReimbursementExpenseID: UUID?
    private let movementToDuplicate: Movement?
    private let walletExpenseDraft: WalletExpenseDraft?
    private let receiptScanDraft: ReceiptScanDraft?

    private var isEditing: Bool {
        movementToEdit != nil
    }

    private var isDuplicating: Bool {
        movementToDuplicate != nil
    }

    private var linkedRecurringRuleForEditing: RecurringMovement? {
        movementToEdit.flatMap(linkedRecurringRule(for:))
    }

    private var editorNavigationTitle: String {
        if isEditing {
            return "Editar movimiento"
        }
        if isDuplicating {
            return "Duplicar movimiento"
        }
        if linkedReimbursementExpenseID != nil {
            return "Registrar reembolso"
        }
        if walletExpenseDraft != nil {
            return "Gasto de Wallet"
        }
        if receiptScanDraft != nil {
            return "Gasto desde ticket"
        }
        return "Nuevo movimiento"
    }

    init(
        movementToEdit: Movement? = nil,
        preselectedType: MovementType? = nil,
        preselectedAccountID: UUID? = nil,
        prefilledConcept: String? = nil,
        linkedReimbursementExpenseID: UUID? = nil,
        movementToDuplicate: Movement? = nil,
        walletExpenseDraft: WalletExpenseDraft? = nil,
        receiptScanDraft: ReceiptScanDraft? = nil
    ) {
        self.movementToEdit = movementToEdit
        self.preselectedType = preselectedType
        self.preselectedAccountID = preselectedAccountID
        self.prefilledConcept = prefilledConcept
        self.linkedReimbursementExpenseID = linkedReimbursementExpenseID
        self.movementToDuplicate = movementToDuplicate
        self.walletExpenseDraft = walletExpenseDraft
        self.receiptScanDraft = receiptScanDraft

        // Scope this query to the expense currently being edited. The empty
        // sentinel is used only for create/duplicate contexts where the result
        // is not consumed.
        let expenseID = movementToEdit?.type == .expense
            ? (movementToEdit?.id ?? UUID())
            : UUID()
        _linkedReimbursementIncomes = Query(
            filter: #Predicate<Movement> { reimbursement in
                reimbursement.typeRaw == "income"
                    && reimbursement.reimbursementForId == expenseID
            },
            sort: [SortDescriptor(\Movement.occurredAt, order: .reverse)]
        )
    }

    private var accountsSortedByBankThenName: [BankAccount] {
        activeAccounts.sorted { lhs, rhs in
            let bankComparison = lhs.bankDisplayName.localizedCaseInsensitiveCompare(rhs.bankDisplayName)
            if bankComparison != .orderedSame {
                return bankComparison == .orderedAscending
            }

            let accountComparison = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
            if accountComparison != .orderedSame {
                return accountComparison == .orderedAscending
            }

            return lhs.id.uuidString < rhs.id.uuidString
        }
    }

    private var activeAccounts: [BankAccount] {
        accounts.filter(\.isActive)
    }

    private var canConfigureOwnershipFields: Bool {
        !isRecurring || isEditing
    }

    private var allowsReimbursementLinkingInThisContext: Bool {
        linkedReimbursementExpenseID != nil || movementToEdit?.reimbursementForId != nil
    }

    private var isLinkedReimbursementContext: Bool {
        linkedReimbursementExpenseID != nil || movementToEdit?.reimbursementForId != nil
    }

    private var allowsRecurringConfiguration: Bool {
        !isLinkedReimbursementContext
    }

    private var isMovementTypeLocked: Bool {
        isLinkedReimbursementContext || linkedRecurringRuleForEditing != nil
    }

    private var receiptCurrencyMismatch: Bool {
        guard let sourceCurrencyCode = receiptScanDraft?.currencyCode,
              receiptScanDraft?.amount != nil else { return false }
        return sourceCurrencyCode != appCurrencyCode.uppercased()
    }

    private var receiptAmountIsAmbiguous: Bool {
        receiptScanDraft?.amountStatus == .ambiguous
    }

    private var linkedReimbursementsForEditedExpense: [Movement] {
        guard let movementToEdit, movementToEdit.type == .expense else { return [] }
        return linkedReimbursementIncomes
    }

    private var expectedReimbursementForDraftExpense: Decimal {
        guard movementType == .expense, isSharedExpense else { return 0 }
        let total = parseHeroAmount()
        let personal = parsePersonalAmount()
        guard total > 0 else { return 0 }
        return max(total - personal, 0)
    }

    private var recoveredAmountForEditedExpense: Decimal {
        linkedReimbursementsForEditedExpense.reduce(Decimal(0)) { $0 + $1.amount }
    }

    private var pendingReimbursementForEditedExpense: Decimal {
        max(expectedReimbursementForDraftExpense - recoveredAmountForEditedExpense, 0)
    }

    private var reimbursementOverageForEditedExpense: Decimal {
        max(recoveredAmountForEditedExpense - expectedReimbursementForDraftExpense, 0)
    }

    private var draftSharedExpenseTotal: Decimal {
        parseHeroAmount()
    }

    private var draftSharedExpensePersonalAmount: Decimal {
        parsePersonalAmount()
    }

    private var isReimbursementFullyRecovered: Bool {
        guard expectedReimbursementForDraftExpense > 0 else { return false }
        return recoveredAmountForEditedExpense >= expectedReimbursementForDraftExpense
    }

    private var willUnlinkReimbursementsOnSave: Bool {
        guard isEditing, movementType == .expense else { return false }
        guard !linkedReimbursementsForEditedExpense.isEmpty else { return false }
        return normalizedPersonalAmountForExpense(
            totalAmount: draftSharedExpenseTotal,
            rawPersonalAmount: isSharedExpense ? draftSharedExpensePersonalAmount : nil
        ) == nil
    }

    var body: some View {
        NavigationStack {
            Form {
                draftNoticeSections
                amountSection
                selectionSection
                detailsSection
                linkedRecurringSection
                reimbursementSection
            }
            .financeFormContainer()
            .scrollDismissesKeyboard(.immediately)
            .navigationTitle(editorNavigationTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    FinanceCancelButton { dismiss() }
                }

                ToolbarItem(placement: .confirmationAction) {
                    FinanceConfirmButton(isEditing ? "Guardar cambios" : "Guardar movimiento") { saveMovement() }
                        .disabled(activeAccounts.isEmpty)
                }

                if heroFocusedField != .amount, !personalAmountFocused {
                    ToolbarItemGroup(placement: .keyboard) {
                        Spacer()
                        Button("Listo") {
                            heroFocusedField = nil
                            personalAmountFocused = false
                        }
                        .fontWeight(.semibold)
                    }
                }
            }
            .sensoryFeedback(.error, trigger: amountCalculatorErrorHaptic)
            .onChange(of: heroFocusedField) { oldValue, newValue in
                if newValue == .amount {
                    amountCalculatorError = nil
                }
                if oldValue == .amount, newValue != .amount {
                    scheduleAmountExpressionFinalization {
                        guard heroFocusedField != .amount else { return }
                        finalizeAmountExpression(expression: &amountExpression, amount: &amountText)
                    }
                }
            }
            .onChange(of: personalAmountFocused) { wasFocused, isFocused in
                if isFocused {
                    amountCalculatorError = nil
                }
                if wasFocused, !isFocused {
                    scheduleAmountExpressionFinalization {
                        guard !personalAmountFocused else { return }
                        finalizeAmountExpression(expression: &personalAmountExpression, amount: &personalAmountText)
                    }
                }
            }
            .movementEditorSheetPresentation(isEditing: isEditing)
            .environment(\.dismissAmountKeyboard, dismissAmountKeyboardIfActive)
            .onAppear {
                setupDefaults()
            }
            .onChange(of: movementType) { _, newValue in
                if newValue == .transfer {
                    selectedCategory = nil
                    isCategorySuggested = false
                    isSharedExpense = false
                    personalAmountText = ""
                    personalAmountExpression = ""
                    if !allowsReimbursementLinkingInThisContext {
                        isReimbursementIncome = false
                        selectedReimbursementExpense = nil
                    }
                    ensureTransferAccountsAreDifferent()
                } else {
                    if newValue != .expense {
                        isSharedExpense = false
                        personalAmountText = ""
                    personalAmountExpression = ""
                    }

                    if newValue != .income {
                        if !allowsReimbursementLinkingInThisContext {
                            isReimbursementIncome = false
                            selectedReimbursementExpense = nil
                        }
                    } else if allowsReimbursementLinkingInThisContext,
                              selectedReimbursementExpense != nil {
                        isReimbursementIncome = true
                    }
                }
                suggestCategory()
            }
            .onChange(of: concept) { _, _ in
                suggestCategory()
            }
            .onChange(of: isSharedExpense) { _, enabled in
                if !enabled {
                    personalAmountText = ""
                    personalAmountExpression = ""
                } else if personalAmountText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    personalAmountText = amountText
                }
            }
            .onChange(of: selectedAccount?.id) { _, _ in
                if movementType == .transfer {
                    ensureTransferAccountsAreDifferent()
                }
            }
            .onChange(of: selectedDestinationAccount?.id) { _, _ in
                if movementType == .transfer {
                    ensureTransferAccountsAreDifferent()
                }
            }
            .sheet(item: $activePicker) { picker in
                switch picker {
                case .type:
                    MovementTypePickerSheet(selection: $movementType)
                case .account:
                    MovementAccountPickerSheet(
                        selection: $selectedAccount,
                        navigationTitle: movementType == .transfer ? "Desde" : "Cuenta"
                    )
                case .destination:
                    MovementAccountPickerSheet(
                        selection: $selectedDestinationAccount,
                        navigationTitle: "Hacia",
                        excludingAccountID: selectedAccount?.id
                    )
                case .category:
                    MovementCategoryPickerSheet(selection: Binding(
                        get: { selectedCategory },
                        set: { chooseCategory($0) }
                    )) {
                        isCreatingNewCategory = true
                    }
                }
            }
            .sheet(isPresented: $isCreatingNewCategory) {
                CategoryEditorSheet(onSaved: { category in
                    chooseCategory(category)
                })
            }
            .sheet(isPresented: $showingQuickReimbursementSheet) {
                if let movementToEdit {
                    AddMovementView(
                        preselectedType: .income,
                        preselectedAccountID: activeReimbursementAccount(for: movementToEdit)?.id,
                        prefilledConcept: "Reembolso: \(movementToEdit.concept)",
                        linkedReimbursementExpenseID: movementToEdit.id
                    )
                }
            }
            .alert("Campos requeridos", isPresented: $showingValidationAlert) {
                Button("Aceptar", role: .cancel) {}
            } message: {
                Text(validationMessage)
            }
        }
    }

    // MARK: - Secciones

    @ViewBuilder
    private var draftNoticeSections: some View {
        if let walletExpenseDraft {
            Section {
                Text("Revisa el importe y el comercio, y elige la cuenta y la categoría. No se guarda nada hasta que lo confirmes.")
                if let cardName = walletExpenseDraft.cardName {
                    LabeledContent("Tarjeta", value: cardName)
                }
                if let sourceCurrencyCode = walletExpenseDraft.currencyCode,
                   sourceCurrencyCode != appCurrencyCode {
                    warningLabel("Wallet indicó \(sourceCurrencyCode), pero Finance usa \(appCurrencyCode). Revisa el importe.")
                }
            }
            .financeGlassFormSection()
        }

        if let receiptScanDraft {
            Section {
                Text("Revisa los datos del ticket y elige la cuenta y la categoría. No se guarda nada hasta que lo confirmes.")
                ForEach(receiptScanDraft.warnings, id: \.self) { warningLabel($0) }
                if receiptAmountIsAmbiguous {
                    Toggle("El importe es correcto", isOn: $hasConfirmedReceiptAmount)
                }
                if receiptCurrencyMismatch {
                    warningLabel("El ticket está en \(receiptScanDraft.currencyCode ?? "otra moneda") y Finance usa \(appCurrencyCode). Convierte el importe a mano.")
                    Toggle("He revisado o convertido el importe", isOn: $hasConfirmedReceiptCurrencyMismatch)
                }
            }
            .financeGlassFormSection()
        }

        if isDuplicating {
            Section {
                Text("Se creará un movimiento nuevo con la fecha de ahora. No se copian el reembolso ni la repetición.")
                    .foregroundStyle(.secondary)
            }
            .financeGlassFormSection()
        }
    }

    private func warningLabel(_ text: String) -> some View {
        Label {
            Text(text)
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
        }
        .font(.subheadline)
    }

    private var amountSection: some View {
        Section {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                AmountCalculatorHeroAmountField(
                    displayAmount: $amountText,
                    expression: $amountExpression,
                    errorMessage: $amountCalculatorError,
                    placeholder: "0,00",
                    font: .system(size: 36, weight: .bold, design: .rounded),
                    tint: .financeAccent,
                    accessibilityLabel: "Importe",
                    focus: $heroFocusedField,
                    focusesOnAppear: startsOnAmount,
                    onDone: { heroFocusedField = nil }
                )
                CurrencySymbolLabel(code: appCurrencyCode, companion: .hero)
            }
            .padding(.vertical, 6)
            .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }

            TextField("Concepto", text: $concept, axis: .vertical)
                .textInputAutocapitalization(.sentences)
                .focused($heroFocusedField, equals: .concept)
        }
        .financeGlassFormSection()
    }

    /// Tipo, cuenta y categoría abren su propia vista: el `Menu` nativo deja la etiqueta
    /// desincronizada al hacer scroll (ver DESIGN.md, «Selectores»).
    private var selectionSection: some View {
        Section {
            FinanceSelectionRow("Tipo", value: movementType.displayName) {
                open(.type)
            } icon: {
                Image(systemName: movementType.icon)
                    .foregroundStyle(movementType.color)
            }
            .disabled(isMovementTypeLocked)

            FinanceSelectionRow(
                movementType == .transfer ? "Desde" : "Cuenta",
                value: selectedAccount?.name,
                detail: selectedAccount?.bankDisplayName
            ) {
                open(.account)
            }
            .disabled(activeAccounts.isEmpty)

            if movementType == .transfer {
                FinanceSelectionRow(
                    "Hacia",
                    value: selectedDestinationAccount?.name,
                    detail: selectedDestinationAccount?.bankDisplayName
                ) {
                    open(.destination)
                }
                .disabled(activeAccounts.isEmpty)
            } else {
                FinanceSelectionRow("Categoría", value: selectedCategory?.name) {
                    open(.category)
                } icon: {
                    if let selectedCategory {
                        CategoryIconView(iconRaw: selectedCategory.iconRaw, color: selectedCategory.color, size: 26)
                    }
                }
            }
        }
        .financeGlassFormSection()
    }

    private func chooseCategory(_ category: MovementCategory?) {
        selectedCategory = category
        isCategorySuggested = false
    }

    /// Un concepto ya usado trae su última categoría. Nunca sustituye a una elegida a mano.
    private func suggestCategory() {
        guard !isEditing, !isDuplicating, linkedReimbursementExpenseID == nil,
              movementType != .transfer,
              selectedCategory == nil || isCategorySuggested else { return }

        let category = isPlaceholderConcept ? nil : categoryHistory(for: movementType).category(for: concept)
        selectedCategory = category
        isCategorySuggested = category != nil
    }

    /// El comercio no se conoce y el concepto es genérico: no dice nada de la categoría.
    private var isPlaceholderConcept: Bool {
        if let walletExpenseDraft, walletExpenseDraft.merchant == nil { return concept == walletExpenseDraft.suggestedConcept }
        if let receiptScanDraft, receiptScanDraft.merchant == nil { return concept == Self.scannedExpenseConcept }
        return false
    }

    private func categoryHistory(for type: MovementType) -> ConceptCategoryHistory {
        if let history = categoryHistories[type] { return history }
        let history = ConceptCategoryHistory(movements: movements, type: type)
        categoryHistories[type] = history
        return history
    }

    private var startsOnAmount: Bool {
        !isEditing && !isDuplicating && linkedReimbursementExpenseID == nil
            && walletExpenseDraft == nil && receiptScanDraft == nil
    }

    private func open(_ picker: MovementEditorPicker) {
        dismissAmountKeyboardIfActive()
        heroFocusedField = nil
        activePicker = picker
    }

    private var detailsSection: some View {
        Section {
            if !isRecurring || isEditing {
                DatePicker("Fecha", selection: $occurredAt, displayedComponents: [.date, .hourAndMinute])
            }

            if allowsRecurringConfiguration, linkedRecurringRuleForEditing == nil {
                Toggle("Se repite", isOn: $isRecurring)
                if isRecurring {
                    recurringRows(startTitle: "Primera vez")
                    explanation(recurringExplanation)
                }
            }

            if movementType == .expense && canConfigureOwnershipFields {
                Toggle("Gasto compartido", isOn: $isSharedExpense)
                sharedExpenseRows
            }

            TextField("Nota", text: $notes, axis: .vertical)
                .lineLimit(1...5)
        }
        .movementEditorDetailSection()
    }

    @ViewBuilder
    private func recurringRows(startTitle: String?) -> some View {
        Picker("Cada cuánto", selection: $recurringFrequency) {
            ForEach(RecurringMovementFrequency.allCases) { frequency in
                Text(frequency.displayName).tag(frequency)
            }
        }
        .pickerStyle(.navigationLink)
        // Las cuotas de una deuda son siempre mensuales.
        .disabled(linkedRecurringRuleForEditing?.debtId != nil)

        if let startTitle {
            DatePicker(startTitle, selection: $recurringStartDate, displayedComponents: .date)
        }

        Toggle("Tiene fecha de fin", isOn: $recurringHasEndDate)
        if recurringHasEndDate {
            DatePicker("Última vez", selection: $recurringEndDate, in: recurringStartDate..., displayedComponents: .date)
        }

        automaticRegistrationToggle
        subscriptionToggle
    }

    private func explanation(_ text: String, tint: Color = .secondary) -> some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(tint)
    }

    @ViewBuilder
    private var sharedExpenseRows: some View {
        let linkedCount = linkedReimbursementsForEditedExpense.count

        if isSharedExpense {
            MovementEditorInlineAmountRow(
                label: "Mi parte",
                text: $personalAmountText,
                expression: $personalAmountExpression,
                errorMessage: $amountCalculatorError,
                currencyCode: appCurrencyCode,
                tint: .financeAccent,
                isFocused: $personalAmountFocused,
                onDone: { personalAmountFocused = false }
            )

            if expectedReimbursementForDraftExpense > 0 {
                LabeledContent(
                    "Te deben",
                    value: expectedReimbursementForDraftExpense.asCurrency(code: appCurrencyCode)
                )
            }

            if isEditing, expectedReimbursementForDraftExpense > 0 {
                if recoveredAmountForEditedExpense > 0 {
                    LabeledContent(
                        "Ya te han devuelto",
                        value: recoveredAmountForEditedExpense.asCurrency(code: appCurrencyCode)
                    )
                }
                if reimbursementOverageForEditedExpense > 0 {
                    LabeledContent(
                        "De más",
                        value: reimbursementOverageForEditedExpense.asCurrency(code: appCurrencyCode)
                    )
                }
                Button("Registrar reembolso") {
                    showingQuickReimbursementSheet = true
                }
            }

            if isEditing {
                ForEach(linkedReimbursementsForEditedExpense.prefix(5), id: \.id) { reimbursement in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(reimbursement.concept)
                                .lineLimit(1)
                            Text(reimbursement.occurredAt.asSpanishShortDate())
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(reimbursement.amount.asCurrency(code: appCurrencyCode))
                            .foregroundStyle(.green)
                    }
                }
            }
        }

        if willUnlinkReimbursementsOnSave {
            explanation(
                linkedCount == 1
                    ? "Al guardar, el reembolso dejará de estar vinculado y pasará a ser un ingreso normal."
                    : "Al guardar, los \(linkedCount) reembolsos dejarán de estar vinculados y pasarán a ser ingresos normales.",
                tint: .orange
            )
        }
    }

    @ViewBuilder
    private var linkedRecurringSection: some View {
        if allowsRecurringConfiguration, let rule = linkedRecurringRuleForEditing {
            Section {
                if rule.isActive {
                    Picker("Aplicar cambios", selection: $recurringEditScope) {
                        ForEach(RecurringMovementEditScope.allCases) { scope in
                            Text(scope.title).tag(scope)
                        }
                    }
                    .pickerStyle(.segmented)

                    if recurringEditScope == .thisAndFuture {
                        recurringRows(startTitle: nil)
                    }
                }
            } header: {
                FinanceGlassSectionHeader(title: "Pago recurrente")
            } footer: {
                if !rule.isActive {
                    Text("Ya no se repite. Solo cambiará este movimiento.")
                } else if recurringEditScope == .thisAndFuture {
                    Text("Cambiará desde el \(recurringStartDate.asSpanishShortDate()). Los anteriores conservan su importe.")
                } else {
                    Text("Solo cambiará este movimiento; los próximos siguen igual.")
                }
            }
            .movementEditorDetailSection()
        }
    }

    @ViewBuilder
    private var reimbursementSection: some View {
        if movementType == .income && canConfigureOwnershipFields && isReimbursementIncome {
            Section {
                if let selectedReimbursementExpense {
                    LabeledContent {
                        Text(selectedReimbursementExpense.amount.asCurrency(code: appCurrencyCode))
                    } label: {
                        Text(selectedReimbursementExpense.concept)
                        Text(selectedReimbursementExpense.occurredAt.asSpanishShortDate())
                    }
                } else {
                    Text("El gasto que se devolvía ya no existe.")
                        .foregroundStyle(.secondary)
                }
            } header: {
                FinanceGlassSectionHeader(title: "Te devuelven este gasto")
            }
            .movementEditorDetailSection()
        }
    }

    private func setupDefaults() {
        if !didLoadExistingData, let movementToEdit {
            selectedAccount = movementToEdit.account
            selectedDestinationAccount = movementToEdit.destinationAccount
            movementType = movementToEdit.type
            amountText = movementToEdit.amount.asEditableAmount()
            amountExpression = ""
            concept = movementToEdit.concept
            selectedCategory = movementToEdit.category
            occurredAt = movementToEdit.occurredAt
            notes = movementToEdit.notes

            if movementToEdit.type == .expense,
               let personalAmount = movementToEdit.personalAmount,
               personalAmount >= 0,
               personalAmount <= movementToEdit.amount {
                isSharedExpense = personalAmount < movementToEdit.amount
                if isSharedExpense {
                    personalAmountText = personalAmount.asEditableAmount()
                    personalAmountExpression = ""
                }
            } else {
                isSharedExpense = false
                personalAmountText = ""
                personalAmountExpression = ""
            }

            if movementToEdit.type == .income,
               let reimbursementForId = movementToEdit.reimbursementForId {
                isReimbursementIncome = true
                selectedReimbursementExpense = fetchExpenseMovement(id: reimbursementForId)
            } else {
                isReimbursementIncome = false
                selectedReimbursementExpense = nil
            }

            if let recurring = linkedRecurringRule(for: movementToEdit) {
                isRecurring = recurring.isActive
                registersAutomatically = recurring.registersAutomatically
                isSubscription = recurring.isSubscription
                recurringEditScope = .occurrenceOnly
                recurringFrequency = recurring.frequency
                recurringStartDate = recurringCalendar.startOfDay(
                    for: movementToEdit.recurringScheduledAt ?? recurring.startDate
                )
                if let endDate = recurring.endDate {
                    recurringHasEndDate = true
                    recurringEndDate = recurringCalendar.startOfDay(for: endDate)
                } else {
                    recurringHasEndDate = false
                    recurringEndDate = recurringStartDate
                }
            } else {
                isRecurring = false
                recurringFrequency = .monthly
                recurringStartDate = recurringCalendar.startOfDay(for: movementToEdit.occurredAt)
                recurringHasEndDate = false
                recurringEndDate = recurringStartDate
            }

            if isLinkedReimbursementContext {
                movementType = .income
                isRecurring = false
            }

            didLoadExistingData = true
            return
        }

                if !didLoadExistingData, let walletExpenseDraft {
            movementType = .expense
            amountText = walletExpenseDraft.amount?.asEditableAmount() ?? ""
            amountExpression = ""
            concept = walletExpenseDraft.suggestedConcept
            selectedAccount = nil
            selectedDestinationAccount = nil
            selectedCategory = nil
            occurredAt = walletExpenseDraft.transactionDate
            notes = ""
            isRecurring = false
            isSharedExpense = false
            isReimbursementIncome = false
            selectedReimbursementExpense = nil
            recurringFrequency = .monthly
            recurringStartDate = recurringCalendar.startOfDay(for: occurredAt)
            recurringHasEndDate = false
            recurringEndDate = recurringStartDate
            didLoadExistingData = true
            return
        }

        if !didLoadExistingData, let receiptScanDraft {
            movementType = .expense
            amountText = receiptScanDraft.amount?.asEditableAmount() ?? ""
            amountExpression = ""
            concept = receiptScanDraft.merchant ?? Self.scannedExpenseConcept
            selectedAccount = nil
            selectedDestinationAccount = nil
            selectedCategory = nil
            occurredAt = receiptScanDraft.occurredAt ?? Date()
            notes = ""
            isRecurring = false
            isSharedExpense = false
            isReimbursementIncome = false
            selectedReimbursementExpense = nil
            recurringFrequency = .monthly
            recurringStartDate = recurringCalendar.startOfDay(for: occurredAt)
            recurringHasEndDate = false
            recurringEndDate = recurringStartDate
            didLoadExistingData = true
            return
        }

        if !didLoadExistingData, let movementToDuplicate {
            let draft = movementToDuplicate.duplicatedForNewEntry()
            selectedAccount = draft.account?.isActive == true ? draft.account : nil
            selectedDestinationAccount = draft.destinationAccount?.isActive == true ? draft.destinationAccount : nil
            movementType = draft.type
            amountText = draft.amount.asEditableAmount()
            concept = draft.concept
            selectedCategory = draft.category
            occurredAt = draft.occurredAt
            notes = draft.notes
            isSharedExpense = draft.type == .expense && draft.normalizedPersonalAmount != nil
            if isSharedExpense, let personalAmount = draft.normalizedPersonalAmount {
                personalAmountText = personalAmount.asEditableAmount()
            }
            isRecurring = false
            isReimbursementIncome = false
            selectedReimbursementExpense = nil
            didLoadExistingData = true
        }

        if let preselectedType {
            movementType = preselectedType
        }

        if concept.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           let prefilledConcept,
           !prefilledConcept.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            concept = prefilledConcept
        }

        if let preselectedAccountID,
            let matchingAccount = accountsSortedByBankThenName.first(where: { $0.id == preselectedAccountID }) {
            selectedAccount = matchingAccount
        }

        if let linkedReimbursementExpenseID,
           let linkedExpense = fetchExpenseMovement(id: linkedReimbursementExpenseID) {
            selectedReimbursementExpense = linkedExpense
            isReimbursementIncome = true
            selectedCategory = linkedExpense.category

            if selectedAccount == nil {
                selectedAccount = activeReimbursementAccount(for: linkedExpense)
            }

            if concept.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                concept = "Reembolso: \(linkedExpense.concept)"
            }

            movementType = .income
            isRecurring = false
        }

        if selectedAccount == nil {
            selectedAccount = accountsSortedByBankThenName.first
        }
        if selectedDestinationAccount == nil {
            selectedDestinationAccount = accountsSortedByBankThenName.dropFirst().first ?? accountsSortedByBankThenName.first
        }
        recurringFrequency = .monthly
        recurringStartDate = recurringCalendar.startOfDay(for: occurredAt)
        recurringEndDate = recurringStartDate

        ensureTransferAccountsAreDifferent()
    }

    private func parseHeroAmount() -> Decimal {
        parsedAmount(display: amountText, expression: amountExpression)
    }

    private func parsePersonalAmount() -> Decimal {
        parsedAmount(display: personalAmountText, expression: personalAmountExpression)
    }

    private func parsedAmount(display: String, expression: String) -> Decimal {
        if AmountExpressionEvaluator.containsExpression(expression) {
            if let preview = AmountExpressionEvaluator.previewValue(for: expression) {
                return preview
            }
            return EditableAmount.parse(display) ?? 0
        }
        return EditableAmount.parse(display) ?? 0
    }

    private func scheduleAmountExpressionFinalization(_ action: @escaping @MainActor () -> Void) {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(120))
            action()
        }
    }

    private func dismissAmountKeyboardIfActive() {
        guard heroFocusedField == .amount || personalAmountFocused else { return }

        finalizeAmountExpression(expression: &amountExpression, amount: &amountText)
        finalizeAmountExpression(expression: &personalAmountExpression, amount: &personalAmountText)
        heroFocusedField = nil
        personalAmountFocused = false
    }

    private func finalizeAmountExpression(expression: inout String, amount: inout String) {
        guard AmountExpressionEvaluator.containsExpression(expression) else {
            expression = ""
            return
        }

        switch AmountExpressionEvaluator.evaluate(expression) {
        case .success(let value):
            amount = value.asEditableAmount()
            expression = ""
            amountCalculatorError = nil
        case .failure(let error):
            amountCalculatorError = error.localizedDescription
            amountCalculatorErrorHaptic += 1
        }
    }

    @discardableResult
    private func resolveAmountExpression(expression: inout String, amount: inout String) -> Bool {
        guard AmountExpressionEvaluator.containsExpression(expression) else { return true }

        switch AmountExpressionEvaluator.evaluate(expression) {
        case .success(let value):
            amount = value.asEditableAmount()
            expression = ""
            amountCalculatorError = nil
            return true
        case .failure(let error):
            validationMessage = error.localizedDescription
            showingValidationAlert = true
            amountCalculatorError = error.localizedDescription
            amountCalculatorErrorHaptic += 1
            return false
        }
    }

    private func parseAmount() -> Decimal {
        parseHeroAmount()
    }

    private func normalizedPersonalAmountForExpense(totalAmount: Decimal, rawPersonalAmount: Decimal?) -> Decimal? {
        guard let rawPersonalAmount else { return nil }
        guard rawPersonalAmount < totalAmount else { return nil }
        return max(rawPersonalAmount, 0)
    }

    private func saveMovement() {
        if isLinkedReimbursementContext {
            movementType = .income
        }

        CrashReportService.shared.recordBreadcrumb("Guardando movimiento de tipo \(movementType.displayName)")
        recordSaveDiagnostic("start")

        recordSaveDiagnostic("resolve_account_before")
        guard let selectedAccount else {
            recordSaveDiagnostic("resolve_account_failed")
            validationMessage = "Selecciona una cuenta."
            showingValidationAlert = true
            return
        }
        recordSaveDiagnostic("resolve_account_after", accountID: selectedAccount.id)

        if let movementToEdit, movementTouchesArchivedAccount(movementToEdit) {
            validationMessage = "No se puede editar un movimiento asociado a una cuenta archivada. Sus movimientos se conservan solo como histórico."
            showingValidationAlert = true
            return
        }

        guard selectedAccount.isActive else {
            validationMessage = "Selecciona una cuenta activa. Las cuentas archivadas solo se conservan como histórico."
            showingValidationAlert = true
            return
        }

        let trimmedConcept = concept.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedConcept.isEmpty else {
            recordSaveDiagnostic("validate_concept_failed", accountID: selectedAccount.id)
            validationMessage = "El concepto es obligatorio."
            showingValidationAlert = true
            return
        }

        if movementType != .transfer {
            recordSaveDiagnostic("resolve_category_before", accountID: selectedAccount.id)
            guard selectedCategory != nil else {
                recordSaveDiagnostic("resolve_category_failed", accountID: selectedAccount.id)
                validationMessage = "Elige una categoría."
                showingValidationAlert = true
                return
            }
            recordSaveDiagnostic("resolve_category_after", accountID: selectedAccount.id, categoryID: selectedCategory?.id)
        }

        recordSaveDiagnostic("parse_amount_before", accountID: selectedAccount.id, categoryID: selectedCategory?.id)
        if !resolveAmountExpression(expression: &amountExpression, amount: &amountText) {
            recordSaveDiagnostic("parse_amount_failed", accountID: selectedAccount.id, categoryID: selectedCategory?.id)
            return
        }
        let amount = parseAmount()
        guard amount > 0 else {
            recordSaveDiagnostic("parse_amount_failed", accountID: selectedAccount.id, categoryID: selectedCategory?.id)
            validationMessage = "El importe debe ser mayor que cero."
            showingValidationAlert = true
            return
        }

        if receiptCurrencyMismatch && !hasConfirmedReceiptCurrencyMismatch {
            validationMessage = "Revisa o convierte manualmente el importe del ticket antes de guardarlo y confirma la casilla correspondiente."
            showingValidationAlert = true
            return
        }

        if receiptAmountIsAmbiguous && !hasConfirmedReceiptAmount {
            validationMessage = "Revisa el importe sugerido por el ticket y confirma la casilla correspondiente antes de guardarlo."
            showingValidationAlert = true
            return
        }

        recordSaveDiagnostic("parse_amount_after", accountID: selectedAccount.id, categoryID: selectedCategory?.id)

        // El importe decide cuánto baja la deuda y cómo quedan sus cuotas.
        if let movementToEdit, movementToEdit.isEarlyRepayment,
           movementToEdit.amount != amount || movementType != .expense {
            validationMessage = "Es una amortización de una deuda. Para cambiar el importe, bórrala y vuelve a añadirla desde la deuda."
            showingValidationAlert = true
            return
        }

        let personalAmountForStats: Decimal?
        if movementType == .expense && isSharedExpense && canConfigureOwnershipFields {
            if !resolveAmountExpression(expression: &personalAmountExpression, amount: &personalAmountText) {
                return
            }
            let personalAmount = parsePersonalAmount()

            guard personalAmount >= 0 else {
                recordSaveDiagnostic("parse_personal_amount_negative", accountID: selectedAccount.id, categoryID: selectedCategory?.id)
                validationMessage = "Tu parte no puede ser negativa."
                showingValidationAlert = true
                return
            }

            guard personalAmount <= amount else {
                recordSaveDiagnostic("parse_personal_amount_exceeds_total", accountID: selectedAccount.id, categoryID: selectedCategory?.id)
                validationMessage = "Tu parte no puede superar el importe total del gasto."
                showingValidationAlert = true
                return
            }

            personalAmountForStats = personalAmount
        } else {
            personalAmountForStats = nil
        }

        let normalizedPersonalAmountForStats = movementType == .expense
            ? normalizedPersonalAmountForExpense(totalAmount: amount, rawPersonalAmount: personalAmountForStats)
            : nil

        let reimbursementForID: UUID?
        if movementType == .income && isReimbursementIncome && canConfigureOwnershipFields {
            recordSaveDiagnostic("resolve_reimbursement_before", accountID: selectedAccount.id, categoryID: selectedCategory?.id)
            if let linkedExpense = selectedReimbursementExpense {
                reimbursementForID = linkedExpense.id
            } else if let existingReimbursementForID = movementToEdit?.reimbursementForId,
                      fetchExpenseMovement(id: existingReimbursementForID) != nil {
                reimbursementForID = existingReimbursementForID
            } else {
                recordSaveDiagnostic("resolve_reimbursement_failed", accountID: selectedAccount.id, categoryID: selectedCategory?.id)
                validationMessage = "No se pudo resolver el gasto vinculado para este reembolso."
                showingValidationAlert = true
                return
            }
            recordSaveDiagnostic("resolve_reimbursement_after", accountID: selectedAccount.id, categoryID: selectedCategory?.id, reimbursementForID: reimbursementForID)

            if let linkedExpense = selectedReimbursementExpense,
               linkedExpense.account?.isArchived == true,
               linkedExpense.account?.id == selectedAccount.id {
                validationMessage = "El reembolso de un gasto de una cuenta archivada debe registrarse en otra cuenta activa distinta."
                showingValidationAlert = true
                return
            }
        } else {
            reimbursementForID = nil
        }

        if movementType == .transfer {
            guard let selectedDestinationAccount else {
                recordSaveDiagnostic("resolve_destination_account_failed", accountID: selectedAccount.id)
                validationMessage = "Selecciona una cuenta destino para la transferencia."
                showingValidationAlert = true
                return
            }

            guard selectedDestinationAccount.isActive else {
                validationMessage = "Selecciona una cuenta destino activa."
                showingValidationAlert = true
                return
            }

            guard selectedDestinationAccount.id != selectedAccount.id else {
                recordSaveDiagnostic("resolve_destination_account_same_as_source", accountID: selectedAccount.id)
                validationMessage = "La cuenta origen y destino no pueden ser la misma."
                showingValidationAlert = true
                return
            }
        }

        let notes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        let recurringConfiguration: (startDate: Date, endDate: Date?, anchorDay: Int)?

        if isRecurring && allowsRecurringConfiguration {
            let normalizedStart = recurringCalendar.startOfDay(for: recurringStartDate)
            let normalizedEnd = recurringHasEndDate ? recurringCalendar.startOfDay(for: recurringEndDate) : nil

            if let normalizedEnd, normalizedEnd < normalizedStart {
                recordSaveDiagnostic("validate_recurring_end_failed", accountID: selectedAccount.id, categoryID: selectedCategory?.id, reimbursementForID: reimbursementForID)
                validationMessage = "La fecha de fin no puede ser anterior al inicio."
                showingValidationAlert = true
                return
            }

            recurringConfiguration = (
                startDate: normalizedStart,
                endDate: normalizedEnd,
                anchorDay: recurringCalendar.component(.day, from: normalizedStart)
            )
        } else {
            recurringConfiguration = nil
        }

        if isRecurring && !isEditing && allowsRecurringConfiguration {
            guard let recurringConfiguration else { return }

            let recurringMovement = RecurringMovement(
                concept: trimmedConcept,
                amount: amount,
                type: movementType,
                frequency: recurringFrequency,
                dayOfMonth: recurringConfiguration.anchorDay,
                startDate: recurringConfiguration.startDate,
                endDate: recurringConfiguration.endDate,
                account: selectedAccount,
                destinationAccount: movementType == .transfer ? selectedDestinationAccount : nil,
                category: movementType == .transfer ? nil : selectedCategory,
                notes: notes,
                isActive: true,
                autoRegisterFrom: automaticRegistrationStart(recurringConfiguration.startDate),
                isSubscription: movementType == .expense && isSubscription
            )

            recordSaveDiagnostic("insert_recurring_before", accountID: selectedAccount.id, categoryID: selectedCategory?.id, reimbursementForID: reimbursementForID)
            modelContext.insert(recurringMovement)
            recordSaveDiagnostic("insert_recurring_after", accountID: selectedAccount.id, categoryID: selectedCategory?.id, reimbursementForID: reimbursementForID)
            saveContextAndDismiss()
            return
        }

        let editedMovementWasExpense = movementToEdit?.type == .expense
        var movementForBudgetReevaluation: Movement?

        if let movementToEdit {
            recordSaveDiagnostic("update_existing_before", accountID: selectedAccount.id, categoryID: selectedCategory?.id, reimbursementForID: reimbursementForID)
            revertMovementImpact(movementToEdit)

            recordSaveDiagnostic("apply_impact_before", accountID: selectedAccount.id, categoryID: selectedCategory?.id, reimbursementForID: reimbursementForID)
            let resultingBalance = applyMovementImpact(
                type: movementType,
                amount: amount,
                sourceAccount: selectedAccount,
                destinationAccount: movementType == .transfer ? selectedDestinationAccount : nil
            )
            recordSaveDiagnostic("apply_impact_after", accountID: selectedAccount.id, categoryID: selectedCategory?.id, reimbursementForID: reimbursementForID)

            movementToEdit.concept = trimmedConcept
            movementToEdit.amount = amount
            movementToEdit.type = movementType
            movementToEdit.occurredAt = occurredAt
            movementToEdit.account = selectedAccount
            movementToEdit.destinationAccount = movementType == .transfer ? selectedDestinationAccount : nil
            movementToEdit.category = movementType == .transfer ? nil : selectedCategory
            movementToEdit.notes = notes
            movementToEdit.resultingBalance = resultingBalance
            movementToEdit.personalAmount = normalizedPersonalAmountForStats
            movementToEdit.reimbursementForId = movementType == .income ? reimbursementForID : nil

            let shouldUnlinkExistingReimbursements = movementType != .expense || normalizedPersonalAmountForStats == nil
            if shouldUnlinkExistingReimbursements {
                do {
                    try unlinkReimbursementsLinkedToExpense(expenseID: movementToEdit.id)
                } catch {
                    modelContext.rollback()
                    validationMessage = "No se pudieron actualizar los reembolsos vinculados: \(error.localizedDescription)"
                    showingValidationAlert = true
                    return
                }
            }

            if let recurring = linkedRecurringRule(for: movementToEdit) {
                if recurring.isActive, recurringEditScope == .thisAndFuture {
                    guard let recurringConfiguration else { return }
                    let boundaryDate = movementToEdit.recurringScheduledAt ?? recurringStartDate
                    let targetRule = RecurringMovementService.ruleForFutureChanges(
                        from: recurring,
                        boundaryDate: boundaryDate,
                        movements: movements,
                        in: modelContext
                    )

                    targetRule.concept = trimmedConcept
                    targetRule.amount = amount
                    targetRule.type = movementType
                    targetRule.frequency = recurringFrequency
                    targetRule.dayOfMonth = recurringFrequency == recurring.frequency
                        ? recurring.dayOfMonth
                        : recurringCalendar.component(.day, from: boundaryDate)
                    targetRule.endDate = recurringConfiguration.endDate
                    targetRule.account = selectedAccount
                    targetRule.destinationAccount = movementType == .transfer ? selectedDestinationAccount : nil
                    targetRule.category = movementType == .transfer ? nil : selectedCategory
                    // Al activarlo ahora no se anotan de golpe las fechas ya pasadas.
                    targetRule.autoRegisterFrom = automaticRegistrationStart(
                        recurring.autoRegisterFrom ?? recurringCalendar.startOfDay(for: Date())
                    )
                    targetRule.isSubscription = movementType == .expense && isSubscription
                    targetRule.notes = notes
                    targetRule.isActive = true
                    targetRule.updatedAt = Date()
                    movementToEdit.recurringRuleId = targetRule.id
                }

                if movementToEdit.recurringScheduledAt == nil {
                    movementToEdit.recurringScheduledAt = recurringCalendar.startOfDay(for: movementToEdit.occurredAt)
                }
            } else if isRecurring {
                guard let recurringConfiguration else { return }

                    let recurring = RecurringMovement(
                        concept: trimmedConcept,
                        amount: amount,
                        type: movementType,
                        frequency: recurringFrequency,
                        dayOfMonth: recurringConfiguration.anchorDay,
                        startDate: recurringConfiguration.startDate,
                        endDate: recurringConfiguration.endDate,
                        account: selectedAccount,
                        destinationAccount: movementType == .transfer ? selectedDestinationAccount : nil,
                        category: movementType == .transfer ? nil : selectedCategory,
                        notes: notes,
                        isActive: true,
                        autoRegisterFrom: automaticRegistrationStart(recurringConfiguration.startDate),
                        isSubscription: movementType == .expense && isSubscription
                    )
                    modelContext.insert(recurring)
                    movementToEdit.recurringRuleId = recurring.id
                    movementToEdit.recurringScheduledAt = recurringCalendar.startOfDay(for: movementToEdit.occurredAt)
            } else {
                movementToEdit.recurringRuleId = nil
                movementToEdit.recurringScheduledAt = nil
            }

            movementToEdit.updatedAt = Date()
            recordSaveDiagnostic("update_existing_after", accountID: selectedAccount.id, categoryID: selectedCategory?.id, reimbursementForID: reimbursementForID)
        } else {
            recordSaveDiagnostic("apply_impact_before", accountID: selectedAccount.id, categoryID: selectedCategory?.id, reimbursementForID: reimbursementForID)
            let resultingBalance = applyMovementImpact(
                type: movementType,
                amount: amount,
                sourceAccount: selectedAccount,
                destinationAccount: movementType == .transfer ? selectedDestinationAccount : nil
            )
            recordSaveDiagnostic("apply_impact_after", accountID: selectedAccount.id, categoryID: selectedCategory?.id, reimbursementForID: reimbursementForID)

            recordSaveDiagnostic("create_movement_before", accountID: selectedAccount.id, categoryID: selectedCategory?.id, reimbursementForID: reimbursementForID)
            let movement = Movement(
                concept: trimmedConcept,
                amount: amount,
                type: movementType,
                occurredAt: occurredAt,
                account: selectedAccount,
                destinationAccount: movementType == .transfer ? selectedDestinationAccount : nil,
                category: movementType == .transfer ? nil : selectedCategory,
                notes: notes,
                resultingBalance: resultingBalance,
                personalAmount: normalizedPersonalAmountForStats,
                reimbursementForId: movementType == .income ? reimbursementForID : nil
            )
            
            recordSaveDiagnostic("insert_movement_before", accountID: selectedAccount.id, categoryID: selectedCategory?.id, reimbursementForID: reimbursementForID)
            modelContext.insert(movement)
            recordSaveDiagnostic("insert_movement_after", accountID: selectedAccount.id, categoryID: selectedCategory?.id, reimbursementForID: reimbursementForID)

            if movementType == .expense {
                movementForBudgetReevaluation = movement
            }
        }

        guard rebuildHistoricalBalances() else { return }

        saveContextAndDismiss(
            reevaluateBudgetsAfterSave: movementType == .expense || editedMovementWasExpense,
            budgetMovementToAppendAfterSave: movementForBudgetReevaluation
        )
    }

    @ViewBuilder
    private var automaticRegistrationToggle: some View {
        Toggle(
            movementType == .transfer ? "Anotarla automáticamente" : "Anotarlo automáticamente",
            isOn: $registersAutomatically
        )
    }

    @ViewBuilder
    private var subscriptionToggle: some View {
        if movementType == .expense, linkedRecurringRuleForEditing?.debtId == nil {
            Toggle("Es una suscripción", isOn: $isSubscription)
        }
    }

    private var recurringExplanation: String {
        let isTransfer = movementType == .transfer
        guard registersAutomatically else {
            return isTransfer
                ? "Se guardará como pendiente. No moverá el saldo de las cuentas hasta que la confirmes."
                : "Se guardará como pendiente recurrente. No afectará al saldo hasta confirmar el cobro/pago."
        }
        var text = isTransfer
            ? "Al llegar el día se anotará cuando abras la app y moverá el saldo de las dos cuentas. Finance no mueve dinero: prográmala también en tu banco."
            : "Al llegar el día se anotará con este importe cuando abras la app. Si el importe cambia cada vez, como la luz o el agua, es mejor confirmarlo a mano."
        if recurringCalendar.startOfDay(for: recurringStartDate) < recurringCalendar.startOfDay(for: Date()) {
            text += isTransfer
                ? " También se anotarán las que ya han pasado desde la fecha elegida."
                : " También se anotarán los que ya han pasado desde la fecha elegida."
        }
        return text
    }

    private func automaticRegistrationStart(_ date: Date) -> Date? {
        registersAutomatically ? date : nil
    }

    private func saveContextAndDismiss(
        reevaluateBudgetsAfterSave: Bool = false,
        budgetMovementToAppendAfterSave: Movement? = nil
    ) {
        do {
            recordSaveDiagnostic("modelContext_save_before")
            try modelContext.save()
            recordSaveDiagnostic("modelContext_save_after")

            if reevaluateBudgetsAfterSave {
                recordSaveDiagnostic("budget_reevaluate_before")
                reevaluateBudgetNotifications(appending: budgetMovementToAppendAfterSave)
                recordSaveDiagnostic("budget_reevaluate_after")
            } else {
                recordSaveDiagnostic("budget_reevaluate_skipped")
            }

            dismiss()
        } catch {
            recordSaveDiagnostic("modelContext_save_failed", error: error)
            modelContext.rollback()
            validationMessage = "No se pudo guardar el movimiento: \(error.localizedDescription)"
            showingValidationAlert = true
        }
    }

    private func recordSaveDiagnostic(
        _ checkpoint: String,
        accountID: UUID? = nil,
        categoryID: UUID? = nil,
        reimbursementForID: UUID? = nil,
        error: Error? = nil
    ) {
        var parts = [
            "AddMovement.save",
            "checkpoint=\(checkpoint)",
            "type=\(movementType.rawValue)",
            "edit=\(isEditing)",
            "rec=\(isRecurring)",
            "shared=\(isSharedExpense)",
            "reimb=\(isReimbursementIncome)",
            "counts=\(accounts.count)/\(categories.count)/\(movements.count)",
            "amountEmpty=\(amountText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)",
            "personalEmpty=\(personalAmountText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)"
        ]

        if let movementID = movementToEdit?.id {
            parts.append("movement=\(shortID(movementID))")
        }
        if let selectedAccountID = selectedAccount?.id {
            parts.append("selectedAccount=\(shortID(selectedAccountID))")
        }
        if movementType == .transfer, let selectedDestinationAccountID = selectedDestinationAccount?.id {
            parts.append("selectedDestination=\(shortID(selectedDestinationAccountID))")
        }
        if let selectedCategoryID = selectedCategory?.id {
            parts.append("selectedCategory=\(shortID(selectedCategoryID))")
        }
        if let selectedReimbursementExpenseID = selectedReimbursementExpense?.id {
            parts.append("selectedReimbExpense=\(shortID(selectedReimbursementExpenseID))")
        }
        if let accountID {
            parts.append("account=\(shortID(accountID))")
        }
        if let categoryID {
            parts.append("category=\(shortID(categoryID))")
        }
        if let reimbursementForID {
            parts.append("reimbursementFor=\(shortID(reimbursementForID))")
        }
        if let error {
            parts.append("errorType=\(type(of: error))")
            parts.append("error=\(error.localizedDescription)")
        }

        CrashReportService.shared.recordDiagnosticEvent(parts.joined(separator: " "))
    }

    private func shortID(_ id: UUID) -> String {
        String(id.uuidString.prefix(8))
    }

    private func reevaluateBudgetNotifications(appending movement: Movement? = nil) {
        guard let activeBudget = BudgetHistory.current(in: budgets), activeBudget.isActive else { return }

        var updatedMovements = movements
        if let movement, !updatedMovements.contains(where: { $0.id == movement.id }) {
            updatedMovements.append(movement)
        }

        BudgetService.evaluateAndNotify(budget: activeBudget, movements: updatedMovements)
    }

    @discardableResult
    private func applyMovementImpact(
        type: MovementType,
        amount: Decimal,
        sourceAccount: BankAccount,
        destinationAccount: BankAccount?
    ) -> Decimal {
        sourceAccount.currency = appCurrencyCode

        switch type {
        case .expense:
            sourceAccount.balance -= amount
        case .income:
            sourceAccount.balance += amount
        case .transfer:
            let sourceInvestedAmountBeforeImpact = sourceAccount.effectiveInvestedAmount
            sourceAccount.balance -= amount
            if sourceAccount.isInvestmentAccount {
                sourceAccount.investedAmount = max(0, sourceInvestedAmountBeforeImpact - amount)
            }
            if let destinationAccount {
                destinationAccount.currency = appCurrencyCode
                let destinationInvestedAmountBeforeImpact = destinationAccount.effectiveInvestedAmount
                destinationAccount.balance += amount
                if destinationAccount.isInvestmentAccount {
                    destinationAccount.investedAmount = destinationInvestedAmountBeforeImpact + amount
                }
                destinationAccount.updatedAt = Date()
            }
        }

        sourceAccount.updatedAt = Date()
        return sourceAccount.balance
    }

    private func revertMovementImpact(_ movement: Movement) {
        guard let sourceAccount = movement.account else { return }

        switch movement.type {
        case .expense:
            sourceAccount.balance += movement.amount
        case .income:
            sourceAccount.balance -= movement.amount
        case .transfer:
            let sourceInvestedAmountBeforeImpact = sourceAccount.effectiveInvestedAmount
            sourceAccount.balance += movement.amount
            if sourceAccount.isInvestmentAccount {
                sourceAccount.investedAmount = sourceInvestedAmountBeforeImpact + movement.amount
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

        sourceAccount.updatedAt = Date()
    }

    @discardableResult
    private func rebuildHistoricalBalances() -> Bool {
        do {
            _ = try MovementBalanceService.rebuild(in: modelContext)
            return true
        } catch {
            modelContext.rollback()
            CrashReportService.shared.recordDiagnosticEvent(
                "MovementBalanceService.rebuild failed error=\(error.localizedDescription)"
            )
            validationMessage = "No se pudo reconstruir el historial de saldos: \(error.localizedDescription)"
            showingValidationAlert = true
            return false
        }
    }

    private func ensureTransferAccountsAreDifferent() {
        guard let selectedAccount else { return }
        if selectedDestinationAccount?.id == selectedAccount.id {
            selectedDestinationAccount = accountsSortedByBankThenName.first(where: { $0.id != selectedAccount.id })
        }
    }

    private func activeReimbursementAccount(for expense: Movement) -> BankAccount? {
        activeAccounts.sorted { lhs, rhs in
            lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
        .first { account in
            guard expense.account?.isArchived == true, let archivedExpenseAccountID = expense.account?.id else { return true }
            return account.id != archivedExpenseAccountID
        }
    }

    private func movementTouchesArchivedAccount(_ movement: Movement) -> Bool {
        if movement.account?.isArchived == true || movement.destinationAccount?.isArchived == true {
            return true
        }

        guard movement.type == .income, let reimbursementForId = movement.reimbursementForId else { return false }
        do {
            return try fetchMovement(id: reimbursementForId)?.account?.isArchived == true
        } catch {
            // Keep the historical movement locked if the directed lookup fails.
            return true
        }
    }

    private func unlinkReimbursementsLinkedToExpense(expenseID: UUID) throws {
        let linkedReimbursements = try fetchReimbursements(for: expenseID)
        for movement in linkedReimbursements {
            movement.reimbursementForId = nil
            movement.updatedAt = Date()
        }
    }

    private func fetchExpenseMovement(id: UUID) -> Movement? {
        do {
            let movement = try fetchMovement(id: id)
            return movement?.type == .expense ? movement : nil
        } catch {
            return nil
        }
    }

    private func fetchMovement(id: UUID) throws -> Movement? {
        var descriptor = FetchDescriptor<Movement>(predicate: #Predicate { movement in
            movement.id == id
        })
        descriptor.fetchLimit = 1
        return try modelContext.fetch(descriptor).first
    }

    private func fetchReimbursements(for expenseID: UUID) throws -> [Movement] {
        let descriptor = FetchDescriptor<Movement>(predicate: #Predicate { movement in
            movement.typeRaw == "income" && movement.reimbursementForId == expenseID
        })
        return try modelContext.fetch(descriptor)
    }

    private func linkedRecurringRule(for movement: Movement) -> RecurringMovement? {
        guard let recurringRuleId = movement.recurringRuleId else { return nil }
        return recurringMovements.first(where: { $0.id == recurringRuleId })
    }
}

private enum MovementEditorPicker: String, Identifiable {
    case type, account, destination, category

    var id: String { rawValue }
}

enum MovementDraftHeroField: Hashable {
    case concept
    case amount
}

private extension View {
    func movementEditorSheetPresentation(isEditing: Bool) -> some View {
        presentationDetents([.large])
            .presentationDragIndicator(.visible)
            .interactiveDismissDisabled(isEditing)
    }
}

private struct MovementEditorInlineAmountRow: View {
    let label: String
    @Binding var text: String
    @Binding var expression: String
    @Binding var errorMessage: String?
    let currencyCode: String
    let tint: Color
    var isFocused: FocusState<Bool>.Binding
    var onDone: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(label)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .fixedSize()

            AmountCalculatorInlineAmountField(
                displayAmount: $text,
                expression: $expression,
                errorMessage: $errorMessage,
                placeholder: label,
                font: .title3.weight(.bold),
                tint: tint,
                focus: isFocused,
                onDone: onDone
            )

            CurrencySymbolLabel(code: currencyCode, companion: .inline)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(label)
        .accessibilityValue("\(text) \(AppCurrency.displayName(for: currencyCode))")
    }
}

private struct DismissAmountKeyboardKey: EnvironmentKey {
#if swift(>=6.0)
    static let defaultValue: @MainActor @Sendable () -> Void = {}
#else
    static let defaultValue: () -> Void = {}
#endif
}

private extension EnvironmentValues {
#if swift(>=6.0)
    var dismissAmountKeyboard: @MainActor @Sendable () -> Void {
        get { self[DismissAmountKeyboardKey.self] }
        set { self[DismissAmountKeyboardKey.self] = newValue }
    }
#else
    var dismissAmountKeyboard: () -> Void {
        get { self[DismissAmountKeyboardKey.self] }
        set { self[DismissAmountKeyboardKey.self] = newValue }
    }
#endif
}

private struct MovementEditorDetailSectionModifier: ViewModifier {
    @Environment(\.dismissAmountKeyboard) private var dismissAmountKeyboard

    func body(content: Content) -> some View {
        content
            .simultaneousGesture(TapGesture().onEnded {
                dismissAmountKeyboard()
            })
            .financeGlassFormSection()
    }
}

private extension View {
    func movementEditorDetailSection() -> some View {
        modifier(MovementEditorDetailSectionModifier())
    }
}
