//
//  AddBudgetView.swift
//  Finance
//
//  Created by OpenCode on 04/03/2026.
//

import SwiftUI
import SwiftData

// MARK: - Draft item (in-memory while editing)

private struct DraftItem: Identifiable {
    let id = UUID()
    var category: MovementCategory
    var amountText: String

    var parsedAmount: Decimal? {
        guard let value = EditableAmount.parse(amountText), value > 0 else { return nil }
        return value
    }
}

// MARK: - AddBudgetView

/// Formulario para crear o editar el presupuesto mensual único.
struct AddBudgetView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @AppStorage(AppCurrency.storageKey) private var appCurrencyCode = AppCurrency.fallbackCode

    @Query(sort: [SortDescriptor(\MovementCategory.name)]) private var allCategories: [MovementCategory]
    @Query(sort: \Movement.occurredAt, order: .reverse) private var movements: [Movement]

    private let budgetToEdit: Budget?

    // MARK: State

    @State private var totalText: String = ""
    @State private var notifyAt80: Bool = true
    @State private var notifyAt100: Bool = true
    @State private var isActive: Bool = true

    /// Líneas de distribución por categoría.
    @State private var draftItems: [DraftItem] = []

    @State private var hasLoaded = false
    @State private var showingAddItemPicker = false

    @State private var showingValidationAlert = false
    @State private var validationMessage = ""

    init(budgetToEdit: Budget? = nil) {
        self.budgetToEdit = budgetToEdit
    }

    // MARK: - Derived values

    private var parsedTotal: Decimal? {
        guard let value = EditableAmount.parse(totalText), value > 0 else { return nil }
        return value
    }

    private var allocatedSum: Decimal {
        draftItems.compactMap(\.parsedAmount).reduce(0, +)
    }

    private var remaining: Decimal {
        (parsedTotal ?? 0) - allocatedSum
    }

    /// Categorías que todavía no están en la lista de ítems.
    private var availableCategories: [MovementCategory] {
        let usedIDs = Set(draftItems.map { $0.category.id })
        return allCategories.filter { !usedIDs.contains($0.id) }
    }

    // MARK: - Body

    var body: some View {
        NavigationStack {
            Form {
                totalSection
                categoriesSection
                alertsSection
            }
            .financeFormContainer()
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Presupuesto")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    FinanceCancelButton { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    FinanceConfirmButton("Guardar presupuesto") { save() }
                }
            }
            .onAppear { loadExistingData() }
            .sheet(isPresented: $showingAddItemPicker) {
                categoryPickerSheet
            }
            .alert("Revisa los datos", isPresented: $showingValidationAlert) {
                Button("Aceptar", role: .cancel) {}
            } message: {
                Text(validationMessage)
            }
        }
    }

    // MARK: - Sections

    private var totalSection: some View {
        Section {
            LabeledContent("Total al mes") {
                amountField("Total al mes", text: $totalText, font: .title3.weight(.semibold))
            }
        } footer: {
            if parsedTotal != nil {
                Text(allocationText)
                    .foregroundStyle(remaining < 0 ? .red : .secondary)
            }
        }
        .financeGlassFormSection()
    }

    private var allocationText: String {
        if remaining > 0 { return "Te quedan \(remaining.asCurrency(code: appCurrencyCode)) por repartir" }
        if remaining < 0 { return "Te has pasado \((-remaining).asCurrency(code: appCurrencyCode))" }
        return "Repartido entero"
    }

    private var categoriesSection: some View {
        Section {
            ForEach($draftItems) { $item in
                HStack(spacing: 12) {
                    CategoryIconView(iconRaw: item.category.iconRaw, color: item.category.color, size: 28)

                    Text(item.category.name)
                        .lineLimit(1)
                        .accessibilityHidden(true)

                    Spacer(minLength: 8)

                    amountField("Importe de \(item.category.name)", text: $item.amountText)
                        .frame(width: 130)
                }
                .swipeActions(edge: .trailing) {
                    Button(role: .destructive) {
                        draftItems.removeAll { $0.id == item.id }
                    } label: {
                        Label("Quitar", systemImage: "trash")
                    }
                    .tint(.red)
                }
            }

            if !availableCategories.isEmpty {
                Button("Añadir categoría", systemImage: "plus") {
                    showingAddItemPicker = true
                }
            }
        } header: {
            FinanceGlassSectionHeader(title: "Categorías")
        }
        .financeGlassFormSection()
    }

    private func amountField(_ label: String, text: Binding<String>, font: Font = .body) -> some View {
        HStack(spacing: 4) {
            TextField("0,00", text: text)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .font(font)
                .accessibilityLabel(label)
            Text(AppCurrency.symbol(for: appCurrencyCode))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
    }

    private var alertsSection: some View {
        Section {
            Toggle("Avisar al llegar al 80 %", isOn: $notifyAt80)
            Toggle("Avisar al llegar al 100 %", isOn: $notifyAt100)
            Toggle("Presupuesto activo", isOn: $isActive)
        } header: {
            FinanceGlassSectionHeader(title: "Avisos")
        } footer: {
            Text("Cada categoría avisa por separado. Con el presupuesto inactivo no llega ninguno.")
        }
        .financeGlassFormSection()
    }

    // MARK: - Category picker sheet

    private var categoryPickerSheet: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(availableCategories) { category in
                        Button {
                            draftItems.append(DraftItem(category: category, amountText: ""))
                            showingAddItemPicker = false
                        } label: {
                            HStack(spacing: 12) {
                                CategoryIconView(iconRaw: category.iconRaw, color: category.color, size: 28)
                                Text(category.name)
                                    .foregroundStyle(.primary)
                                Spacer(minLength: 0)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .financeGlassFormSection()
            }
            .financeFormContainer()
            .navigationTitle("Categoría")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    FinanceCancelButton { showingAddItemPicker = false }
                }
            }
        }
    }

    // MARK: - Data loading

    /// El orden se fija al abrir para que las filas no se muevan mientras se escribe.
    private func loadExistingData() {
        guard !hasLoaded else { return }
        hasLoaded = true
        guard let b = budgetToEdit else { return }
        totalText   = b.totalAmount.asEditableAmount()
        notifyAt80  = b.notifyAt80Percent
        notifyAt100 = b.notifyAt100Percent
        isActive    = b.isActive
        let sortedItems = b.items.sorted { lhs, rhs in
            guard lhs.allocatedAmount == rhs.allocatedAmount else {
                return lhs.allocatedAmount > rhs.allocatedAmount
            }
            let lhsName = lhs.category?.name ?? ""
            return lhsName.localizedStandardCompare(rhs.category?.name ?? "") == .orderedAscending
        }
        draftItems = sortedItems.compactMap { item in
            guard let category = item.category else { return nil }
            return DraftItem(category: category, amountText: item.allocatedAmount.asEditableAmount())
        }
    }

    // MARK: - Save

    private func save() {
        guard let total = parsedTotal else {
            validationMessage = "Introduce un importe total mayor que 0."
            showingValidationAlert = true
            return
        }

        guard !draftItems.isEmpty else {
            validationMessage = "Añade al menos una categoría al presupuesto."
            showingValidationAlert = true
            return
        }

        // Validate all items have a valid amount
        for item in draftItems {
            guard item.parsedAmount != nil else {
                validationMessage = "El importe de «\(item.category.name)» debe ser mayor que 0."
                showingValidationAlert = true
                return
            }
        }

        // Validate sum == total
        let sum = draftItems.compactMap(\.parsedAmount).reduce(Decimal(0), +)
        guard sum == total else {
            let diff = total - sum
            if diff > 0 {
                validationMessage = "La suma de categorías (\(sum.asCurrency(code: appCurrencyCode))) es menor que el total (\(total.asCurrency(code: appCurrencyCode))). Faltan \(diff.asCurrency(code: appCurrencyCode)) por asignar."
            } else {
                validationMessage = "La suma de categorías (\(sum.asCurrency(code: appCurrencyCode))) supera el total (\(total.asCurrency(code: appCurrencyCode))). Reduce alguna categoría en \((-diff).asCurrency(code: appCurrencyCode))."
            }
            showingValidationAlert = true
            return
        }

        let savedBudget: Budget

        if let b = budgetToEdit {
            // Cancel existing item notifications before replacing items
            BudgetService.cancelAllNotifications(for: b)

            b.totalAmount       = total
            b.notifyAt80Percent = notifyAt80
            b.notifyAt100Percent = notifyAt100
            b.isActive          = isActive
            b.updatedAt         = Date()

            // Remove old items and replace with new ones
            for old in b.items { modelContext.delete(old) }
            b.items = buildBudgetItems(for: b)
            savedBudget = b
        } else {
            let budget = Budget(
                totalAmount: total,
                isActive: isActive,
                notifyAt80Percent: notifyAt80,
                notifyAt100Percent: notifyAt100
            )
            modelContext.insert(budget)
            budget.items = buildBudgetItems(for: budget)
            savedBudget = budget
        }

        if savedBudget.isActive && (savedBudget.notifyAt80Percent || savedBudget.notifyAt100Percent) {
            BudgetService.evaluateAndNotify(budget: savedBudget, movements: movements)
        }

        dismiss()
    }

    private func buildBudgetItems(for budget: Budget) -> [BudgetItem] {
        draftItems.compactMap { draft in
            guard let amount = draft.parsedAmount else { return nil }
            let item = BudgetItem(allocatedAmount: amount, category: draft.category)
            item.budget = budget
            modelContext.insert(item)
            return item
        }
    }
}
