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
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Label("Suscripciones", systemImage: "arrow.triangle.2.circlepath")
                        .font(.caption.weight(.bold))
                        .textCase(.uppercase)
                        .tracking(0.7)
                        .foregroundStyle(.primary.opacity(0.78))

                    Text("Lo que te cuestan al mes y al año")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if subscriptions.isEmpty {
                    emptyState(suggestedCount: SubscriptionService.suggested(in: candidates).count)
                } else {
                    Button {
                        showingDetail = true
                    } label: {
                        SubscriptionsCard(
                            subscriptions: subscriptions, currencyCode: currencyCode, hideBalances: hideBalances
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Abre la lista de suscripciones")
                }
            }
            .padding(FinanceGlassTokens.Spacing.medium)
            .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
            )
            .sheet(isPresented: $showingDetail) {
                SubscriptionsView(currencyCode: currencyCode)
            }
            .sheet(isPresented: $showingPicker) {
                SubscriptionPickerView(currencyCode: currencyCode)
            }
        }
    }

    private func emptyState(suggestedCount: Int) -> some View {
        Button {
            showingPicker = true
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "checklist")
                    .font(.title2)
                    .foregroundStyle(.primary)
                    .frame(width: 44, height: 44)
                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Elige tus suscripciones")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                    Text(suggestion(suggestedCount))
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

    private func suggestion(_ count: Int) -> String {
        switch count {
        case 0: return "Marca qué gastos recurrentes lo son para ver cuánto te cuestan."
        case 1: return "Hay 1 gasto recurrente que parece serlo."
        default: return "Hay \(count) gastos recurrentes que parecen serlo."
        }
    }
}

private struct SubscriptionsCard: View {
    let subscriptions: [Subscription]
    let currencyCode: String
    let hideBalances: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(subscriptions.count == 1 ? "1 activa" : "\(subscriptions.count) activas")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }

            SubscriptionsTotal(
                subscriptions: subscriptions, currencyCode: currencyCode, hideBalances: hideBalances, size: 28
            )

            if let next = subscriptions.min(by: { $0.nextDate < $1.nextDate }) {
                Text("Próxima: \(next.concept) · \(next.nextDate.asSpanishShortDate())")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
            }

            let duplicated = subscriptions.filter { !$0.duplicates.isEmpty }.count
            if duplicated > 0 {
                SubscriptionWarning(
                    text: duplicated == 1 ? "1 parece duplicada" : "\(duplicated) parecen duplicadas"
                )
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

private struct SubscriptionsTotal: View {
    let subscriptions: [Subscription]
    let currencyCode: String
    let hideBalances: Bool
    let size: CGFloat

    var body: some View {
        let yearly = subscriptions.reduce(Decimal(0)) { $0 + $1.yearlyCost }
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text((yearly / 12).masked(hideBalances, code: currencyCode))
                    .font(.system(size: size, weight: .medium, design: .rounded))
                    .tracking(-0.6)
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
                Text("al mes")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Text("\(yearly.masked(hideBalances, code: currencyCode)) al año")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            if subscriptions.contains(where: \.isShared) {
                let charged = subscriptions.reduce(Decimal(0)) { $0 + $1.yearlyCharge }
                Text("Tu parte de \((charged / 12).masked(hideBalances, code: currencyCode)) al mes")
                    .font(.caption.weight(.medium))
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
                        subscriptions: subscriptions, currencyCode: currencyCode, hideBalances: hideBalances, size: 34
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
                } header: {
                    FinanceGlassSectionHeader(title: "Activas", systemImage: "arrow.triangle.2.circlepath")
                }
                .financeGlassFormSection()
            }
            .financeGlassListContainer()
            .navigationTitle("Suscripciones")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cerrar") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Elegir") { showingPicker = true }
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
                Text("\(subscription.yearlyCost.masked(hideBalances, code: currencyCode))/año")
                    .fontWeight(.semibold)
                    .monospacedDigit()
            }
            HStack(alignment: .firstTextBaseline) {
                Text("\(subscription.frequency.displayName) · \(subscription.nextDate.asSpanishShortDate())")
                Spacer(minLength: 8)
                if subscription.isShared {
                    Text("\(subscription.ownAmount.masked(hideBalances, code: currencyCode)) de \(subscription.amount.masked(hideBalances, code: currencyCode))")
                        .monospacedDigit()
                } else if subscription.frequency != .yearly {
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
                LabeledContent("Al mes", value: money(subscription.monthlyCost))
                LabeledContent("Al año", value: money(subscription.yearlyCost))
                LabeledContent("Cobro", value: "\(money(subscription.amount)) · \(subscription.frequency.displayName)")
                if subscription.isShared {
                    LabeledContent("Tu parte", value: money(subscription.ownAmount))
                }
                LabeledContent("Próximo", value: subscription.nextDate.asSpanishShortDate())
                LabeledContent("Cuenta", value: subscription.accountName)
            } footer: {
                Text("Para cambiar el precio, tócala en el Calendario. Para pausarla o finalizarla, desliza y usa Gestionar.")
            }
            .financeGlassFormSection()

            if !subscription.duplicates.isEmpty {
                Section {
                    ForEach(subscription.duplicates) { duplicate in
                        LabeledContent(
                            "Próximo: \(duplicate.nextDate.asSpanishShortDate())",
                            value: "\(money(duplicate.amount)) · \(duplicate.frequency.displayName)"
                        )
                    }
                } header: {
                    FinanceGlassSectionHeader(title: "Posible duplicada", systemImage: "exclamationmark.triangle")
                } footer: {
                    Text("Hay otro recurrente activo con el mismo nombre y cuenta. No se suma al total. Si sobra, finalízalo en el Calendario, en la fecha indicada.")
                }
                .financeGlassFormSection()
            }

            Section {
                ForEach(subscription.payments) { payment in
                    VStack(alignment: .leading, spacing: 4) {
                        LabeledContent(payment.date.asSpanishShortDate(), value: money(payment.amount))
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
                FinanceGlassSectionHeader(title: "Pagos", systemImage: "clock.arrow.circlepath")
            } footer: {
                if !subscription.payments.isEmpty {
                    Text("Se señalan las subidas de al menos un 5 % y \(Decimal(0.5).asCurrency(code: currencyCode)).")
                }
            }
            .financeGlassFormSection()
        }
        .financeGlassListContainer()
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
                        .tint(.financeAccent)
                    }
                } footer: {
                    Text("Solo aparecen los gastos recurrentes activos. Las cuotas de tus deudas no se incluyen.")
                }
                .financeGlassFormSection()
            }
            .financeGlassListContainer()
            .navigationTitle("Suscripciones")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancelar") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Guardar", action: save)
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
