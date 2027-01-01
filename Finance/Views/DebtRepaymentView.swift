//
//  DebtRepaymentView.swift
//  Finance
//

import SwiftUI
import SwiftData

/// Adelantar dinero de una deuda, en parte o entera, con la comisión que cobre el banco.
struct DebtRepaymentView: View {
    private enum FeeKind: Hashable {
        case none
        case percentage
        case amount
    }

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @AppStorage(AppCurrency.storageKey) private var appCurrencyCode = AppCurrency.fallbackCode
    @Query(sort: [SortDescriptor(\MovementCategory.name)]) private var categories: [MovementCategory]

    let debt: Debt
    let rules: [RecurringMovement]
    let payments: [Movement]

    @State private var paysEverything = false
    @State private var principalText = ""
    @State private var lowersInstallment = false
    @State private var feeKind: FeeKind = .percentage
    @State private var feeRateText = ""
    @State private var feeAmountText = ""
    /// Vacío mientras se use la estimación.
    @State private var interestText: String?
    @State private var date = Date()
    @State private var account: BankAccount?
    @State private var category: MovementCategory?

    @State private var hasLoaded = false
    @State private var showingAccountPicker = false
    @State private var showingCategoryPicker = false
    @State private var showingNewCategory = false
    @State private var validationMessage: String?

    private var calendar: Calendar { RecurringMovementService.recurrenceCalendar }

