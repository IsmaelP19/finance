import SwiftUI

private struct PendingReimbursementSelection: Identifiable {
    let id: UUID
    let movement: Movement
}

private struct PendingReimbursementRow: View {
    @AppStorage(HideBalances.storageKey) private var hideBalances = false

    let movement: Movement
    let pendingAmount: Decimal
    let currencyCode: String

    var body: some View {
        HStack(spacing: 12) {
            if let category = movement.category {
                CategoryIconView(iconRaw: category.iconRaw, color: category.color, size: 32)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(movement.concept)
                    .lineLimit(2)
                Text([movement.occurredAt.asSpanishShortDate(), movement.account?.name].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Text(pendingAmount.masked(hideBalances, code: currencyCode))
                .fontWeight(.medium)
                .monospacedDigit()
                .lineLimit(1)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

struct PendingReimbursementsListView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage(HideBalances.storageKey) private var hideBalances = false

    let movements: [Movement]
    let recoveredReimbursementAmountsByExpenseID: [UUID: Decimal]
    let currencyCode: String

    @State private var selectedMovement: PendingReimbursementSelection?

    private func makeEntries() -> [(movement: Movement, pendingAmount: Decimal)] {
        movements
            .map { movement in
                (
                    movement: movement,
                    pendingAmount: movement.pendingReimbursementAmount(
                        recoveredAmount: recoveredReimbursementAmountsByExpenseID[movement.id] ?? 0
                    )
                )
            }
            .filter { $0.pendingAmount > 0 }
            .sorted { lhs, rhs in
                if lhs.pendingAmount == rhs.pendingAmount {
                    return lhs.movement.occurredAt > rhs.movement.occurredAt
                }

                return lhs.pendingAmount > rhs.pendingAmount
            }
    }

    var body: some View {
        let entries = makeEntries()
        let totalPendingAmount = entries.reduce(Decimal(0)) { $0 + $1.pendingAmount }

        NavigationStack {
            Form {
                if entries.isEmpty {
                    FinanceEmptyStateContent(
                        "Nadie te debe nada",
                        systemImage: "checkmark.circle",
                        description: Text("Aquí verás lo que falta por devolverte de tus gastos compartidos.")
                    )
                    .financeGlassFormSection()
                } else {
                    Section {
                        FinanceValueRow("En total", value: totalPendingAmount.masked(hideBalances, code: currencyCode))
                    }
                    .financeGlassFormSection()

                    Section {
                        ForEach(entries, id: \.movement.id) { entry in
                            Button {
                                selectedMovement = PendingReimbursementSelection(id: entry.movement.id, movement: entry.movement)
                            } label: {
                                PendingReimbursementRow(
                                    movement: entry.movement,
                                    pendingAmount: entry.pendingAmount,
                                    currencyCode: currencyCode
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    } footer: {
                        Text("Toca un gasto para anotar que te lo han devuelto.")
                    }
                    .financeGlassFormSection()
                }
            }
            .financeFormContainer()
            .navigationTitle("Te deben")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    FinanceCloseButton { dismiss() }
                }
            }
        }
        .sheet(item: $selectedMovement) { selection in
            MovementDetailView(
                movement: selection.movement,
                currencyCode: currencyCode
            )
        }
    }
}
