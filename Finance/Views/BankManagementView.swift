//
//  BankManagementView.swift
//  Finance
//
//  Created by Ismael Pérez on 11/02/2026.
//

import SwiftUI
import SwiftData

/// Pantalla para gestionar bancos guardados: crear, editar y eliminar.
struct BankManagementView: View {
    @Environment(\.modelContext) private var modelContext

    @Query(sort: [SortDescriptor(\Bank.name)]) private var banks: [Bank]

    @State private var editingBank: Bank?
    @State private var bankPendingDeletion: Bank?
    @State private var showingCreateBank = false

    var body: some View {
        Group {
            if banks.isEmpty {
                FinanceCenteredEmptyState(
                    "Sin bancos",
                    systemImage: "building.columns",
                    description: Text("Pulsa + para crear tu primer banco")
                )
            } else {
                List {
                    Section {
                        ForEach(banks, id: \.id) { bank in
                            bankRow(bank)
                        }
                    }
                    .financeGlassFormSection()
                }
                .financeFormContainer()
            }
        }
        .navigationTitle("Bancos")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Crear banco", systemImage: "plus") {
                    showingCreateBank = true
                }
            }
        }
        .sheet(item: $editingBank) { (bank: Bank) in
            BankEditorSheet(bank: bank)
        }
        .sheet(isPresented: $showingCreateBank) {
            BankEditorSheet()
        }
    }

    private func bankRow(_ bank: Bank) -> some View {
        NavigationLink {
            BankDetailView(bank: bank)
        } label: {
            HStack(spacing: 12) {
                BankIconView(systemName: bank.iconName, color: bank.color)

                VStack(alignment: .leading, spacing: 2) {
                    Text(bank.name)
                    Text(accountCountText(for: bank))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .swipeActions(edge: .leading, allowsFullSwipe: false) {
            editButton(bank)
                .tint(.financeAccent)
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            deleteButton(bank)
        }
        .contextMenu {
            editButton(bank)
            deleteButton(bank)
        }
        .confirmationDialog(
            "¿Eliminar «\(bank.name)»?",
            isPresented: Binding(
                get: { bankPendingDeletion?.id == bank.id },
                set: { if !$0 { bankPendingDeletion = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Eliminar", role: .destructive) {
                deleteBank(bank)
            }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text(deletionMessage(for: bank))
        }
    }

    private func editButton(_ bank: Bank) -> some View {
        Button("Editar", systemImage: "pencil") {
            editingBank = bank
        }
    }

    private func deleteButton(_ bank: Bank) -> some View {
        // Sin rol destructivo: al deslizar, iOS quitaría la fila antes de confirmar.
        Button("Eliminar", systemImage: "trash") {
            bankPendingDeletion = bank
        }
        .tint(.red)
    }

    private func accountCountText(for bank: Bank) -> String {
        let count = (bank.accounts ?? []).count
        return "\(count) \(count == 1 ? "cuenta" : "cuentas")"
    }

    private func deletionMessage(for bank: Bank) -> String {
        let count = (bank.accounts ?? []).count
        guard count > 0 else { return "No tiene cuentas." }
        return count == 1
            ? "Su cuenta se conserva, pero se queda sin banco."
            : "Sus \(count) cuentas se conservan, pero se quedan sin banco."
    }

    private func deleteBank(_ bank: Bank) {
        withAnimation {
            modelContext.delete(bank)
        }
    }
}

private struct BankIconView: View {
    let systemName: String
    let color: Color

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: 17, weight: .medium))
            .foregroundStyle(.white)
            .frame(width: 38, height: 38)
            .background(color, in: RoundedRectangle(cornerRadius: 9))
            .accessibilityHidden(true)
    }
}

private struct BankDetailView: View {
    @AppStorage(HideBalances.storageKey) private var hideBalances = false

    let bank: Bank

    private var accounts: [BankAccount] {
        (bank.accounts ?? []).sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    var body: some View {
        Group {
            if accounts.isEmpty {
                FinanceCenteredEmptyState(
                    "Sin cuentas",
                    systemImage: "creditcard",
                    description: Text("Este banco todavía no tiene cuentas")
                )
            } else {
                List {
                    Section {
                        ForEach(accounts, id: \.id) { account in
                            accountRow(account)
                        }
                    }
                    .financeGlassFormSection()
                }
                .financeFormContainer()
            }
        }
        .navigationTitle(bank.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(
                    hideBalances ? "Mostrar saldos" : "Ocultar saldos",
                    systemImage: hideBalances ? "eye.slash" : "eye"
                ) {
                    hideBalances.toggle()
                }
            }
        }
    }

    private func accountRow(_ account: BankAccount) -> some View {
        NavigationLink {
            AccountDetailView(account: account)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: account.accountType.icon)
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .frame(width: 28)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text(account.name)
                    Text(account.isArchived
                        ? "\(account.accountType.displayName) · Archivada"
                        : account.accountType.displayName)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 8)

                Text(account.balance.masked(hideBalances, code: account.currency))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .layoutPriority(1)
            }
        }
    }
}

