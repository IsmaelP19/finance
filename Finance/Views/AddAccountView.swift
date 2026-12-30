//
//  AddAccountView.swift
//  Finance
//
//  Created by Ismael Pérez on 11/02/2026.
//

import SwiftUI
import SwiftData

/// Formulario para crear una nueva cuenta bancaria o editar una existente.
struct AddAccountView: View {
    private static let bankLookbackDays = 30

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @AppStorage(AppCurrency.storageKey) private var appCurrencyCode = AppCurrency.fallbackCode

    @Query(sort: [SortDescriptor(\Bank.name)]) private var banks: [Bank]
    @Query private var recentMovements: [Movement]

    /// Si se pasa una cuenta existente, se edita. Si es nil, se crea una nueva.
    var existingAccount: BankAccount?

    @State private var name: String = ""
    @State private var selectedBank: Bank?
    @State private var accountType: AccountType?
    @State private var balanceText: String = ""
    @State private var investedAmountText: String = ""
    @State private var marketValueText: String = ""
    @State private var notes: String = ""
    @State private var activeSheet: AccountFormSheet?
    @State private var pendingSheet: AccountFormSheet?

    @State private var showingValidationAlert = false
    @State private var validationMessage = ""

    init(existingAccount: BankAccount? = nil) {
        self.existingAccount = existingAccount

        let lookbackStart = Calendar.current.date(
            byAdding: .day,
            value: -Self.bankLookbackDays,
            to: Date()
        ) ?? .distantPast

        _recentMovements = Query(filter: #Predicate<Movement> { movement in
            movement.occurredAt >= lookbackStart
        })
    }

    private var isEditing: Bool { existingAccount != nil }

    private var navigationTitle: String {
        isEditing ? "Editar cuenta" : "Nueva cuenta"
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Nombre") {
                        TextField("Nómina, ahorro…", text: $name)
                            .textInputAutocapitalization(.sentences)
                            .multilineTextAlignment(.trailing)
                            .accessibilityLabel("Nombre de la cuenta")
                    }
                    FinanceSelectionRow("Banco", value: selectedBank?.name) {
                        activeSheet = .bankPicker
                    } icon: {
                        if let selectedBank {
                            Image(systemName: selectedBank.iconName)
                                .foregroundStyle(selectedBank.color)
                        }
                    }
                    FinanceSelectionRow("Tipo", value: accountType?.displayName) {
                        activeSheet = .typePicker
                    }
                }
                .financeGlassFormSection()

                Section {
                    if accountType == .investment {
                        amountField("Invertido", text: $investedAmountText)
                        amountField("Valor de mercado", text: $marketValueText)
                    } else {
                        amountField("Saldo actual", text: $balanceText)
                    }
                } footer: {
                    if accountType == .investment {
                        Text("«Invertido» es el dinero que has puesto; «Valor de mercado», lo que vale hoy.")
                    }
                }
                .financeGlassFormSection()

                Section {
                    TextField("Notas (opcional)", text: $notes, axis: .vertical)
                        .lineLimit(1...6)
                        .accessibilityLabel("Notas")
                }
                .financeGlassFormSection()
            }
            .financeFormContainer()
            .navigationTitle(navigationTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    FinanceCancelButton { dismiss() }
                }

                ToolbarItem(placement: .confirmationAction) {
                    FinanceConfirmButton(isEditing ? "Guardar cuenta" : "Añadir cuenta") { saveAccount() }
                }
            }
            .onAppear {
                loadExistingData()
            }
            .onChange(of: accountType) { _, newType in
                if newType == .investment {
                    if investedAmountText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        investedAmountText = balanceText
                    }
                    if marketValueText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        marketValueText = balanceText
                    }
                }
            }
            .alert("Faltan datos", isPresented: $showingValidationAlert) {
                Button("Aceptar", role: .cancel) {}
            } message: {
                Text(validationMessage)
            }
            .sheet(item: $activeSheet, onDismiss: presentPendingSheet) { sheet in
                switch sheet {
                case .bankPicker:
                    AccountBankPickerSheet(
                        banks: banks,
                        recentMovements: recentMovements,
                        selection: $selectedBank
                    ) { suggestedName in
                        pendingSheet = .createBank(name: suggestedName)
                    }
                case .typePicker:
                    AccountTypePickerSheet(selection: $accountType)
                case .createBank(let name):
                    CreateBankSheet(name: name, existingBanks: banks) { createdBank in
                        selectedBank = createdBank
                    }
                }
            }
        }
    }

    private func amountField(_ title: String, text: Binding<String>) -> some View {
        LabeledContent(title) {
            HStack(spacing: 4) {
                TextField("0,00", text: text)
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
                    .accessibilityLabel(title)
                Text(AppCurrency.symbol(for: appCurrencyCode)).foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Lógica

    /// Carga los datos de la cuenta existente en los campos del formulario.
    private func loadExistingData() {
        guard let account = existingAccount else { return }
        name = account.name
        selectedBank = account.bank
        accountType = account.accountType
        balanceText = account.balance.asEditableAmount()
        investedAmountText = account.effectiveInvestedAmount.asEditableAmount()
        marketValueText = account.effectiveMarketValue.asEditableAmount()
        notes = account.notes
    }

    private func parseDecimal(_ text: String) -> Decimal {
        EditableAmount.parse(text) ?? 0
    }

    /// Valida y guarda la cuenta (nueva o editada).
    private func saveAccount() {
        guard !name.trimmingCharacters(in: .whitespaces).isEmpty else {
            return fail("Escribe un nombre para la cuenta.")
        }
        guard selectedBank != nil else {
            return fail("Elige un banco o crea uno nuevo.")
        }
        guard let accountType else {
            return fail("Elige el tipo de cuenta.")
        }

        let balance = parseDecimal(balanceText)
        let investedAmount = parseDecimal(investedAmountText)
        let marketValue = parseDecimal(marketValueText)

        if let account = existingAccount {
            // Editar cuenta existente
            account.name = name.trimmingCharacters(in: .whitespaces)
            account.bank = selectedBank
            account.accountType = accountType
            if accountType == .investment {
                account.investedAmount = investedAmount
                account.marketValue = marketValue
                account.marketValueUpdatedAt = Date()
                account.balance = marketValue
                upsertTodayInvestmentSnapshot(
                    for: account,
                    investedAmount: investedAmount,
                    marketValue: marketValue
                )
            } else {
                account.investedAmount = nil
                account.marketValue = nil
                account.marketValueUpdatedAt = nil
                account.balance = balance
            }
            account.currency = appCurrencyCode
            account.notes = notes.trimmingCharacters(in: .whitespaces)
            account.updatedAt = Date()
        } else {
            // Crear nueva cuenta
            let newAccount = BankAccount(
                name: name.trimmingCharacters(in: .whitespaces),
                bank: selectedBank,
                accountType: accountType,
                balance: accountType == .investment ? marketValue : balance,
                currency: appCurrencyCode,
                notes: notes.trimmingCharacters(in: .whitespaces),
                investedAmount: accountType == .investment ? investedAmount : nil,
                marketValue: accountType == .investment ? marketValue : nil,
                marketValueUpdatedAt: accountType == .investment ? Date() : nil
            )
            modelContext.insert(newAccount)

            if accountType == .investment {
                upsertTodayInvestmentSnapshot(
                    for: newAccount,
                    investedAmount: investedAmount,
                    marketValue: marketValue
                )
            }
        }

        dismiss()
    }

    private func upsertTodayInvestmentSnapshot(
        for account: BankAccount,
        investedAmount: Decimal,
        marketValue: Decimal
    ) {
        let today = Calendar.current.startOfDay(for: Date())

        if let existing = InvestmentSnapshot.latestSnapshot(
            on: today,
            from: account.investmentSnapshots ?? []
        ) {
            existing.investedAmount = investedAmount
            existing.marketValue = marketValue
            existing.updatedAt = Date()
            return
        }

        let snapshot = InvestmentSnapshot(
            snapshotDate: today,
            investedAmount: investedAmount,
            marketValue: marketValue,
            account: account
        )
        modelContext.insert(snapshot)
    }

    private func fail(_ message: String) {
        validationMessage = message
        showingValidationAlert = true
    }

    private func presentPendingSheet() {
        guard let pendingSheet else { return }
        self.pendingSheet = nil
        activeSheet = pendingSheet
    }
}

private enum AccountFormSheet: Identifiable {
    case bankPicker
    case typePicker
    case createBank(name: String)

    var id: String {
        switch self {
        case .bankPicker: "bankPicker"
        case .typePicker: "typePicker"
        case .createBank: "createBank"
        }
    }
}

private struct AccountBankPickerSheet: View {
    @Environment(\.dismiss) private var dismiss

    let banks: [Bank]
    let recentMovements: [Movement]
    @Binding var selection: Bank?
    let onCreateBank: (String) -> Void

    @State private var searchText = ""

    private var trimmedSearch: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canCreateBank: Bool {
        !banks.contains { $0.name.localizedCaseInsensitiveCompare(trimmedSearch) == .orderedSame }
    }

    /// Primero los bancos con más movimientos recientes.
    private var filteredBanks: [Bank] {
        var usage: [UUID: Int] = [:]
        for movement in recentMovements {
            for bank in [movement.account?.bank, movement.destinationAccount?.bank].compactMap({ $0 }) {
                usage[bank.id, default: 0] += 1
            }
        }

        return banks
            .filter { trimmedSearch.isEmpty || $0.name.localizedCaseInsensitiveContains(trimmedSearch) }
            .sorted { lhs, rhs in
                let leftCount = usage[lhs.id, default: 0]
                let rightCount = usage[rhs.id, default: 0]
                if leftCount != rightCount {
                    return leftCount > rightCount
                }
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            }
    }

    var body: some View {
        let filteredBanks = filteredBanks

        NavigationStack {
            Form {
                if !filteredBanks.isEmpty {
                    Section {
                        ForEach(filteredBanks) { bank in
                            Button {
                                selection = bank
                                dismiss()
                            } label: {
                                AccountFormChoiceRow(
                                    title: bank.name,
                                    systemImage: bank.iconName,
                                    tint: bank.color,
                                    isSelected: selection?.id == bank.id
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .financeGlassFormSection()
                }

                if canCreateBank {
                    Section {
                        Button {
                            onCreateBank(trimmedSearch)
                            dismiss()
                        } label: {
                            Label(
                                trimmedSearch.isEmpty ? "Crear un banco" : "Crear «\(trimmedSearch)»",
                                systemImage: "plus"
                            )
                        }
                    }
                    .financeGlassFormSection()
                }
            }
            .financeFormContainer()
            .searchable(text: $searchText, prompt: "Buscar banco")
            .navigationTitle("Banco")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    FinanceCancelButton { dismiss() }
                }
            }
        }
        .presentationDetents([.large])
    }
}

private struct AccountTypePickerSheet: View {
    @Environment(\.dismiss) private var dismiss

    @Binding var selection: AccountType?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(AccountType.allCases) { type in
                        Button {
                            selection = type
                            dismiss()
                        } label: {
                            AccountFormChoiceRow(
                                title: type.displayName,
                                systemImage: type.icon,
                                tint: type.color,
                                isSelected: selection == type
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .financeGlassFormSection()
            }
            .financeFormContainer()
            .navigationTitle("Tipo de cuenta")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    FinanceCancelButton { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

private struct AccountFormChoiceRow: View {
    let title: String
    let systemImage: String
    let tint: Color
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: systemImage)
                .foregroundStyle(tint)
                .frame(width: 28)
                .accessibilityHidden(true)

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
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

// MARK: - Crear un banco

private struct CreateBankSheet: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    let existingBanks: [Bank]
    let onCreated: (Bank) -> Void

    @State private var bankName: String
    @State private var selectedIcon: BankIcon = .buildingColumns
    @State private var selectedColor: BankColor = .blue
    @State private var showingDuplicateAlert = false

    private let columns = [GridItem(.adaptive(minimum: 44), spacing: 8)]

    init(name: String, existingBanks: [Bank], onCreated: @escaping (Bank) -> Void) {
        self.existingBanks = existingBanks
        self.onCreated = onCreated
        _bankName = State(initialValue: name)
    }

    private var trimmedName: String {
        bankName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 12) {
                        Image(systemName: selectedIcon.systemName)
                            .font(.title3)
                            .foregroundStyle(.white)
                            .frame(width: 44, height: 44)
                            .background(selectedColor.color, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .accessibilityHidden(true)
                        TextField("Nombre del banco", text: $bankName)
                            .textInputAutocapitalization(.words)
                            .autocorrectionDisabled()
                    }
                }
                .financeGlassFormSection()

                Section {
                    LazyVGrid(columns: columns, spacing: 8) {
                        ForEach(BankIcon.allCases) { icon in
                            iconButton(icon)
                        }
                    }
                } header: {
                    FinanceGlassSectionHeader(title: "Icono")
                }
                .financeGlassFormSection()

                Section {
                    LazyVGrid(columns: columns, spacing: 8) {
                        ForEach(BankColor.allCases) { color in
                            colorButton(color)
                        }
                    }
                } header: {
                    FinanceGlassSectionHeader(title: "Color")
                }
                .financeGlassFormSection()
            }
            .financeFormContainer()
            .navigationTitle("Nuevo banco")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    FinanceCancelButton { dismiss() }
                }

                ToolbarItem(placement: .confirmationAction) {
                    FinanceConfirmButton("Crear banco") { createBank() }
                        .disabled(trimmedName.isEmpty)
                }
            }
            .alert("Ya tienes un banco con ese nombre", isPresented: $showingDuplicateAlert) {
                Button("Aceptar", role: .cancel) {}
            } message: {
                Text("Escribe otro nombre o elige el que ya existe.")
            }
        }
    }

    private func iconButton(_ icon: BankIcon) -> some View {
        let isSelected = selectedIcon == icon

        return Button {
            selectedIcon = icon
        } label: {
            Image(systemName: icon.systemName)
                .font(.body.weight(.semibold))
                .foregroundStyle(isSelected ? .white : .primary)
                .frame(width: 44, height: 44)
                .background(
                    isSelected ? selectedColor.color : .clear,
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(icon.accessibilityName)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func colorButton(_ color: BankColor) -> some View {
        let isSelected = selectedColor == color

        return Button {
            selectedColor = color
        } label: {
            Circle()
                .fill(color.color)
                .frame(width: 34, height: 34)
                .overlay {
                    if isSelected {
                        Image(systemName: "checkmark")
                            .font(.footnote.weight(.bold))
                            .foregroundStyle(.white)
                    }
                }
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(color.displayName)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func createBank() {
        guard !existingBanks.contains(where: {
            $0.name.localizedCaseInsensitiveCompare(trimmedName) == .orderedSame
        }) else {
            showingDuplicateAlert = true
            return
        }

        let bank = Bank(name: trimmedName, icon: selectedIcon, bankColor: selectedColor)
        modelContext.insert(bank)
        onCreated(bank)
        dismiss()
    }
}

private extension BankIcon {
    var accessibilityName: String {
        switch self {
        case .buildingColumns: "Banco"
        case .building2: "Edificios"
        case .buildingStorefront: "Edificio"
        case .creditcard: "Tarjeta"
        case .banknote: "Billete"
        case .iphone: "Móvil"
        case .chartLine: "Gráfico de líneas"
        case .chartPie: "Gráfico circular"
        case .dollarsign: "Dólar"
        case .euroSign: "Euro"
        case .wallet: "Cartera"
        case .shieldCheck: "Escudo"
        case .globe: "Globo terráqueo"
        case .star: "Estrella"
        case .leaf: "Hoja"
        case .bolt: "Rayo"
        }
    }
}
