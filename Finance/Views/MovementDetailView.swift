//
//  MovementDetailView.swift
//  Finance
//
//  Created by OpenCode on 06/03/2026.
//

import SwiftUI
import SwiftData

private struct RelatedMovementSelection: Identifiable {
    let id: UUID
    let movement: Movement
}

struct MovementDetailView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @AppStorage(HideBalances.storageKey) private var hideBalances = false

    @Query private var linkedReimbursementsQuery: [Movement]
    @Query(sort: [SortDescriptor(\BankAccount.name)]) private var accounts: [BankAccount]

    let movement: Movement
    let currencyCode: String
    /// Se llama justo antes de cerrar: quien presenta la hoja borra cuando ya no se ve el movimiento.
    let onDelete: (() -> Void)?

    init(movement: Movement, currencyCode: String, onDelete: (() -> Void)? = nil) {
        self.movement = movement
        self.currencyCode = currencyCode
        self.onDelete = onDelete

        let movementID = movement.id
        _linkedReimbursementsQuery = Query(
            filter: #Predicate<Movement> { reimbursement in
                reimbursement.typeRaw == "income"
                    && reimbursement.reimbursementForId == movementID
            },
            sort: [SortDescriptor(\Movement.occurredAt, order: .reverse)]
        )
    }

    @State private var showingQuickReimbursementSheet = false
    @State private var showingEditSheet = false
    @State private var showingDuplicateSheet = false
    @State private var relatedMovementToView: RelatedMovementSelection?
    @State private var showingArchivedAccountAlert = false
    @State private var showingCategoryPicker = false
    @State private var showingNewCategory = false
    @State private var showingDeleteConfirmation = false

    private var linkedReimbursements: [Movement] {
        guard movement.type == .expense else { return [] }
        return linkedReimbursementsQuery
    }

    private var reimbursementSourceExpense: Movement? {
        guard movement.isReimbursementIncome, let reimbursementForId = movement.reimbursementForId else { return nil }
        do {
            let source = try fetchMovement(id: reimbursementForId)
            return source?.type == .expense ? source : nil
        } catch {
            return nil
        }
    }

    private var amountText: String {
        let amount = movement.type == .transfer ? movement.amount : movement.signedAmount
        let text = money(amount)
        return movement.type == .income && !hideBalances ? "+\(text)" : text
    }

    private var notes: String {
        movement.notes.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var expectedReimbursement: Decimal {
        movement.expectedReimbursementAmount
    }

    private var recoveredReimbursement: Decimal {
        linkedReimbursements.reduce(Decimal(0)) { $0 + $1.amount }
    }

    private var pendingReimbursement: Decimal {
        movement.pendingReimbursementAmount(recoveredAmount: recoveredReimbursement)
    }

    private var reimbursementOverage: Decimal {
        movement.reimbursementOverageAmount(recoveredAmount: recoveredReimbursement)
    }

    private var shouldShowReimbursementTracking: Bool {
        guard expectedReimbursement > 0 else { return false }
        return movement.personalAmount != 0 || !linkedReimbursements.isEmpty
    }

    private var activeAccounts: [BankAccount] {
        accounts.filter(\.isActive)
    }

    private var touchesArchivedAccount: Bool {
        if movement.account?.isArchived == true || movement.destinationAccount?.isArchived == true {
            return true
        }

        guard movement.type == .income, let reimbursementForId = movement.reimbursementForId else { return false }
        do {
            return try fetchMovement(id: reimbursementForId)?.account?.isArchived == true
        } catch {
            // If the directed lookup fails, keep the historical movement locked.
            return true
        }
    }

    private var quickReimbursementAccount: BankAccount? {
        activeAccounts.first { account in
            guard movement.account?.isArchived == true else { return true }
            guard let expenseAccountID = movement.account?.id else { return true }
            return account.id != expenseAccountID
        }
    }

    private var isExcludedFromMyExpenses: Binding<Bool> {
        Binding(
            get: { movement.type == .expense && movement.personalAmount == 0 },
            set: { enabled in
                guard movement.type == .expense else { return }
                movement.personalAmount = enabled ? 0 : nil
                movement.updatedAt = Date()
            }
        )
    }

    private var selectedCategory: Binding<MovementCategory?> {
        Binding(
            get: { movement.category },
            set: { newCategory in
                movement.category = newCategory
                movement.updatedAt = Date()
            }
        )
    }

    var body: some View {
        NavigationStack {
            Form {
                headerSection
                detailsSection

                if shouldShowReimbursementTracking || !linkedReimbursements.isEmpty {
                    reimbursementsSection
                }

                if movement.isReimbursementIncome {
                    reimbursementSourceSection
                }

                Section {
                    Button("Duplicar movimiento", systemImage: "doc.on.doc") {
                        showingDuplicateSheet = true
                    }
                }
                .financeGlassFormSection()

                if onDelete != nil, !touchesArchivedAccount {
                    Section {
                        Button("Eliminar movimiento", role: .destructive) {
                            showingDeleteConfirmation = true
                        }
                        .foregroundStyle(.red)
                        .confirmationDialog(
                            "¿Eliminar este movimiento?",
                            isPresented: $showingDeleteConfirmation,
                            titleVisibility: .visible
                        ) {
                            Button("Eliminar", role: .destructive) {
                                onDelete?()
                                dismiss()
                            }
                            Button("Cancelar", role: .cancel) {}
                        } message: {
                            Text("Se ajustará el saldo de la cuenta. No se puede deshacer.")
                        }
                    }
                    .financeGlassFormSection()
                }
            }
            .financeFormContainer()
            .navigationTitle(movement.type.displayName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    FinanceCloseButton { dismiss() }
                }

                if !touchesArchivedAccount {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Editar") {
                            showingEditSheet = true
                        }
                    }
                }
            }
            .sheet(isPresented: $showingQuickReimbursementSheet) {
                AddMovementView(
                    preselectedType: .income,
                    preselectedAccountID: quickReimbursementAccount?.id,
                    prefilledConcept: "Reembolso: \(movement.concept)",
                    linkedReimbursementExpenseID: movement.id
                )
            }
            .sheet(isPresented: $showingEditSheet) {
                AddMovementView(movementToEdit: movement)
            }
            .sheet(isPresented: $showingDuplicateSheet) {
                AddMovementView(movementToDuplicate: movement)
            }
            .sheet(isPresented: $showingCategoryPicker) {
                MovementCategoryPickerSheet(selection: selectedCategory) {
                    showingNewCategory = true
                }
            }
            .sheet(isPresented: $showingNewCategory) {
                CategoryEditorSheet(onSaved: { selectedCategory.wrappedValue = $0 })
            }
            .sheet(item: $relatedMovementToView) { selection in
                MovementDetailView(
                    movement: selection.movement,
                    currencyCode: currencyCode
                )
            }
            .alert("No se puede registrar el reembolso", isPresented: $showingArchivedAccountAlert) {
                Button("Aceptar", role: .cancel) {}
            } message: {
                Text("Necesitas otra cuenta activa distinta para registrar el ingreso del reembolso.")
            }
        }
    }

    private var headerSection: some View {
        Section {
            VStack(spacing: 4) {
                Text(amountText)
                    .font(.system(size: 44, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(movement.type == .income ? Color.green : Color.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)

                Text(movement.concept)
                    .font(.title3)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .combine)
            .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
            .listRowBackground(Color.clear)
        }
    }

    private var detailsSection: some View {
        Section {
            FinanceValueRow("Fecha", value: movement.occurredAt.asSpanishDateTime())

            if movement.type == .transfer {
                accountRow("Desde", account: movement.account)
                accountRow("Hacia", account: movement.destinationAccount)
            } else {
                accountRow("Cuenta", account: movement.account)

                FinanceSelectionRow("Categoría", value: movement.category?.name) {
                    showingCategoryPicker = true
                } icon: {
                    if let category = movement.category {
                        CategoryIconView(iconRaw: category.iconRaw, color: category.color, size: 24)
                    }
                }
                .font(.subheadline)
            }

            if let resultingBalance = movement.resultingBalance {
                FinanceValueRow(
                    movement.type == .transfer ? "Saldo de origen después" : "Saldo después",
                    value: money(resultingBalance)
                )
            }

            if !notes.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Nota")
                        .foregroundStyle(.secondary)
                    Text(notes)
                        .textSelection(.enabled)
                }
                .font(.subheadline)
            }

            if movement.type == .expense {
                Toggle(isOn: isExcludedFromMyExpenses) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Quitar de mis gastos")
                            .font(.subheadline)
                        Text("No contará en estadísticas ni presupuestos")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .financeGlassFormSection()
    }

    private func accountRow(_ title: String, account: BankAccount?) -> some View {
        FinanceValueRow(title, value: account?.name ?? "Cuenta eliminada", detail: account?.bank?.name)
    }

    private var reimbursementsSection: some View {
        Section {
            if shouldShowReimbursementTracking {
                if let ownPart = movement.normalizedPersonalAmount, ownPart > 0 {
                    FinanceValueRow("Tu parte", value: money(ownPart))
                }
                FinanceValueRow("Te tienen que devolver", value: money(expectedReimbursement))
                if recoveredReimbursement > 0 {
                    FinanceValueRow("Te han devuelto", value: money(recoveredReimbursement), valueColor: .green)
                }
                if pendingReimbursement > 0, recoveredReimbursement > 0 {
                    FinanceValueRow("Falta", value: money(pendingReimbursement), valueColor: .orange)
                }
                if reimbursementOverage > 0 {
                    FinanceValueRow("De más", value: money(reimbursementOverage))
                }
            }

            ForEach(linkedReimbursements) { reimbursement in
                relatedMovementRow(reimbursement)
            }

            if shouldShowReimbursementTracking {
                Button("Registrar reembolso", systemImage: "plus") {
                    if quickReimbursementAccount == nil {
                        showingArchivedAccountAlert = true
                    } else {
                        showingQuickReimbursementSheet = true
                    }
                }
            }
        } header: {
            FinanceGlassSectionHeader(title: "Reembolsos")
        }
        .financeGlassFormSection()
    }

    private var reimbursementSourceSection: some View {
        Section {
            if let reimbursementSourceExpense {
                relatedMovementRow(reimbursementSourceExpense)
            } else {
                Text("El gasto de este reembolso ya no existe.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        } header: {
            FinanceGlassSectionHeader(title: "Reembolso de")
        }
        .financeGlassFormSection()
    }

    private func relatedMovementRow(_ related: Movement) -> some View {
        Button {
            relatedMovementToView = RelatedMovementSelection(id: related.id, movement: related)
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(related.concept)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Text(related.occurredAt.asSpanishShortDate())
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 8)

                Text(money(related.amount))
                    .fontWeight(.medium)
                    .monospacedDigit()
                    .lineLimit(1)

                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .font(.subheadline)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    private func money(_ amount: Decimal) -> String {
        amount.masked(hideBalances, code: currencyCode)
    }

    private func fetchMovement(id: UUID) throws -> Movement? {
        var descriptor = FetchDescriptor<Movement>(predicate: #Predicate { movement in
            movement.id == id
        })
        descriptor.fetchLimit = 1
        return try modelContext.fetch(descriptor).first
    }
}
