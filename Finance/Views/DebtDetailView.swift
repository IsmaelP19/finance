//
//  DebtDetailView.swift
//  Finance
//

import SwiftUI
import SwiftData

/// Estado de una deuda, próxima cuota, condiciones y calendario restante.
struct DebtDetailView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage(HideBalances.storageKey) private var hideBalances = false
    @Query private var rules: [RecurringMovement]
    @Query(filter: #Predicate<Movement> { $0.debtId != nil }) private var payments: [Movement]

    let debt: Debt
    let currencyCode: String
    let onDelete: () -> Void

    @State private var showingEditor = false
    @State private var showingDeleteConfirmation = false

    var body: some View {
        let summary = DebtService.summary(of: debt, rules: rules, movements: payments)
        let activeRule = DebtService.activeRule(for: debt, in: rules)

        NavigationStack {
            Form {
                balanceSection(summary)

                if let next = summary.nextInstallment {
                    nextInstallmentSection(next)
                }

                if !summary.isPaidOff {
                    paymentSection(activeRule, paused: DebtService.pausedRule(for: debt, in: rules))
                }

                conditionsSection(summary)

                if !summary.schedule.isEmpty {
                    Section {
                        NavigationLink {
                            DebtScheduleView(schedule: summary.schedule, currencyCode: currencyCode)
                        } label: {
                            Label("Ver las cuotas pendientes", systemImage: "list.bullet.rectangle")
                        }
                    } footer: {
                        Text("Calculado a tipo fijo con cuotas mensuales. El banco puede tener pequeñas diferencias; si las ves, edita la deuda y pon su dato.")
                    }
                    .financeGlassFormSection()
                }
            }
            .financeGlassListContainer()
            .navigationTitle(debt.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cerrar") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button {
                            showingEditor = true
                        } label: {
                            Label("Editar o ajustar", systemImage: "pencil")
                        }
                        Button(role: .destructive) {
                            showingDeleteConfirmation = true
                        } label: {
                            Label("Eliminar", systemImage: "trash")
                        }
                        .tint(.red)
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .accessibilityLabel("Opciones de la deuda")
                }
            }
            .sheet(isPresented: $showingEditor) {
                DebtFormView(debtToEdit: debt)
            }
            .confirmationDialog(
                "Eliminar deuda",
                isPresented: $showingDeleteConfirmation,
                titleVisibility: .visible
            ) {
                Button("Eliminar", role: .destructive, action: onDelete)
                Button("Cancelar", role: .cancel) {}
            } message: {
                Text("Se elimina el seguimiento de la deuda. Los movimientos y el pago recurrente se conservan. Esta acción no se puede deshacer.")
            }
        }
    }

    private func balanceSection(_ summary: DebtCalculator.Summary) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 12) {
                Text(summary.isPaidOff ? "Deuda pagada" : "Pendiente")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(summary.remainingPrincipal.masked(hideBalances, code: currencyCode))
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                DebtProgressBar(progress: summary.progress)
                HStack {
                    Text("\(summary.progress.debtPercentText) pagado")
                    Spacer()
                    if let paid = summary.paidInstallments, let total = debt.totalInstallments {
                        Text("\(paid) de \(total) cuotas")
                    }
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)

                if summary.overdueCount > 0 {
                    DebtOverdueLabel(count: summary.overdueCount)
                }
            }
            .padding(.vertical, 6)
            .accessibilityElement(children: .combine)

            if !summary.isPaidOff {
                amountRow("Intereses por pagar", summary.remainingInterest)
            }
            if let last = summary.lastInstallment {
                LabeledContent("Terminas", value: last.date.asSpanishShortDate())
            }
        }
        .financeGlassFormSection()
    }

    private func nextInstallmentSection(_ installment: DebtCalculator.Installment) -> some View {
        Section {
            LabeledContent("Fecha", value: installment.date.asSpanishShortDate())
            amountRow("Cuota", installment.amount)
            amountRow("Intereses", installment.interest)
            amountRow("Baja la deuda", installment.principal)
            amountRow("Pendiente después", installment.remainingPrincipal)
        } header: {
            FinanceGlassSectionHeader(title: "Próxima cuota", systemImage: "calendar")
        }
        .financeGlassFormSection()
    }

    private func paymentSection(_ rule: RecurringMovement?, paused: RecurringMovement?) -> some View {
        Section {
            if let rule {
                LabeledContent("Recurrente", value: rule.concept)
                if let account = rule.account {
                    LabeledContent("Cuenta", value: account.name)
                }
            } else if let paused {
                Label("«\(paused.concept)» está en pausa", systemImage: "pause.circle.fill")
                    .foregroundStyle(.orange)
            } else {
                Label("Sin pago recurrente activo", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }
        } header: {
            FinanceGlassSectionHeader(title: "Pago", systemImage: "arrow.triangle.2.circlepath")
        } footer: {
            if rule != nil {
                Text("La deuda baja cuando confirmas cada cuota en Movimientos o en el Calendario.")
            } else if paused != nil {
                Text("Reactívalo en el Calendario para que la deuda siga bajando con cada cuota.")
            } else {
                Text("La deuda no bajará sola. Edítala para enlazar un recurrente.")
            }
        }
        .financeGlassFormSection()
    }

    private func conditionsSection(_ summary: DebtCalculator.Summary) -> some View {
        Section {
            LabeledContent("TIN", value: "\(DebtRateText.format(debt.annualRate)) %")
            if let rate = debt.annualEquivalentRate {
                LabeledContent("TAE", value: "\(DebtRateText.format(rate)) %")
            }
            if let initial = debt.initialAmount {
                amountRow("Importe inicial", initial)
            }
            if !summary.schedule.isEmpty {
                LabeledContent("Cuotas pendientes", value: "\(summary.schedule.count)")
            }
            if let last = summary.lastInstallment {
                amountRow("Última cuota", last.amount)
            }
            if let fee = debt.earlyRepaymentFeeRate {
                LabeledContent("Comisión por amortizar", value: "\(DebtRateText.format(fee)) %")
            }
            if let asset = debt.assetValue {
                amountRow("Valor del bien", asset)
            }
            if !debt.notes.isEmpty {
                Text(debt.notes)
                    .foregroundStyle(.secondary)
            }
        } header: {
            FinanceGlassSectionHeader(title: "Condiciones", systemImage: "doc.text")
        }
        .financeGlassFormSection()
    }

    private func amountRow(_ title: String, _ amount: Decimal) -> some View {
        LabeledContent(title, value: amount.masked(hideBalances, code: currencyCode))
    }
}

private struct DebtScheduleView: View {
    @AppStorage(HideBalances.storageKey) private var hideBalances = false
    let schedule: [DebtCalculator.Installment]
    let currencyCode: String

    var body: some View {
        Form {
            Section {
                ForEach(schedule) { installment in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(installment.date.asSpanishShortDate())
                                .fontWeight(.medium)
                            Spacer()
                            Text(money(installment.amount))
                                .fontWeight(.semibold)
                        }
                        HStack(alignment: .top) {
                            Text("Intereses \(money(installment.interest))")
                            Spacer()
                            Text("Quedan \(money(installment.remainingPrincipal))")
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .financeGlassFormSection()
        }
        .financeGlassListContainer()
        .navigationTitle("Cuotas pendientes")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func money(_ amount: Decimal) -> String {
        amount.masked(hideBalances, code: currencyCode)
    }
}
