//
//  DebtsSection.swift
//  Finance
//

import SwiftUI
import SwiftData

/// Sección de deudas de la pantalla de inicio.
struct DebtsSection: View {
    @Environment(\.modelContext) private var modelContext
    @AppStorage(HideBalances.storageKey) private var hideBalances = false

    let debts: [Debt]
    let rules: [RecurringMovement]
    let movements: [Movement]
    let currencyCode: String

    @State private var showingAddDebt = false
    @State private var selectedDebt: Debt?
    @State private var debtPendingDeletion: Debt?
    @State private var deleteErrorMessage: String?

    var body: some View {
        FinanceBlock("Deudas") {
            if debts.isEmpty {
                FinanceNoticeRow(
                    text: "Añade un préstamo",
                    detail: "Verás cuánto te queda, los intereses y cuándo terminas.",
                    systemImage: "plus.circle"
                ) {
                    showingAddDebt = true
                }
            } else {
                ForEach(debts) { debt in
                    if debt.id != debts.first?.id {
                        Divider()
                    }
                    Button {
                        selectedDebt = debt
                    } label: {
                        DebtRow(
                            name: debt.name,
                            summary: DebtService.summary(of: debt, rules: rules, movements: movements),
                            currencyCode: currencyCode,
                            hideBalances: hideBalances
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Abre el detalle de la deuda")
                }
            }
        } accessory: {
            Button("Añadir deuda", systemImage: "plus") {
                showingAddDebt = true
            }
            .labelStyle(.iconOnly)
            .font(.body.weight(.semibold))
            .frame(width: 44, height: 28)
            .contentShape(Rectangle())
        }
        .sheet(isPresented: $showingAddDebt) {
            DebtFormView()
        }
        // Se elimina al cerrar la hoja para que el detalle no lea un modelo borrado.
        .sheet(item: $selectedDebt, onDismiss: deletePendingDebt) { debt in
            DebtDetailView(debt: debt, currencyCode: currencyCode) {
                debtPendingDeletion = debt
                selectedDebt = nil
            }
        }
        .alert(
            "No se pudo eliminar la deuda",
            isPresented: Binding(
                get: { deleteErrorMessage != nil },
                set: { if !$0 { deleteErrorMessage = nil } }
            )
        ) {
            Button("Aceptar", role: .cancel) {}
        } message: {
            Text(deleteErrorMessage ?? "")
        }
    }

    private func deletePendingDebt() {
        guard let debt = debtPendingDeletion else { return }
        debtPendingDeletion = nil
        do {
            try DebtService.delete(debt, in: modelContext)
        } catch {
            deleteErrorMessage = error.localizedDescription
        }
    }
}

private struct DebtRow: View {
    let name: String
    let summary: DebtCalculator.Summary
    let currencyCode: String
    let hideBalances: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(name)
                    .fontWeight(.medium)
                    .lineLimit(1)
                Spacer(minLength: 8)
                if summary.isPaidOff {
                    Label("Pagada", systemImage: "checkmark.circle.fill")
                        .font(.subheadline)
                        .foregroundStyle(.green)
                } else {
                    Text(summary.remainingPrincipal.masked(hideBalances, code: currencyCode))
                        .font(.title3.weight(.semibold))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }

            if !summary.isPaidOff {
                DebtProgressBar(progress: summary.progress)

                HStack(alignment: .firstTextBaseline) {
                    Text("\(summary.progress.debtPercentText) pagado")
                    Spacer(minLength: 8)
                    if let next = summary.nextInstallment {
                        Text("Próxima: \(next.amount.masked(hideBalances, code: currencyCode)) el \(next.date.asSpanishShortDate())")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)

                if summary.overdueCount > 0 {
                    DebtOverdueLabel(count: summary.overdueCount)
                }
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

struct DebtProgressBar: View {
    let progress: Double

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.10))
                Capsule()
                    .fill(Color.financeAccent)
                    .frame(width: proxy.size.width * min(max(progress, 0), 1))
            }
        }
        .frame(height: 6)
        .accessibilityHidden(true)
    }
}

struct DebtOverdueLabel: View {
    let count: Int

    var body: some View {
        Label(
            count == 1
                ? "1 cuota vencida sin confirmar"
                : "\(count) cuotas vencidas sin confirmar",
            systemImage: "exclamationmark.triangle.fill"
        )
        .font(.caption.weight(.medium))
        .foregroundStyle(.orange)
    }
}

extension Double {
    var debtPercentText: String { "\(Int((self * 100).rounded(.down))) %" }
}

/// Porcentajes con hasta cuatro decimales, como los muestran los bancos.
enum DebtRateText {
    static func format(_ rate: Decimal) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.locale = Locale(identifier: "es_ES")
        formatter.usesGroupingSeparator = false
        formatter.maximumFractionDigits = 4
        return formatter.string(from: rate as NSDecimalNumber) ?? ""
    }

    /// En un porcentaje el punto siempre es decimal, nunca separador de miles.
    static func parse(_ text: String) -> Decimal? {
        let normalized = text
            .replacingOccurrences(of: "%", with: "")
            .trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: ",", with: ".")
        guard normalized.range(of: #"^\d{1,3}(\.\d{1,6})?$"#, options: .regularExpression) != nil,
              let value = Decimal(string: normalized, locale: Locale(identifier: "en_US_POSIX")),
              value <= 100 else { return nil }
        return value
    }
}
