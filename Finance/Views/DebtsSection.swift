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
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Label("Deudas", systemImage: "chart.line.downtrend.xyaxis")
                        .font(.caption.weight(.bold))
                        .textCase(.uppercase)
                        .tracking(0.7)
                        .foregroundStyle(.primary.opacity(0.78))

                    Text("Lo que te queda por pagar de tus préstamos")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Button {
                    showingAddDebt = true
                } label: {
                    Image(systemName: "plus.circle.fill")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Color.financeAccent)
                        .frame(width: 36, height: 36)
                        .background(Color.primary.opacity(0.06), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Añadir deuda")
            }

            if debts.isEmpty {
                emptyState
            } else {
                ForEach(debts) { debt in
                    Button {
                        selectedDebt = debt
                    } label: {
                        DebtCard(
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
        }
        .padding(FinanceGlassTokens.Spacing.medium)
        .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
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

    private var emptyState: some View {
        Button {
            showingAddDebt = true
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "plus.circle.dashed")
                    .font(.title2)
                    .foregroundStyle(.primary)
                    .frame(width: 44, height: 44)
                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Añade un préstamo")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                    Text("Consulta cuánto debes, cuántos intereses te quedan y cuándo terminas.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(14)
            .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.07), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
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

private struct DebtCard: View {
    let name: String
    let summary: DebtCalculator.Summary
    let currencyCode: String
    let hideBalances: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(name)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }

            if summary.isPaidOff {
                Label("Deuda pagada", systemImage: "checkmark.seal.fill")
                    .font(.headline)
                    .foregroundStyle(.green)
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Pendiente")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Text(summary.remainingPrincipal.masked(hideBalances, code: currencyCode))
                        .font(.system(size: 28, weight: .medium, design: .rounded))
                        .tracking(-0.6)
                        .lineLimit(1)
                        .minimumScaleFactor(0.65)
                }

                DebtProgressBar(progress: summary.progress)

                HStack(alignment: .firstTextBaseline) {
                    Text("\(summary.progress.debtPercentText) pagado")
                    Spacer(minLength: 8)
                    if let next = summary.nextInstallment {
                        Text("\(next.amount.masked(hideBalances, code: currencyCode)) · \(next.date.asSpanishShortDate())")
                    }
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)

                if summary.overdueCount > 0 {
                    DebtOverdueLabel(count: summary.overdueCount)
                }
            }
        }
        .padding(16)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.07), lineWidth: 1)
        )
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
        .frame(height: 10)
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
