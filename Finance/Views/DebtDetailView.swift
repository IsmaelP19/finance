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
    @State private var showingRepayment = false
    @State private var showingDeleteConfirmation = false

    var body: some View {
        let summary = DebtService.summary(of: debt, rules: rules, movements: payments)
        let activeRule = DebtService.activeRule(for: debt, in: rules)

        NavigationStack {
            Form {
                balanceSection(summary)
                evolutionSection(DebtService.evolution(of: debt, summary: summary, rules: rules, movements: payments))

                if let next = summary.nextInstallment {
                    nextInstallmentSection(next)
                }

                if !summary.isPaidOff {
                    paymentSection(activeRule, paused: DebtService.pausedRule(for: debt, in: rules))
                }

                repaymentsSection(
                    DebtService.earlyRepayments(of: debt, in: payments), canRepay: !summary.isPaidOff
                )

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
            .financeFormContainer()
            .navigationTitle(debt.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    FinanceCloseButton { dismiss() }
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
                        Image(systemName: "ellipsis")
                    }
                    .accessibilityLabel("Opciones de la deuda")
                }
            }
            .sheet(isPresented: $showingEditor) {
                DebtFormView(debtToEdit: debt)
            }
            .sheet(isPresented: $showingRepayment) {
                DebtRepaymentView(debt: debt, rules: rules, payments: payments)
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
                Text(summary.isPaidOff ? "Deuda pagada" : "Te queda por pagar")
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
                    // Al amortizar puede haber menos cuotas que al principio.
                    if let paid = summary.paidInstallments, !summary.isPaidOff {
                        Text("\(paid) de \(paid + summary.schedule.count) cuotas")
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
                FinanceValueRow("Terminas", value: last.date.asSpanishShortDate())
            }
        }
        .financeGlassFormSection()
    }

    @ViewBuilder
    private func evolutionSection(_ evolution: DebtCalculator.Evolution) -> some View {
        if evolution.paid.count + evolution.pending.count > 2 {
            Section {
                DebtEvolutionChart(evolution: evolution, currencyCode: currencyCode)
                    .padding(.vertical, 6)
            } header: {
                FinanceGlassSectionHeader(title: "Cómo baja la deuda")
            } footer: {
                if let date = evolution.estimatedUntil {
                    Text("Hasta \(date.formatted(.dateTime.month(.wide).year().locale(Locale(identifier: "es_ES")))) es aproximado: se calcula con lo que pediste y lo que te quedaba.")
                } else if debt.initialAmount == nil || debt.totalInstallments == nil {
                    Text("Para ver también lo que ya habías pagado, edita la deuda y pon en «Añadir más datos» el primer pago y el importe que pediste.")
                }
            }
            .financeGlassFormSection()
        }
    }

    private func nextInstallmentSection(_ installment: DebtCalculator.Installment) -> some View {
        Section {
            FinanceValueRow("Fecha", value: installment.date.asSpanishShortDate())
            amountRow("Cuota", installment.amount)
            amountRow("Intereses", installment.interest)
            amountRow("Baja la deuda", installment.principal)
            amountRow("Te quedará por pagar", installment.remainingPrincipal)
        } header: {
            FinanceGlassSectionHeader(title: "Próxima cuota")
        }
        .financeGlassFormSection()
    }

    private func paymentSection(_ rule: RecurringMovement?, paused: RecurringMovement?) -> some View {
        Section {
            if let rule {
                FinanceValueRow("Pago recurrente", value: rule.concept)
                if let account = rule.account {
                    FinanceValueRow("Cuenta", value: account.name)
                }
            } else if let paused {
                Label("«\(paused.concept)» está en pausa", systemImage: "pause.circle.fill")
                    .foregroundStyle(.orange)
            } else {
                Label("Sin pago recurrente activo", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }
        } header: {
            FinanceGlassSectionHeader(title: "Cómo se paga")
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

    @ViewBuilder
    private func repaymentsSection(_ repayments: [Movement], canRepay: Bool) -> some View {
        if canRepay || !repayments.isEmpty {
            Section {
                ForEach(repayments) { repayment in
                    VStack(alignment: .leading, spacing: 4) {
                        amountRow(repayment.occurredAt.asSpanishShortDate(), repayment.earlyRepaymentPrincipal)
                        if let cost = repayment.earlyRepaymentCost, cost > 0 {
                            Text("Más \(cost.masked(hideBalances, code: currencyCode)) de comisión e intereses")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
                if canRepay {
                    Button("Amortizar deuda") { showingRepayment = true }
                }
            } header: {
                FinanceGlassSectionHeader(title: "Amortizaciones")
            } footer: {
                if repayments.isEmpty {
                    Text("Adelanta una parte o toda la deuda para pagar menos intereses.")
                } else {
                    Text("Para deshacer una, bórrala en Movimientos.")
                }
            }
            .financeGlassFormSection()
        }
    }

    private func conditionsSection(_ summary: DebtCalculator.Summary) -> some View {
        Section {
            FinanceValueRow("TIN", value: "\(DebtRateText.format(debt.annualRate)) %")
            if let rate = debt.annualEquivalentRate {
                FinanceValueRow("TAE", value: "\(DebtRateText.format(rate)) %")
            }
            if let initial = debt.initialAmount {
                amountRow("Importe que pediste", initial)
            }
            if !summary.schedule.isEmpty {
                FinanceValueRow("Cuotas pendientes", value: "\(summary.schedule.count)")
            }
            if let last = summary.lastInstallment {
                amountRow("Última cuota", last.amount)
            }
            if let fee = debt.earlyRepaymentFeeRate {
                FinanceValueRow("Comisión por adelantar pagos", value: "\(DebtRateText.format(fee)) %")
            }
            if let asset = debt.assetValue {
                amountRow("Lo que vale hoy lo comprado", asset)
            }
            if !debt.notes.isEmpty {
                Text(debt.notes)
                    .foregroundStyle(.secondary)
            }
        } header: {
            FinanceGlassSectionHeader(title: "Condiciones")
        }
        .financeGlassFormSection()
    }

    private func amountRow(_ title: String, _ amount: Decimal) -> some View {
        FinanceValueRow(title, value: amount.masked(hideBalances, code: currencyCode))
    }
}

private struct DebtScheduleView: View {
    @AppStorage(HideBalances.storageKey) private var hideBalances = false
    let schedule: [DebtCalculator.Installment]
    let currencyCode: String

    var body: some View {
        Form {
            if schedule.count > 1, schedule.contains(where: { $0.interest > 0 }) {
                Section {
                    DebtInstallmentsChart(schedule: schedule, currencyCode: currencyCode)
                        .padding(.vertical, 6)
                } header: {
                    FinanceGlassSectionHeader(title: "En qué se va lo que pagas")
                }
                .financeGlassFormSection()
            }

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
        .financeFormContainer()
        .navigationTitle("Cuotas pendientes")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func money(_ amount: Decimal) -> String {
        amount.masked(hideBalances, code: currencyCode)
    }
}
