//
//  UncategorizedExpensesAttention.swift
//  Finance
//

import SwiftData
import SwiftUI

enum UncategorizedExpenseAttention {
    static var predicate: Predicate<Movement> {
        #Predicate<Movement> { movement in
            movement.typeRaw == "expense" && movement.category == nil
        }
    }

    static func title(_ count: Int) -> String {
        count == 1 ? "1 gasto sin categoría" : "\(count) gastos sin categoría"
    }
}

struct UncategorizedExpensesAttentionBanner: View {
    let count: Int
    var onDismissList: (() -> Void)?

    @State private var showingList = false

    var body: some View {
        FinanceNoticeRow(
            text: UncategorizedExpenseAttention.title(count),
            systemImage: "tag.slash.fill",
            tint: .orange
        ) {
            showingList = true
        }
        .sheet(isPresented: $showingList, onDismiss: {
            onDismissList?()
        }) {
            UncategorizedExpensesListView()
        }
    }
}

private struct UncategorizedExpensesListView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @AppStorage(AppCurrency.storageKey) private var appCurrencyCode = AppCurrency.fallbackCode

    @Query(filter: UncategorizedExpenseAttention.predicate, sort: \Movement.occurredAt, order: .reverse)
    private var expenses: [Movement]

    @State private var expenseToCategorize: ExpenseCategoryRequest?
    @State private var selectedCategory: MovementCategory?
    @State private var showingCreateCategory = false

    var body: some View {
        NavigationStack {
            Form {
                if expenses.isEmpty {
                    FinanceEmptyStateContent(
                        "Todo categorizado",
                        systemImage: "checkmark.circle",
                        description: Text("No quedan gastos pendientes de categoría.")
                    )
                    .frame(maxWidth: .infinity)
                    .financeGlassFormSection()
                } else {
                    Section {
                        ForEach(expenses, id: \.id) { expense in
                            Button {
                                selectedCategory = nil
                                expenseToCategorize = ExpenseCategoryRequest(movement: expense)
                            } label: {
                                UncategorizedExpenseRow(movement: expense, currencyCode: appCurrencyCode)
                            }
                            .buttonStyle(.plain)
                        }
                    } footer: {
                        Text("Toca uno para ponerle categoría.")
                    }
                    .financeGlassFormSection()
                }
            }
            .financeFormContainer()
            .navigationTitle("Sin categoría")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    FinanceCloseButton { dismiss() }
                }
            }
            .sheet(item: $expenseToCategorize, onDismiss: {
                selectedCategory = nil
            }) { request in
                MovementCategoryPickerSheet(
                    selection: Binding(
                        get: { selectedCategory },
                        set: { category in
                            selectedCategory = category
                            if let category {
                                assign(category, to: request.movement)
                            }
                        }
                    )
                ) {
                    expenseToCategorize = nil
                    showingCreateCategory = true
                }
            }
            .sheet(isPresented: $showingCreateCategory) {
                CategoryEditorSheet()
            }
        }
    }

    private func assign(_ category: MovementCategory, to movement: Movement) {
        movement.category = category
        movement.updatedAt = Date()
        do {
            try modelContext.save()
        } catch {
            modelContext.rollback()
        }
    }
}

private struct ExpenseCategoryRequest: Identifiable {
    let id: UUID
    let movement: Movement

    init(movement: Movement) {
        id = movement.id
        self.movement = movement
    }
}

private struct UncategorizedExpenseRow: View {
    @AppStorage(HideBalances.storageKey) private var hideBalances = false

    let movement: Movement
    let currencyCode: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(movement.concept)
                    .lineLimit(2)
                Text([movement.occurredAt.asSpanishShortDate(), movement.account?.name].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Text(movement.amount.masked(hideBalances, code: currencyCode))
                .fontWeight(.medium)
                .monospacedDigit()
                .lineLimit(1)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
