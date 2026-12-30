//
//  DebtFormView.swift
//  Finance
//

import SwiftUI
import SwiftData

/// Alta, edición y ajuste de una deuda con los datos que muestra el banco.
struct DebtFormView: View {
    private enum PaymentChoice: Hashable {
        case create
        case none
        case rule(UUID)
    }

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @AppStorage(AppCurrency.storageKey) private var appCurrencyCode = AppCurrency.fallbackCode

    @Query(sort: \BankAccount.name) private var accounts: [BankAccount]
    @Query(sort: \MovementCategory.name) private var categories: [MovementCategory]
    @Query private var rules: [RecurringMovement]
    @Query(filter: #Predicate<Movement> { $0.recurringRuleId != nil || $0.debtId != nil })
    private var recurringPayments: [Movement]

    let debtToEdit: Debt?

    @State private var name = ""
    @State private var principalText = ""
    @State private var rateText = ""
    @State private var installmentText = ""
    @State private var nextPaymentDate = Date()
    @State private var finalPaymentDate = Calendar.current.date(byAdding: .year, value: 1, to: Date()) ?? Date()
    @State private var initialAmountText = ""
    @State private var totalInstallmentsText = ""
    @State private var equivalentRateText = ""
    @State private var feeText = ""
    @State private var assetValueText = ""
    @State private var notes = ""
    @State private var paymentChoice: PaymentChoice = .create
    @State private var accountID: UUID?
    @State private var categoryID: UUID?

    @State private var hasLoaded = false
    @State private var loadedPrincipalText = ""
    @State private var loadedNextPaymentDate = Date()
    @State private var loadedPaymentChoice: PaymentChoice?
    @State private var validationMessage: String?
    @State private var duplicateRule: RecurringMovement?
    @State private var showingDuplicateRule = false

    init(debtToEdit: Debt? = nil) {
        self.debtToEdit = debtToEdit
    }

    private var calendar: Calendar { RecurringMovementService.recurrenceCalendar }
    private var linkableRules: [RecurringMovement] {
        DebtService.linkableRules(for: debtToEdit, in: rules)
    }
    private var pausedRule: RecurringMovement? {
        debtToEdit.flatMap { DebtService.pausedRule(for: $0, in: rules) }
    }
    private var activeAccounts: [BankAccount] { accounts.filter(\.isActive) }

    var body: some View {
        NavigationStack {
            Form {
                loanSection
                previewSection
                paymentSection
                optionalSection
            }
            .financeGlassListContainer()
            .scrollDismissesKeyboard(.immediately)
            .navigationTitle(debtToEdit == nil ? "Nueva deuda" : "Editar deuda")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancelar") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Guardar") { save(allowingDuplicate: false) }
                        .fontWeight(.semibold)
                }
            }
            .onAppear(perform: loadExistingData)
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
            .alert("Ya tienes un pago igual", isPresented: $showingDuplicateRule, presenting: duplicateRule) { rule in
                Button("Usar «\(rule.concept)»") {
                    paymentChoice = .rule(rule.id)
                    save(allowingDuplicate: true)
                }
                Button("Crear otro") { save(allowingDuplicate: true) }
                Button("Cancelar", role: .cancel) {}
            } message: { rule in
                Text("«\(rule.concept)» ya cobra \(rule.amount.asCurrency(code: appCurrencyCode)) al mes. Si es la cuota de este préstamo, úsalo para no registrarla dos veces.")
            }
        }
    }

    // MARK: - Secciones

    private var loanSection: some View {
        Section {
            LabeledContent("Nombre") {
                TextField("Coche", text: $name)
                    .multilineTextAlignment(.trailing)
            }
            amountField("Pendiente de amortizar", text: $principalText)
            percentField("Interés (TIN)", text: $rateText)
            amountField("Cuota mensual", text: $installmentText)
            DatePicker("Próximo recibo", selection: $nextPaymentDate, displayedComponents: .date)
            DatePicker("Último recibo", selection: $finalPaymentDate, displayedComponents: .date)
        } header: {
            FinanceGlassSectionHeader(title: "Préstamo", systemImage: "doc.text", subtitle: "Cópialo de la app de tu banco")
        } footer: {
            Text("Solo préstamos a tipo fijo con cuotas mensuales. El pendiente debe ser el que queda antes de pagar el próximo recibo.")
        }
        .environment(\.locale, Locale(identifier: "es_ES"))
        .financeGlassFormSection()
    }

    @ViewBuilder
    private var previewSection: some View {
        if let terms = parsedTerms,
           problem(in: terms) == nil,
           let last = previewSchedule(terms).last {
            let schedule = previewSchedule(terms)
            Section {
                LabeledContent("Cuotas pendientes", value: "\(schedule.count)")
                LabeledContent(
                    "Intereses por pagar",
                    value: schedule.reduce(Decimal(0)) { $0 + $1.interest }.asCurrency(code: appCurrencyCode)
                )
                LabeledContent("Última cuota", value: last.amount.asCurrency(code: appCurrencyCode))
            } header: {
                FinanceGlassSectionHeader(title: "Comprobación", systemImage: "checkmark.circle", subtitle: "Compáralo con tu banco")
            } footer: {
                if last.amount > terms.installmentAmount * Decimal(string: "1.1")! {
                    Text("La última cuota es mayor que las demás. Es normal si tu préstamo tiene cuota final; si no, revisa los datos.")
                        .foregroundStyle(.orange)
                } else if last.date < calendar.startOfDay(for: terms.finalPaymentDate) {
                    Text("Con estos datos terminarías antes del último recibo. Revisa la cuota y las fechas.")
                        .foregroundStyle(.orange)
                }
            }
            .financeGlassFormSection()
        }
    }

    private var paymentSection: some View {
        Section {
            Picker("Cuota", selection: $paymentChoice) {
                Text("Crear pago recurrente").tag(PaymentChoice.create)
                ForEach(linkableRules) { rule in
                    Text("\(rule.concept) · \(rule.amount.asCurrency(code: appCurrencyCode))")
                        .tag(PaymentChoice.rule(rule.id))
                }
                Text(pausedRule.map { "\($0.concept) (en pausa)" } ?? "Sin enlazar").tag(PaymentChoice.none)
            }

            if paymentChoice == .create {
                AccountSelectionMenu(accounts: activeAccounts, selectedAccountID: $accountID)
                Picker("Categoría", selection: $categoryID) {
                    Text("Sin categoría").tag(UUID?.none)
                    ForEach(categories) { category in
                        Text(category.name).tag(Optional(category.id))
                    }
                }
            }
        } header: {
            FinanceGlassSectionHeader(title: "Pago", systemImage: "arrow.triangle.2.circlepath")
        } footer: {
            Text(paymentFooter)
        }
        .financeGlassFormSection()
    }

    private var paymentFooter: String {
        switch paymentChoice {
        case .create:
            return "Si ya tienes esta cuota como recurrente, elígela en la lista para no registrarla dos veces."
        case .none where pausedRule != nil:
            return "El recurrente sigue enlazado. Reactívalo en el Calendario para que la deuda siga bajando."
        case .none:
            return "La deuda no bajará al pagar: tendrás que ajustar el pendiente a mano."
        case .rule(let id):
            if let rule = rules.first(where: { $0.id == id }),
               let installment = EditableAmount.parse(installmentText),
               installment > 0, installment != rule.amount {
                return "El recurrente pasará de \(rule.amount.asCurrency(code: appCurrencyCode)) a \(installment.asCurrency(code: appCurrencyCode))."
            }
            return "Al confirmar cada cuota, la deuda bajará sin registrarla dos veces."
        }
    }

    private var optionalSection: some View {
        Section {
            amountField("Importe inicial", text: $initialAmountText)
            LabeledContent("Cuotas totales") {
                TextField("Opcional", text: $totalInstallmentsText)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
            }
            percentField("TAE", text: $equivalentRateText)
            percentField("Comisión por amortizar", text: $feeText)
            amountField("Valor actual del bien", text: $assetValueText)
            TextField("Notas", text: $notes, axis: .vertical)
        } header: {
            FinanceGlassSectionHeader(title: "Opcional", systemImage: "ellipsis.circle")
        } footer: {
            Text("El valor del bien, por ejemplo el coche, se suma a tu patrimonio para compensar la deuda. Actualízalo cuando quieras.")
        }
        .financeGlassFormSection()
    }

    private func amountField(_ title: String, text: Binding<String>) -> some View {
        LabeledContent(title) {
            HStack(spacing: 4) {
                TextField("0,00", text: text)
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
                    .accessibilityLabel(title)
                CurrencySymbolLabel(code: appCurrencyCode, companion: .inline)
            }
        }
    }

    private func percentField(_ title: String, text: Binding<String>) -> some View {
        LabeledContent(title) {
            HStack(spacing: 4) {
                TextField("0,00", text: text)
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
                    .accessibilityLabel(title)
                Text("%").foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Datos

    private var parsedTerms: DebtCalculator.Terms? {
        guard let principal = EditableAmount.parse(principalText), principal > 0,
              let rate = DebtRateText.parse(rateText),
              let installment = EditableAmount.parse(installmentText), installment > 0 else { return nil }
        return DebtCalculator.Terms(
            outstandingPrincipal: principal,
            annualRate: rate,
            installmentAmount: installment,
            nextPaymentDate: calendar.startOfDay(for: nextPaymentDate),
            finalPaymentDate: calendar.startOfDay(for: finalPaymentDate)
        )
    }

    private func previewSchedule(_ terms: DebtCalculator.Terms) -> [DebtCalculator.Installment] {
        DebtCalculator.schedule(
            principal: terms.outstandingPrincipal,
            annualRate: terms.annualRate,
            installmentAmount: terms.installmentAmount,
            dates: DebtCalculator.paymentDates(
                from: terms.nextPaymentDate, through: terms.finalPaymentDate, calendar: calendar
            )
        )
    }

    private func problem(in terms: DebtCalculator.Terms) -> String? {
        if terms.finalPaymentDate < terms.nextPaymentDate {
            return "El último recibo no puede ser anterior al próximo."
        }
        let interest = DebtCalculator.monthlyInterest(on: terms.outstandingPrincipal, annualRate: terms.annualRate)
        if terms.installmentAmount < interest {
            return "La cuota no cubre los intereses del mes (\(interest.asCurrency(code: appCurrencyCode))). Revisa el TIN y la cuota."
        }
        return nil
    }

    private func loadExistingData() {
        guard !hasLoaded else { return }
        hasLoaded = true
        guard let debt = debtToEdit else { return }

        let summary = DebtService.summary(of: debt, rules: rules, movements: recurringPayments)
        let lastPaid = DebtService.payments(of: debt, in: recurringPayments)
            .map { $0.recurringScheduledAt ?? $0.occurredAt }
            .max() ?? .distantPast
        name = debt.name
        principalText = summary.remainingPrincipal.asEditableAmount()
        rateText = DebtRateText.format(debt.annualRate)
        installmentText = DebtService.currentInstallment(of: debt, rules: rules).asEditableAmount()
        // Tras la última cuota pagada, para que un ajuste no vuelva a contarla.
        nextPaymentDate = summary.schedule.first { $0.date > lastPaid }?.date ?? debt.nextPaymentDate
        finalPaymentDate = debt.finalPaymentDate
        initialAmountText = debt.initialAmount?.asEditableAmount() ?? ""
        totalInstallmentsText = debt.totalInstallments.map(String.init) ?? ""
        equivalentRateText = debt.annualEquivalentRate.map(DebtRateText.format) ?? ""
        feeText = debt.earlyRepaymentFeeRate.map(DebtRateText.format) ?? ""
        assetValueText = debt.assetValue?.asEditableAmount() ?? ""
        notes = debt.notes
        paymentChoice = DebtService.activeRule(for: debt, in: rules).map { .rule($0.id) } ?? .none
        loadedPrincipalText = principalText
        loadedNextPaymentDate = nextPaymentDate
        loadedPaymentChoice = paymentChoice
    }

    // MARK: - Guardar

    private func save(allowingDuplicate: Bool) {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { return fail("Escribe un nombre para la deuda.") }

        let isUnchangedPaidDebt = debtToEdit != nil
            && principalText == loadedPrincipalText
            && EditableAmount.parse(principalText) == 0
        if isUnchangedPaidDebt { return savePaidDebt(named: trimmedName) }

        guard let terms = parsedTerms else {
            return fail("Introduce el pendiente, el TIN (entre 0 y 100) y la cuota mensual.")
        }
        if let problem = problem(in: terms) { return fail(problem) }

        guard let initialAmount = optionalAmount(initialAmountText),
              let assetValue = optionalAmount(assetValueText),
              let equivalentRate = optionalRate(equivalentRateText),
              let fee = optionalRate(feeText) else {
            return fail("Revisa los importes y porcentajes opcionales, o déjalos vacíos.")
        }
        if let initial = initialAmount.value, initial < terms.outstandingPrincipal {
            return fail("El importe inicial no puede ser menor que el pendiente.")
        }
        let pendingCount = previewSchedule(terms).count
        let totalText = totalInstallmentsText.trimmingCharacters(in: .whitespaces)
        let totalInstallments = Int(totalText)
        if !totalText.isEmpty, (totalInstallments ?? 0) < pendingCount {
            return fail("Las cuotas totales no pueden ser menos que las \(pendingCount) pendientes.")
        }

        let account = activeAccounts.first { $0.id == accountID }
        if paymentChoice == .create {
            if !allowingDuplicate,
               let existing = linkableRules.first(where: { $0.amount == terms.installmentAmount }) {
                duplicateRule = existing
                showingDuplicateRule = true
                return
            }
            guard account != nil else { return fail("Elige la cuenta en la que se cobra la cuota.") }
        }

        let debt: Debt
        if let debtToEdit {
            debt = debtToEdit
            // Solo se cambia el punto de partida si el usuario ha introducido otro dato del banco.
            if principalText != loadedPrincipalText || nextPaymentDate != loadedNextPaymentDate {
                if debt.initialAmount == nil, initialAmount.value == nil,
                   debt.outstandingPrincipal > terms.outstandingPrincipal {
                    debt.initialAmount = debt.outstandingPrincipal
                } else {
                    debt.initialAmount = initialAmount.value
                }
                debt.outstandingPrincipal = terms.outstandingPrincipal
                debt.nextPaymentDate = terms.nextPaymentDate
            } else {
                debt.initialAmount = initialAmount.value
            }
            debt.name = trimmedName
            debt.finalPaymentDate = terms.finalPaymentDate
            debt.annualRate = terms.annualRate
            debt.installmentAmount = terms.installmentAmount
        } else {
            debt = Debt(
                name: trimmedName,
                outstandingPrincipal: terms.outstandingPrincipal,
                nextPaymentDate: terms.nextPaymentDate,
                finalPaymentDate: terms.finalPaymentDate,
                annualRate: terms.annualRate,
                installmentAmount: terms.installmentAmount,
                initialAmount: initialAmount.value
            )
            modelContext.insert(debt)
        }
        debt.totalInstallments = totalInstallments
        debt.annualEquivalentRate = equivalentRate.value
        debt.earlyRepaymentFeeRate = fee.value
        debt.assetValue = assetValue.value
        debt.notes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        debt.updatedAt = Date()

        applyPaymentChoice(to: debt, account: account)
        commit()
    }

    private func applyPaymentChoice(to debt: Debt, account: BankAccount?) {
        switch paymentChoice {
        case .none:
            // Sin cambios no se toca: el recurrente puede estar solo en pausa.
            guard loadedPaymentChoice != PaymentChoice.none else { return }
            DebtService.unlink(debt, rules: rules)
        case .create:
            guard let account else { return }
            DebtService.unlink(debt, rules: rules)
            modelContext.insert(DebtService.makeRule(
                for: debt,
                account: account,
                category: categories.first { $0.id == categoryID }
            ))
        case .rule(let id):
            guard let rule = rules.first(where: { $0.id == id }) else { return }
            DebtService.link(debt, to: rule, rules: rules, movements: recurringPayments)
            if rule.amount != debt.installmentAmount {
                rule.amount = debt.installmentAmount
                rule.updatedAt = Date()
            }
            if let end = rule.endDate, end != debt.finalPaymentDate {
                rule.endDate = debt.finalPaymentDate
                rule.updatedAt = Date()
            }
        }
    }

    /// Una deuda ya liquidada solo admite cambios descriptivos.
    private func savePaidDebt(named trimmedName: String) {
        guard let debt = debtToEdit, let assetValue = optionalAmount(assetValueText) else {
            return fail("Revisa el valor del bien, o déjalo vacío.")
        }
        debt.name = trimmedName
        debt.assetValue = assetValue.value
        debt.notes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        debt.updatedAt = Date()
        commit()
    }

    private func commit() {
        do {
            try modelContext.save()
            HapticFeedback.success()
            dismiss()
        } catch {
            modelContext.rollback()
            fail("No se pudo guardar la deuda: \(error.localizedDescription)")
        }
    }

    private func fail(_ message: String) {
        validationMessage = message
    }

    /// Distingue un campo vacío, que es válido, de un texto que no se puede leer.
    private struct OptionalValue { let value: Decimal? }

    private func optionalAmount(_ text: String) -> OptionalValue? {
        if text.trimmingCharacters(in: .whitespaces).isEmpty { return OptionalValue(value: nil) }
        guard let amount = EditableAmount.parse(text), amount >= 0 else { return nil }
        return OptionalValue(value: amount == 0 ? nil : amount)
    }

    private func optionalRate(_ text: String) -> OptionalValue? {
        if text.trimmingCharacters(in: .whitespaces).isEmpty { return OptionalValue(value: nil) }
        return DebtRateText.parse(text).map { OptionalValue(value: $0) }
    }
}