    var body: some View {
        let current = DebtService.summary(of: debt, rules: rules, movements: payments)

        NavigationStack {
            Form {
                amountSection(current)
                feeSection(current)
                if !paysEverything { effectSection(current) }
                paymentSection
                resultSection(current)
            }
            .environment(\.locale, Locale(identifier: "es_ES"))
            .financeFormContainer()
            .scrollDismissesKeyboard(.immediately)
            .navigationTitle("Amortizar deuda")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    FinanceCancelButton { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    FinanceConfirmButton("Guardar amortización") { save(current) }
                }
            }
            .onAppear(perform: loadDefaults)
            .sheet(isPresented: $showingAccountPicker) {
                MovementAccountPickerSheet(selection: $account, navigationTitle: "Cuenta")
            }
            .sheet(isPresented: $showingCategoryPicker) {
                MovementCategoryPickerSheet(selection: $category) { showingNewCategory = true }
            }
            .sheet(isPresented: $showingNewCategory) {
                CategoryEditorSheet(onSaved: { category = $0 })
            }
            .alert(
                "Revisa los datos",
                isPresented: Binding(
                    get: { validationMessage != nil },
                    set: { if !$0 { validationMessage = nil } }
                )
            ) {
                Button("Aceptar", role: .cancel) {}
            } message: {
                Text(validationMessage ?? "")
            }
        }
    }

    // MARK: - Secciones

    private func amountSection(_ current: DebtCalculator.Summary) -> some View {
        Section {
            Picker("Cuánto amortizas", selection: $paysEverything) {
                Text("Una parte").tag(false)
                Text("Toda la deuda").tag(true)
            }
            .pickerStyle(.segmented)

            if paysEverything {
                amountRow("Te queda por pagar", current.remainingPrincipal)
                if estimatedInterest(current) > 0 {
                    DebtNumberField(
                        "Intereses hasta ese día",
                        text: Binding(
                            get: { interestText ?? estimatedInterest(current).asEditableAmount() },
                            set: { interestText = $0 }
                        ),
                        unit: AppCurrency.symbol(for: appCurrencyCode)
                    )
                }
            } else {
                DebtNumberField("Importe", text: $principalText, unit: AppCurrency.symbol(for: appCurrencyCode))
            }
            DatePicker("Fecha", selection: $date, in: ...Date(), displayedComponents: .date)
        } header: {
            FinanceGlassSectionHeader(title: "¿Cuánto amortizas?")
        } footer: {
            if !paysEverything {
                Text("Lo que baja la deuda, sin contar la comisión. Te quedan \(current.remainingPrincipal.asCurrency(code: appCurrencyCode)).")
            } else if estimatedInterest(current) > 0 {
                Text("Los intereses son una estimación de los días desde la última cuota. Si tu banco te da otra cifra, cámbiala.")
            }
        }
        .financeGlassFormSection()
    }

    private func feeSection(_ current: DebtCalculator.Summary) -> some View {
        Section {
            Picker("Comisión", selection: $feeKind) {
                Text("Porcentaje").tag(FeeKind.percentage)
                Text("Importe").tag(FeeKind.amount)
                Text("Sin comisión").tag(FeeKind.none)
            }
            .pickerStyle(.segmented)

            switch feeKind {
            case .none:
                EmptyView()
            case .percentage:
                DebtNumberField("Comisión", text: $feeRateText, unit: "%")
                if let principal = principal(current), let fee, fee(principal) > 0 {
                    amountRow("Son", fee(principal))
                }
            case .amount:
                DebtNumberField("Comisión", text: $feeAmountText, unit: AppCurrency.symbol(for: appCurrencyCode))
            }
        } header: {
            FinanceGlassSectionHeader(title: "¿Te cobran comisión?")
        } footer: {
            if feeKind == .percentage {
                Text("Se calcula sobre lo que amortizas. Búscala en tu contrato como «comisión por reembolso anticipado».")
            }
        }
        .financeGlassFormSection()
    }

    private func effectSection(_ current: DebtCalculator.Summary) -> some View {
        Section {
            Picker("Qué cambia", selection: $lowersInstallment) {
                Text("Terminar antes").tag(false)
                Text("Pagar menos al mes").tag(true)
            }
            .pickerStyle(.segmented)
        } header: {
            FinanceGlassSectionHeader(title: "¿Qué quieres conseguir?")
        } footer: {
            if lowersInstallment {
                Text("Terminas cuando estaba previsto, con una cuota más baja.")
            } else if hasHigherFinalInstallment(current) {
                Text("Sigues pagando lo mismo al mes. Primero baja la última cuota, que es más alta que las demás; si amortizas más, terminas antes.")
            } else {
                Text("Sigues pagando lo mismo al mes, durante menos tiempo. Suele ahorrar más intereses.")
            }
        }
        .financeGlassFormSection()
    }

    private var paymentSection: some View {
        Section {
            FinanceSelectionRow("Cuenta", value: account?.name, detail: account?.bankDisplayName) {
                showingAccountPicker = true
            }
            FinanceSelectionRow("Categoría", value: category?.name) {
                showingCategoryPicker = true
            }
        } header: {
            FinanceGlassSectionHeader(title: "¿Cómo se paga?")
        } footer: {
            Text("Se apunta como un gasto en Movimientos.")
        }
        .financeGlassFormSection()
    }

    @ViewBuilder
    private func resultSection(_ current: DebtCalculator.Summary) -> some View {
        if let principal = principal(current), principal <= current.remainingPrincipal,
           let fee, let interest = interest(current) {
            let plan = plan(principal)
            Section {
                amountRow("Pagas", principal + fee(principal) + interest)
                amountRow("Te quedará por pagar", plan.after.remainingPrincipal)
                if let last = plan.after.lastInstallment, let previous = plan.before.lastInstallment {
                    if plan.installmentAmount != currentInstallment {
                        changeRow("Cuota", from: money(currentInstallment), to: money(plan.installmentAmount))
                    }
                    if last.date != previous.date {
                        changeRow("Terminas", from: previous.date.asSpanishShortDate(), to: last.date.asSpanishShortDate())
                    }
                    if last.amount != plan.installmentAmount {
                        amountRow("Última cuota", last.amount)
                    }
                }
                if plan.savedInterest - interest > 0 {
                    amountRow("Intereses que te ahorras", plan.savedInterest - interest)
                }
            } header: {
                FinanceGlassSectionHeader(title: "Cómo queda")
            } footer: {
                if plan.after.isPaidOff {
                    Text("La deuda quedará pagada y dejarán de aparecer sus cuotas.")
                } else {
                    Text("Es un cálculo. Si tu banco te da otra cifra, corrígela después en «Editar o ajustar».")
                }
            }
            .financeGlassFormSection()
        }
    }

    private func amountRow(_ title: String, _ amount: Decimal) -> some View {
        FinanceValueRow(title, value: money(amount))
    }

    private func changeRow(_ title: String, from old: String, to new: String) -> some View {
        LabeledContent(title) {
            VStack(alignment: .trailing, spacing: 2) {
                Text(new)
                    .foregroundStyle(.primary)
                Text("Antes: \(old)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }

    private func money(_ amount: Decimal) -> String { amount.asCurrency(code: appCurrencyCode) }

    // MARK: - Datos

    private var currentInstallment: Decimal { DebtService.currentInstallment(of: debt, rules: rules) }

    private func hasHigherFinalInstallment(_ current: DebtCalculator.Summary) -> Bool {
        (current.lastInstallment?.amount ?? 0) > currentInstallment * Decimal(string: "1.1")!
    }

    private func principal(_ current: DebtCalculator.Summary) -> Decimal? {
        if paysEverything { return current.remainingPrincipal }
        guard let amount = EditableAmount.parse(principalText), amount > 0 else { return nil }
        return amount
    }

    /// Cuánto cobran por amortizar un importe. `nil` si falta el dato.
    private var fee: ((Decimal) -> Decimal)? {
        switch feeKind {
        case .none:
            return { _ in 0 }
        case .percentage:
            guard let rate = DebtRateText.parse(feeRateText) else { return nil }
            return { DebtCalculator.percentage(rate, of: $0) }
        case .amount:
            guard let amount = EditableAmount.parse(feeAmountText), amount >= 0 else { return nil }
            return { _ in amount }
        }
    }

    private func estimatedInterest(_ current: DebtCalculator.Summary) -> Decimal {
        guard let next = current.nextInstallment else { return 0 }
        return DebtCalculator.accruedInterest(
            on: current.remainingPrincipal, annualRate: debt.annualRate,
            nextPaymentDate: next.date, until: date, calendar: calendar
        )
    }

    /// Solo al pagarla entera: en las parciales el banco los cobra en la cuota siguiente.
    private func interest(_ current: DebtCalculator.Summary) -> Decimal? {
        guard paysEverything else { return 0 }
        guard let interestText else { return estimatedInterest(current) }
        if interestText.trimmingCharacters(in: .whitespaces).isEmpty { return 0 }
        guard let amount = EditableAmount.parse(interestText), amount >= 0 else { return nil }
        return amount
    }

    private func plan(_ principal: Decimal) -> DebtCalculator.EarlyRepayment {
        DebtCalculator.earlyRepayment(
            of: principal, on: date, lowersInstallment: lowersInstallment && !paysEverything,
            terms: DebtService.terms(of: debt, rules: rules),
            payments: DebtService.confirmedPayments(of: debt, in: payments),
            now: Date(), calendar: calendar
        )
    }

    private func loadDefaults() {
        guard !hasLoaded else { return }
        hasLoaded = true
        feeRateText = debt.earlyRepaymentFeeRate.map { DebtRateText.format($0) } ?? ""
        let rule = DebtService.activeRule(for: debt, in: rules)
        account = rule?.account.flatMap { $0.isActive ? $0 : nil }
        category = rule?.category
    }

    // MARK: - Guardar

    private func save(_ current: DebtCalculator.Summary) {
        // Sin confirmarlas no se sabe cuánto queda de verdad.
        if current.overdueCount > 0, DebtService.activeRule(for: debt, in: rules) != nil {
            return fail("Tienes cuotas vencidas sin confirmar. Confírmalas u omítelas antes de amortizar.")
        }
        guard let principal = principal(current) else { return fail("Escribe cuánto quieres amortizar.") }
        if !paysEverything, principal >= current.remainingPrincipal {
            return fail("Es todo lo que te queda por pagar o más. Elige «Toda la deuda».")
        }
        guard let fee else { return fail("Escribe la comisión o elige «Sin comisión».") }
        guard let interest = interest(current) else { return fail("Revisa los intereses.") }
        guard let account, account.isActive else { return fail("Elige la cuenta de la que sale el dinero.") }

        do {
            try DebtService.repayEarly(
                debt,
                principal: principal,
                cost: fee(principal) + interest,
                lowersInstallment: lowersInstallment && !paysEverything,
                on: date,
                account: account,
                category: category,
                currencyCode: appCurrencyCode,
                in: modelContext
            )
            HapticFeedback.success()
            dismiss()
        } catch {
            fail("No se pudo guardar la amortización: \(error.localizedDescription)")
        }
    }

    private func fail(_ message: String) {
        validationMessage = message
    }
}

/// Número con su unidad, alineado a la derecha.
struct DebtNumberField: View {
    let title: String
    @Binding var text: String
    let unit: String

    init(_ title: String, text: Binding<String>, unit: String) {
        self.title = title
        _text = text
        self.unit = unit
    }

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 4) {
                TextField("0,00", text: $text)
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
                    // Deja sitio al título, que si no se corta.
                    .frame(maxWidth: 100)
                    .accessibilityLabel(title)
                Text(unit).foregroundStyle(.secondary)
            }
        }
    }
}