/// Formulario para crear o editar un banco.
struct BankEditorSheet: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    @Query(sort: [SortDescriptor(\Bank.name)]) private var banks: [Bank]

    var bank: Bank?

    init(bank: Bank? = nil) {
        self.bank = bank
    }

    @State private var bankName: String = ""
    @State private var selectedIcon: BankIcon = .buildingColumns
    @State private var selectedColor: BankColor = .blue
    @State private var showingValidationAlert = false
    @State private var validationMessage = ""

    private var isEditing: Bool { bank != nil }
    private let columns = [GridItem(.adaptive(minimum: 46, maximum: 56), spacing: 8)]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 12) {
                        BankIconView(systemName: selectedIcon.systemName, color: selectedColor.color)

                        TextField("Nombre del banco", text: $bankName)
                            .textInputAutocapitalization(.words)
                            .autocorrectionDisabled()
                    }
                }
                .financeGlassFormSection()

                Section {
                    LazyVGrid(columns: columns, spacing: 8) {
                        ForEach(BankIcon.allCases) { icon in
                            SettingsIconOption(
                                systemName: icon.systemName,
                                label: icon.accessibilityName,
                                tint: selectedColor.color,
                                isSelected: selectedIcon == icon
                            ) {
                                selectedIcon = icon
                            }
                        }
                    }
                } header: {
                    FinanceGlassSectionHeader(title: "Icono")
                }
                .financeGlassFormSection()

                Section {
                    LazyVGrid(columns: columns, spacing: 8) {
                        ForEach(BankColor.allCases) { color in
                            SettingsColorOption(
                                color: color.color,
                                label: color.displayName.lowercased(),
                                isSelected: selectedColor == color
                            ) {
                                selectedColor = color
                            }
                        }
                    }
                } header: {
                    FinanceGlassSectionHeader(title: "Color")
                }
                .financeGlassFormSection()
            }
            .scrollDismissesKeyboard(.interactively)
            .financeFormContainer()
            .navigationTitle(isEditing ? "Editar banco" : "Nuevo banco")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    FinanceCancelButton { dismiss() }
                }

                ToolbarItem(placement: .confirmationAction) {
                    FinanceConfirmButton(isEditing ? "Guardar banco" : "Crear banco") { saveBank() }
                }
            }
            .onAppear(perform: loadData)
            .alert("Revisa los datos", isPresented: $showingValidationAlert) {
                Button("Aceptar", role: .cancel) {}
            } message: {
                Text(validationMessage)
            }
        }
    }

    private func loadData() {
        guard let bank else { return }
        bankName = bank.name
        selectedIcon = bank.icon
        selectedColor = bank.bankColor
    }

    private func saveBank() {
        let trimmedName = bankName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            validationMessage = "El nombre del banco es obligatorio."
            showingValidationAlert = true
            return
        }

        let duplicateExists = banks.contains { existing in
            guard let current = bank else {
                return existing.name.localizedCaseInsensitiveCompare(trimmedName) == .orderedSame
            }

            return existing.id != current.id && existing.name.localizedCaseInsensitiveCompare(trimmedName) == .orderedSame
        }

        guard !duplicateExists else {
            validationMessage = "Ya existe un banco con ese nombre."
            showingValidationAlert = true
            return
        }

        if let bank {
            bank.name = trimmedName
            bank.icon = selectedIcon
            bank.bankColor = selectedColor
        } else {
            let newBank = Bank(name: trimmedName, icon: selectedIcon, bankColor: selectedColor)
            modelContext.insert(newBank)
        }

        dismiss()
    }
}

private extension BankIcon {
    var accessibilityName: String {
        switch self {
        case .buildingColumns: return "banco"
        case .building2: return "edificios"
        case .buildingStorefront: return "edificio"
        case .creditcard: return "tarjeta"
        case .banknote: return "billetes"
        case .iphone: return "teléfono"
        case .chartLine: return "gráfico de líneas"
        case .chartPie: return "gráfico circular"
        case .dollarsign: return "dólar"
        case .euroSign: return "euro"
        case .wallet: return "cartera"
        case .shieldCheck: return "escudo"
        case .globe: return "mundo"
        case .star: return "estrella"
        case .leaf: return "hoja"
        case .bolt: return "rayo"
        }
    }
}
