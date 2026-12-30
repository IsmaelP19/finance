//
//  SubscriptionsSection.swift
//  Finance
//

import SwiftUI
import SwiftData

/// Sección de suscripciones de la pantalla de inicio.
struct SubscriptionsSection: View {
    @AppStorage(HideBalances.storageKey) private var hideBalances = false

    let rules: [RecurringMovement]
    let movements: [Movement]
    let currencyCode: String

    @State private var showingDetail = false
    @State private var showingPicker = false

    var body: some View {
        let subscriptions = SubscriptionService.subscriptions(rules: rules, movements: movements)
        let candidates = SubscriptionService.candidates(in: rules)

        // Mientras hay una hoja abierta se mantiene, aunque se desmarquen todas.
        if !candidates.isEmpty || showingDetail || showingPicker {
            FinanceBlock("Suscripciones") {
                if subscriptions.isEmpty {
                    FinanceNoticeRow(
                        text: "Elige tus suscripciones",
                        detail: suggestion(SubscriptionService.suggested(in: candidates).count),
                        systemImage: "checklist"
                    ) {
                        showingPicker = true
                    }
                } else {
                    Button {
                        showingDetail = true
                    } label: {
                        SubscriptionsSummary(
                            subscriptions: subscriptions, currencyCode: currencyCode, hideBalances: hideBalances
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Abre la lista de suscripciones")
                }
            }
            .sheet(isPresented: $showingDetail) {
                SubscriptionsView(currencyCode: currencyCode)
            }
            .sheet(isPresented: $showingPicker) {
                SubscriptionPickerView(currencyCode: currencyCode)
            }
        }
    }

    private func suggestion(_ count: Int) -> String {
        switch count {
        case 0: return "Marca qué gastos recurrentes lo son para ver cuánto te cuestan."
        case 1: return "Hay 1 gasto recurrente que parece serlo."
        default: return "Hay \(count) gastos recurrentes que parecen serlo."
        }
    }
}

private struct SubscriptionsSummary: View {
    let subscriptions: [Subscription]
    let currencyCode: String
    let hideBalances: Bool

    private var detail: String {
        let count = subscriptions.count == 1 ? "1 activa" : "\(subscriptions.count) activas"
        guard let next = subscriptions.min(by: { $0.nextDate < $1.nextDate }) else { return count }
        return "\(count) · Próxima: \(next.concept), \(next.nextDate.asSpanishShortDate())"
    }

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 6) {
                SubscriptionsTotal(
                    subscriptions: subscriptions, currencyCode: currencyCode, hideBalances: hideBalances, font: .title3
                )

                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                let duplicated = subscriptions.filter { !$0.duplicates.isEmpty }.count
                if duplicated > 0 {
                    SubscriptionWarning(
                        text: duplicated == 1 ? "1 parece duplicada" : "\(duplicated) parecen duplicadas"
                    )
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

private struct SubscriptionsTotal: View {
    let subscriptions: [Subscription]
    let currencyCode: String
    let hideBalances: Bool
    let font: Font

    var body: some View {
        let yearly = subscriptions.reduce(Decimal(0)) { $0 + $1.yearlyCost }
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("\((yearly / 12).masked(hideBalances, code: currencyCode)) al mes")
                    .font(font.weight(.semibold))
                Text("\(yearly.masked(hideBalances, code: currencyCode)) al año")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            if subscriptions.contains(where: \.isShared) {
                let charged = subscriptions.reduce(Decimal(0)) { $0 + $1.yearlyCharge }
                Text("Es tu parte de \((charged / 12).masked(hideBalances, code: currencyCode)) al mes")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// Sin `Label`: dentro de un formulario separa demasiado el icono del texto.
private struct SubscriptionWarning: View {
    let text: String
    var systemImage = "exclamationmark.triangle.fill"

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: systemImage)
                .accessibilityHidden(true)
            Text(text)
        }
        .font(.caption.weight(.medium))
        .foregroundStyle(.orange)
    }
}

/// Lista de suscripciones con su coste anual.
private struct SubscriptionsView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage(HideBalances.storageKey) private var hideBalances = false
    @Query private var rules: [RecurringMovement]
    @Query(filter: #Predicate<Movement> { $0.recurringRuleId != nil }) private var movements: [Movement]

    let currencyCode: String

    @State private var showingPicker = false

    var body: some View {
        let subscriptions = SubscriptionService.subscriptions(rules: rules, movements: movements)

        NavigationStack {
            Form {
                Section {
                    SubscriptionsTotal(
                        subscriptions: subscriptions, currencyCode: currencyCode, hideBalances: hideBalances, font: .title2
                    )
                    .padding(.vertical, 6)
                    .accessibilityElement(children: .combine)
                } footer: {
                    Text(subscriptions.contains(where: \.isShared)
                        ? "Las que no son mensuales se reparten por meses. En las compartidas solo cuenta tu parte, según tus últimos pagos."
                        : "Las que no son mensuales se reparten por meses para poder compararlas.")
                }
                .financeGlassFormSection()

                Section {
                    ForEach(subscriptions) { subscription in
                        NavigationLink {
                            SubscriptionDetailView(subscription: subscription, currencyCode: currencyCode)
                        } label: {
                            row(subscription)
                        }
                    }
                    if subscriptions.isEmpty {
                        Text("No hay ninguna marcada.")
                            .foregroundStyle(.secondary)
                    }
                }
                .financeGlassFormSection()
            }
            .financeFormContainer()
            .navigationTitle("Suscripciones")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    FinanceCloseButton { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Editar") { showingPicker = true }
                }
            }
            .sheet(isPresented: $showingPicker) {
                SubscriptionPickerView(currencyCode: currencyCode)
            }
        }
    }

    private func row(_ subscription: Subscription) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(subscription.concept)
                    .fontWeight(.medium)
                    .lineLimit(2)
                Spacer(minLength: 8)
                Text("\(subscription.monthlyCost.masked(hideBalances, code: currencyCode))/mes")
                    .fontWeight(.medium)
                    .monospacedDigit()
            }
            HStack(alignment: .firstTextBaseline) {
                Text("\(subscription.frequency.displayName) · \(subscription.nextDate.asSpanishShortDate())")
                Spacer(minLength: 8)
                if subscription.isShared {
                    Text("\(subscription.ownAmount.masked(hideBalances, code: currencyCode)) de \(subscription.amount.masked(hideBalances, code: currencyCode))")
                        .monospacedDigit()
                } else if subscription.frequency != .monthly {
                    Text(subscription.amount.masked(hideBalances, code: currencyCode))
                        .monospacedDigit()
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)

            if let raise = subscription.recentRaise, let previous = raise.raisedFrom {
                SubscriptionWarning(
                    text: "Subió de \(previous.masked(hideBalances, code: currencyCode)) a \(raise.amount.masked(hideBalances, code: currencyCode))",
                    systemImage: "arrow.up.right"
                )
            }
            if !subscription.duplicates.isEmpty {
                SubscriptionWarning(text: "Parece duplicada")
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct SubscriptionDetailView: View {
    @AppStorage(HideBalances.storageKey) private var hideBalances = false

    let subscription: Subscription
    let currencyCode: String

    var body: some View {
        Form {
            Section {
                FinanceValueRow("Al mes", value: money(subscription.monthlyCost))
                FinanceValueRow("Al año", value: money(subscription.yearlyCost))
                FinanceValueRow("Cobro", value: "\(money(subscription.amount)) · \(subscription.frequency.displayName)")
                if subscription.isShared {
                    FinanceValueRow("Tu parte", value: money(subscription.ownAmount))
                }
                FinanceValueRow("Próximo", value: subscription.nextDate.asSpanishShortDate())
                FinanceValueRow("Cuenta", value: subscription.accountName)
            } footer: {
                Text("Para cambiar el precio, tócala en el Calendario. Para pausarla o finalizarla, desliza y usa Gestionar.")
            }
            .financeGlassFormSection()

            if !subscription.duplicates.isEmpty {
                Section {
                    ForEach(subscription.duplicates) { duplicate in
                        FinanceValueRow(
                            "Próximo: \(duplicate.nextDate.asSpanishShortDate())",
                            value: "\(money(duplicate.amount)) · \(duplicate.frequency.displayName)"
                        )
                    }
                } header: {
                    FinanceGlassSectionHeader(title: "Posible duplicada")
                } footer: {
                    Text("Hay otro recurrente activo con el mismo nombre y cuenta. No se suma al total. Si sobra, finalízalo en el Calendario, en la fecha indicada.")
                }
                .financeGlassFormSection()
            }

            Section {
                ForEach(subscription.payments) { payment in
                    VStack(alignment: .leading, spacing: 4) {
                        FinanceValueRow(payment.date.asSpanishShortDate(), value: money(payment.amount))
                        if let previous = payment.raisedFrom {
                            SubscriptionWarning(text: "Antes, \(money(previous))", systemImage: "arrow.up.right")
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
                if subscription.payments.isEmpty {
                    Text("Aún no hay pagos confirmados.")
                        .foregroundStyle(.secondary)
                }
            } header: {
                FinanceGlassSectionHeader(title: "Pagos")
            } footer: {
                if !subscription.payments.isEmpty {
                    Text("Se señalan las subidas de al menos un 5 % y \(Decimal(0.5).asCurrency(code: currencyCode)).")
                }
            }
            .financeGlassFormSection()
        }
        .financeFormContainer()
        .navigationTitle(subscription.concept)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func money(_ amount: Decimal) -> String {
        amount.masked(hideBalances, code: currencyCode)
    }
}

/// Marca qué gastos recurrentes son suscripciones. La primera vez propone los de
/// la categoría «Suscripciones».
private struct SubscriptionPickerView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @AppStorage(HideBalances.storageKey) private var hideBalances = false
    @Query private var rules: [RecurringMovement]

    let currencyCode: String

    @State private var candidates: [RecurringMovement] = []
    @State private var selectedIDs: Set<UUID> = []
    @State private var didLoad = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(candidates) { rule in
                        Toggle(isOn: selection(of: rule)) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(rule.concept)
                                Text("\(rule.amount.masked(hideBalances, code: currencyCode)) · \(rule.frequency.displayName) · \(rule.accountsText)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                } footer: {
                    Text("Solo aparecen los gastos recurrentes activos. Las cuotas de tus deudas no se incluyen.")
                }
                .financeGlassFormSection()
            }
            .financeFormContainer()
            .navigationTitle("Elegir suscripciones")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    FinanceCancelButton { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    FinanceConfirmButton("Guardar suscripciones", action: save)
                }
            }
            .onAppear(perform: load)
            .alert(
                "No se pudieron guardar",
                isPresented: Binding(
                    get: { errorMessage != nil },
                    set: { if !$0 { errorMessage = nil } }
                )
            ) {
                Button("Aceptar", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
        }
    }

    private func selection(of rule: RecurringMovement) -> Binding<Bool> {
        Binding(
            get: { selectedIDs.contains(rule.id) },
            set: { isOn in
                if isOn { selectedIDs.insert(rule.id) } else { selectedIDs.remove(rule.id) }
            }
        )
    }

    private func load() {
        guard !didLoad else { return }
        didLoad = true
        candidates = SubscriptionService.candidates(in: rules)
        let marked = candidates.filter(\.isSubscription)
        selectedIDs = Set((marked.isEmpty ? SubscriptionService.suggested(in: candidates) : marked).map(\.id))
    }

    private func save() {
        for rule in candidates where rule.isSubscription != selectedIDs.contains(rule.id) {
            rule.isSubscription.toggle()
            rule.updatedAt = Date()
        }
        do {
            try modelContext.save()
            HapticFeedback.success()
            dismiss()
        } catch {
            modelContext.rollback()
            errorMessage = error.localizedDescription
        }
    }
}
