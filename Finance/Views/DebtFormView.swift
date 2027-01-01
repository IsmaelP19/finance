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

    @Query(sort: [SortDescriptor(\BankAccount.name)]) private var accounts: [BankAccount]
    @Query(sort: [SortDescriptor(\MovementCategory.name)]) private var categories: [MovementCategory]
    @Query private var rules: [RecurringMovement]
    @Query(filter: #Predicate<Movement> { $0.recurringRuleId != nil || $0.debtId != nil })
    private var recurringPayments: [Movement]

    let debtToEdit: Debt?

    @State private var name = ""
    @State private var principalText = ""
    @State private var rateText = ""
    @State private var installmentText = ""
    @State private var firstPaymentDate: Date?
    @State private var nextPaymentDate: Date?
    @State private var finalPaymentDate: Date?
    @State private var initialAmountText = ""
    @State private var equivalentRateText = ""
    @State private var feeText = ""
    @State private var assetValueText = ""
    @State private var notes = ""
    @State private var paymentChoice: PaymentChoice = .create
    @State private var accountID: UUID?
    @State private var categoryID: UUID?

    @State private var showingMoreData = false
    @State private var showingAccountPicker = false
    @State private var showingCategoryPicker = false
    @State private var showingNewCategory = false

    @State private var hasLoaded = false
    /// Lo que queda por pagar lo calcula la app: no se pide, solo se puede corregir.
    @State private var calculatesPrincipal = true
    @State private var loadedPrincipalText = ""
    @State private var loadedNextPaymentDate: Date?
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
    private var selectedAccount: BankAccount? { activeAccounts.first { $0.id == accountID } }
    private var selectedCategory: MovementCategory? { categories.first { $0.id == categoryID } }
    /// Un recurrente que ya cobra este importe: casi seguro es la misma cuota.
    private var matchingRule: RecurringMovement? {
        guard let installment = EditableAmount.parse(installmentText), installment > 0 else { return nil }
        return linkableRules.first { $0.amount == installment }
    }

    var body: some View {
        NavigationStack {
            Form {
                debtSection
                installmentSection
                interestSection
                paymentSection
                resultSection
                moreDataSection
            }
            .environment(\.locale, Locale(identifier: "es_ES"))
            .financeFormContainer()
            .scrollDismissesKeyboard(.immediately)
            .navigationTitle(debtToEdit == nil ? "Nueva deuda" : "Editar deuda")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    FinanceCancelButton { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    FinanceConfirmButton("Guardar deuda") { save(allowingDuplicate: false) }
                }
            }
            .onAppear(perform: loadExistingData)
            .sheet(isPresented: $showingAccountPicker) {
                MovementAccountPickerSheet(
                    selection: Binding(get: { selectedAccount }, set: { accountID = $0?.id }),
                    navigationTitle: "Cuenta"
                )
            }
            .sheet(isPresented: $showingCategoryPicker) {
                MovementCategoryPickerSheet(
                    selection: Binding(get: { selectedCategory }, set: { categoryID = $0?.id })
                ) {
                    showingNewCategory = true
                }
            }
            .sheet(isPresented: $showingNewCategory) {
                CategoryEditorSheet(onSaved: { categoryID = $0.id })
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

    private var debtSection: some View {
        Section {
            LabeledContent("Nombre") {
                TextField("Coche, casa…", text: $name)
                    .multilineTextAlignment(.trailing)
            }
            if !calculatesPrincipal {
                amountField("Te queda por pagar", text: $principalText)
            }
        } header: {
            FinanceGlassSectionHeader(title: "¿Qué estás pagando?")
        } footer: {
            if !calculatesPrincipal {
                Text("Sin contar los intereses. En tu banco aparece como «capital pendiente» o «pendiente de amortizar».")
            }
        }
        .financeGlassFormSection()
    }

    private var installmentSection: some View {
        Section {
            amountField("Cuota", text: $installmentText)
            if calculatesPrincipal {
                dateRow("Primer pago", date: $firstPaymentDate, suggestion: Date())
            } else {
                dateRow("Próximo pago", date: $nextPaymentDate, suggestion: Date())
            }
            dateRow(
                "Último pago",
                date: $finalPaymentDate,
                suggestion: calendar.date(byAdding: .year, value: 1, to: max(firstPaymentDate ?? Date(), Date())) ?? Date()
            )
        } header: {
            FinanceGlassSectionHeader(title: "¿Cuánto pagas al mes?")
        }
        .financeGlassFormSection()
    }

    private var interestSection: some View {
        Section {
            percentField("Interés (TIN)", text: $rateText)
        } header: {
            FinanceGlassSectionHeader(title: "¿Qué interés tiene?")
        } footer: {
            Text("Búscalo en tu banco como «TIN»; no es la TAE. Tiene que ser fijo. Si no pagas intereses, escribe 0.")
        }
        .financeGlassFormSection()
    }

    @ViewBuilder
    private var resultSection: some View {
        if let terms = parsedTerms {
            let preview = preview(of: terms)
            if let problem = problem(in: terms) {
                Section {
                    Label(problem, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
                .financeGlassFormSection()
            } else if let last = preview.schedule.last {
                let schedule = preview.schedule
                Section {
                    if EditableAmount.parse(initialAmountText) == nil, let initial = terms.initialAmount {
                        amountRow("Pediste, más o menos", initial)
                    }
                    amountRow("Te queda, sin intereses", preview.principal)
                    if schedule.contains(where: { $0.interest > 0 }) {
                        amountRow("Te queda, con intereses", schedule.reduce(0) { $0 + $1.amount })
                    }
                    Text(resultText(schedule: schedule, last: last, terms: terms))
                } header: {
                    FinanceGlassSectionHeader(title: "Comprueba que cuadra")
                } footer: {
                    if seemsToIncludeInterest(terms, last: last) {
                        Text("Lo que has puesto como pendiente parece incluir los intereses. Déjalo vacío y se calcula solo.")
                            .foregroundStyle(.orange)
                    } else if last.amount > terms.installmentAmount * Decimal(string: "1.1")! {
                        Text("La última cuota es mayor que las demás. Es normal si tu préstamo tiene cuota final; si no, revisa los datos.")
                            .foregroundStyle(.orange)
                    } else if last.date < calendar.startOfDay(for: terms.finalPaymentDate) {
                        Text("Con estos datos terminarías antes del último pago. Revisa la cuota y las fechas.")
                            .foregroundStyle(.orange)
                    } else if calculatesPrincipal, principalText.isEmpty, schedule.count < terms.totalInstallments ?? 0 {
                        Text("Cuenta como pagadas las cuotas anteriores. Si adelantaste dinero o no te cuadra, abre «Añadir más datos» y pon lo que te queda según el banco.")
                    }
                }
                .financeGlassFormSection()
            }
        }
    }

    /// El banco a veces da la suma de las cuotas que faltan en lugar del capital.
    private func seemsToIncludeInterest(_ terms: DebtCalculator.Terms, last: DebtCalculator.Installment) -> Bool {
        guard !principalText.isEmpty, last.amount > terms.installmentAmount * Decimal(string: "1.1")! else { return false }
        let pending = DebtCalculator.paymentDates(
            from: terms.nextPaymentDate, through: terms.finalPaymentDate, calendar: calendar
        ).count
        let total = terms.installmentAmount * Decimal(pending)
        return abs(terms.outstandingPrincipal - total) < terms.installmentAmount / 2
    }

    private func amountRow(_ title: String, _ amount: Decimal) -> some View {
        FinanceValueRow(title, value: amount.asCurrency(code: appCurrencyCode))
    }

    private func resultText(
        schedule: [DebtCalculator.Installment],
        last: DebtCalculator.Installment,
        terms: DebtCalculator.Terms
    ) -> String {
        let month = last.date.formatted(
            .dateTime.month(.wide).year().locale(Locale(identifier: "es_ES"))
        )
        let interest = schedule.reduce(Decimal(0)) { $0 + $1.interest }
        let count = schedule.count == 1 ? "Te queda 1 cuota" : "Te quedan \(schedule.count) cuotas"
        var text = "\(count) y terminas en \(month)."
        text += interest > 0
            ? " Pagarás \(interest.asCurrency(code: appCurrencyCode)) de intereses."
            : " No pagarás intereses."
        if schedule.count > 1, last.amount != terms.installmentAmount {
            text += " La última cuota será de \(last.amount.asCurrency(code: appCurrencyCode))."
        }
        return text
    }

    private var paymentSection: some View {
        Section {
            if paymentChoice == .create, let matchingRule {
                Button("Usar «\(matchingRule.concept)», que ya cobra este importe") {
                    paymentChoice = .rule(matchingRule.id)
                }
            }

            Picker("Pago mensual", selection: $paymentChoice) {
                Text("Crear uno nuevo").tag(PaymentChoice.create)
                ForEach(linkableRules) { rule in
                    Text("\(rule.concept) · \(rule.amount.asCurrency(code: appCurrencyCode))")
                        .tag(PaymentChoice.rule(rule.id))
                }
                Text(pausedRule.map { "\($0.concept) (en pausa)" } ?? "Lo llevo a mano").tag(PaymentChoice.none)
            }
            .pickerStyle(.navigationLink)

            if paymentChoice == .create {
                FinanceSelectionRow(
                    "Cuenta",
                    value: selectedAccount?.name,
                    detail: selectedAccount?.bankDisplayName
                ) {
                    showingAccountPicker = true
                }
                FinanceSelectionRow("Categoría", value: selectedCategory?.name) {
                    showingCategoryPicker = true
                }
            }
        } header: {
            FinanceGlassSectionHeader(title: "¿Cómo se paga?")
        } footer: {
            Text(paymentFooter)
        }
        .financeGlassFormSection()
    }

    private var paymentFooter: String {
        switch paymentChoice {
        case .create:
            return "Aparecerá cada mes como pago recurrente. Al confirmarlo, la deuda bajará sola."
        case .none where pausedRule != nil:
            return "El recurrente sigue enlazado. Reactívalo en el Calendario para que la deuda siga bajando."
        case .none:
            return "La deuda no bajará sola: tendrás que cambiar a mano lo que te queda por pagar."
        case .rule(let id):
            if let rule = rules.first(where: { $0.id == id }),
               let installment = EditableAmount.parse(installmentText),
               installment > 0, installment != rule.amount {
                return "El recurrente pasará de \(rule.amount.asCurrency(code: appCurrencyCode)) a \(installment.asCurrency(code: appCurrencyCode))."
            }
            return "Al confirmar cada cuota, la deuda bajará sin registrarla dos veces."
        }
    }

    private var moreDataSection: some View {
        Section {
            DisclosureGroup("Añadir más datos", isExpanded: $showingMoreData) {
                if calculatesPrincipal {
                    amountField("Te queda según el banco", text: $principalText)
                } else {
                    dateRow("Primer pago", date: $firstPaymentDate, suggestion: Date())
                }
                amountField("Importe que pediste", text: $initialAmountText)
                percentField("TAE", text: $equivalentRateText)
                percentField("Comisión por adelantar", text: $feeText)
                amountField("Valor de lo comprado", text: $assetValueText)
                TextField("Notas", text: $notes, axis: .vertical)
            }
        } footer: {
            if showingMoreData {
                Text(calculatesPrincipal
                    ? "Lo que te queda va sin intereses; en tu banco es el «capital pendiente». Pon el importe que pediste si la última cuota es más alta que las demás. Lo que vale hoy lo comprado se suma a tu patrimonio."
                    : "Lo que vale hoy lo comprado, por ejemplo, el coche, se suma a tu patrimonio para compensar la deuda.")
            }
        }
        .financeGlassFormSection()
    }

    @ViewBuilder
    private func dateRow(_ title: String, date: Binding<Date?>, suggestion: Date) -> some View {
        if let value = date.wrappedValue {
            DatePicker(
                title,
                selection: Binding(get: { value }, set: { date.wrappedValue = $0 }),
                displayedComponents: .date
            )
        } else {
            FinanceSelectionRow(title, value: nil) {
                date.wrappedValue = suggestion
            }
        }
    }

    private func amountField(_ title: String, text: Binding<String>) -> some View {
        LabeledContent(title) {
            HStack(spacing: 4) {
                TextField("0,00", text: text)
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
                    // Deja sitio al título, que si no se corta.
                    .frame(maxWidth: 100)
                    .accessibilityLabel(title)
                Text(AppCurrency.symbol(for: appCurrencyCode)).foregroundStyle(.secondary)
            }
        }
    }

    private func percentField(_ title: String, text: Binding<String>) -> some View {
        LabeledContent(title) {
            HStack(spacing: 4) {
                TextField("0,00", text: text)
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: 100)
                    .accessibilityLabel(title)
                Text("%").foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Datos

    private var parsedTerms: DebtCalculator.Terms? {
        guard let next = effectiveNextPaymentDate,
              let principal = optionalAmount(principalText),
              principal.value != nil || principalText.isEmpty else { return nil }
        return terms(next: next, principal: principal.value)
    }

    private func terms(next: Date, principal: Decimal?) -> DebtCalculator.Terms? {
        guard let rate = DebtRateText.parse(rateText),
              let installment = EditableAmount.parse(installmentText), installment > 0,
              let final = finalPaymentDate.map({ calendar.startOfDay(for: $0) }),
              let initial = optionalAmount(initialAmountText) else { return nil }

        if let firstPaymentDate {
            return DebtCalculator.completedTerms(
                installmentAmount: installment,
                annualRate: rate,
                firstPaymentDate: calendar.startOfDay(for: firstPaymentDate),
                nextPaymentDate: next,
                finalPaymentDate: final,
                initialAmount: initial.value,
                outstandingPrincipal: principal,
                calendar: calendar
            )
        }
        guard let outstanding = principal, outstanding > 0 else { return nil }
        return DebtCalculator.Terms(
            outstandingPrincipal: outstanding,
            annualRate: rate,
            installmentAmount: installment,
            nextPaymentDate: next,
            finalPaymentDate: final,
            initialAmount: initial.value
        )
    }

    /// Al añadir, la primera cuota que no ha vencido. Al editar, la que ya servía de partida,
    /// para que las cuotas confirmadas sigan contando.
    private var effectiveNextPaymentDate: Date? {
        if let debtToEdit, calculatesPrincipal, principalText.isEmpty {
            return calendar.startOfDay(for: debtToEdit.nextPaymentDate)
        }
        if debtToEdit != nil {
            return nextPaymentDate.map { calendar.startOfDay(for: $0) }
        }
        guard let firstPaymentDate, let finalPaymentDate else { return nil }
        let today = calendar.startOfDay(for: Date())
        return DebtCalculator.paymentDates(from: firstPaymentDate, through: finalPaymentDate, calendar: calendar)
            .first { $0 >= today }
    }

    /// Lo que queda hoy. Al editar una deuda calculada se descuentan las cuotas ya confirmadas.
    private func preview(of terms: DebtCalculator.Terms) -> (principal: Decimal, schedule: [DebtCalculator.Installment]) {
        guard let debtToEdit, calculatesPrincipal, principalText.isEmpty else {
            return (terms.outstandingPrincipal, previewSchedule(terms))
        }
        let summary = DebtCalculator.summary(
            terms: terms,
            payments: DebtService.confirmedPayments(of: debtToEdit, in: recurringPayments),
            now: Date(),
            calendar: calendar
        )
        return (summary.remainingPrincipal, summary.schedule)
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
        if terms.outstandingPrincipal <= 0 {
            return "Con estos datos ya estaría pagada. Revisa el importe que pediste, la cuota y las fechas."
        }
        if terms.finalPaymentDate < terms.nextPaymentDate {
            return "El último pago no puede ser anterior al próximo."
        }
        let interest = DebtCalculator.monthlyInterest(on: terms.outstandingPrincipal, annualRate: terms.annualRate)
        if terms.installmentAmount < interest {
            return "La cuota no cubre los intereses del mes (\(interest.asCurrency(code: appCurrencyCode))). Revisa el interés y la cuota."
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
        loadAmounts(of: debt, summary: summary)
        rateText = DebtRateText.format(debt.annualRate)
        installmentText = DebtService.currentInstallment(of: debt, rules: rules).asEditableAmount()
        // Tras la última cuota pagada, para que un ajuste no vuelva a contarla.
        nextPaymentDate = summary.schedule.first { $0.date > lastPaid }?.date ?? debt.nextPaymentDate
        finalPaymentDate = debt.finalPaymentDate
        equivalentRateText = debt.annualEquivalentRate.map { DebtRateText.format($0) } ?? ""
        feeText = debt.earlyRepaymentFeeRate.map { DebtRateText.format($0) } ?? ""
        assetValueText = debt.assetValue?.asEditableAmount() ?? ""
        notes = debt.notes
        paymentChoice = DebtService.activeRule(for: debt, in: rules).map { .rule($0.id) } ?? .none
        loadedPrincipalText = principalText
        loadedNextPaymentDate = nextPaymentDate
        loadedPaymentChoice = paymentChoice
        showingMoreData = [initialAmountText, equivalentRateText, feeText, assetValueText, notes]
            .contains { !$0.isEmpty }
    }

    /// Lo que calculó la app se deja vacío para que se recalcule si cambia la cuota o el interés.
    private func loadAmounts(of debt: Debt, summary: DebtCalculator.Summary) {
        calculatesPrincipal = false
        principalText = summary.remainingPrincipal.asEditableAmount()
        initialAmountText = debt.initialAmount?.asEditableAmount() ?? ""
        guard let total = debt.totalInstallments, total > 0,
              let first = calendar.date(byAdding: .month, value: 1 - total, to: debt.finalPaymentDate) else { return }
        firstPaymentDate = first

        func completed(initial: Decimal?, outstanding: Decimal?) -> DebtCalculator.Terms? {
            DebtCalculator.completedTerms(
                installmentAmount: debt.installmentAmount, annualRate: debt.annualRate,
                firstPaymentDate: first, nextPaymentDate: debt.nextPaymentDate,
                finalPaymentDate: debt.finalPaymentDate,
                initialAmount: initial, outstandingPrincipal: outstanding, calendar: calendar
            )
        }
        let keepsInstallment = DebtService.currentInstallment(of: debt, rules: rules) == debt.installmentAmount
        if keepsInstallment, !summary.isPaidOff,
           completed(initial: debt.initialAmount, outstanding: nil)?.outstandingPrincipal == debt.outstandingPrincipal {
            calculatesPrincipal = true
            principalText = ""
        }
        let calculatedInitial = completed(
            initial: nil, outstanding: calculatesPrincipal ? nil : debt.outstandingPrincipal
        )?.initialAmount
        if calculatedInitial == debt.initialAmount { initialAmountText = "" }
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
            return fail(missingDataMessage)
        }
        if let problem = problem(in: terms) { return fail(problem) }

        guard let assetValue = optionalAmount(assetValueText),
              let equivalentRate = optionalRate(equivalentRateText),
              let fee = optionalRate(feeText) else {
            return fail("Revisa los importes y porcentajes opcionales, o déjalos vacíos.")
        }
        if let initial = terms.initialAmount, initial < terms.outstandingPrincipal {
            return fail("El importe que pediste no puede ser menor que lo que te queda por pagar.")
        }

        let account = activeAccounts.first { $0.id == accountID }
        if paymentChoice == .create {
            if !allowingDuplicate,
               let existing = linkableRules.first(where: { $0.amount == terms.installmentAmount }) {
                duplicateRule = existing
                showingDuplicateRule = true
                return
            }
            guard account != nil else { return fail("Elige la cuenta de la que sale la cuota.") }
        }

        let debt: Debt
        if let debtToEdit {
            debt = debtToEdit
            // Solo se cambia el punto de partida si el usuario ha introducido otro dato del banco.
            if principalText.isEmpty || principalText != loadedPrincipalText || nextPaymentDate != loadedNextPaymentDate {
                if debt.initialAmount == nil, terms.initialAmount == nil,
                   debt.outstandingPrincipal > terms.outstandingPrincipal {
                    debt.initialAmount = debt.outstandingPrincipal
                } else {
                    debt.initialAmount = terms.initialAmount
                }
                debt.outstandingPrincipal = terms.outstandingPrincipal
                debt.nextPaymentDate = terms.nextPaymentDate
            } else {
                // Se calcula desde el mismo punto de partida, no desde lo que queda hoy.
                debt.initialAmount = self.terms(
                    next: debt.nextPaymentDate, principal: debt.outstandingPrincipal
                )?.initialAmount ?? terms.initialAmount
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
                initialAmount: terms.initialAmount
            )
            modelContext.insert(debt)
        }
        debt.totalInstallments = terms.totalInstallments
        debt.annualEquivalentRate = equivalentRate.value
        debt.earlyRepaymentFeeRate = fee.value
        debt.assetValue = assetValue.value
        debt.notes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        debt.updatedAt = Date()

        applyPaymentChoice(to: debt, account: account)
        commit()
    }

    private var missingDataMessage: String {
        if !principalText.isEmpty, (EditableAmount.parse(principalText) ?? 0) <= 0 {
            return "Lo que te queda por pagar tiene que ser mayor que 0. Si lo dejas vacío, se calcula."
        }
        if optionalAmount(initialAmountText) == nil {
            return "Revisa el importe que pediste, o déjalo vacío."
        }
        if (EditableAmount.parse(installmentText) ?? 0) <= 0 { return "Escribe cuánto pagas al mes." }
        if calculatesPrincipal, firstPaymentDate == nil { return "Elige la fecha del primer pago." }
        if !calculatesPrincipal, nextPaymentDate == nil { return "Elige la fecha del próximo pago." }
        guard let finalPaymentDate else { return "Elige la fecha del último pago." }
        if principalText.isEmpty, firstPaymentDate == nil {
            return "Escribe cuánto te queda por pagar o, en «Añadir más datos», la fecha del primer pago."
        }
        guard DebtRateText.parse(rateText) != nil else {
            return "Escribe el interés (TIN), entre 0 y 100. Si no pagas intereses, pon 0."
        }
        if let firstPaymentDate, finalPaymentDate < firstPaymentDate {
            return "El último pago no puede ser anterior al primero."
        }
        return debtToEdit == nil
            ? "El último pago ya ha pasado: esta deuda estaría terminada."
            : "El próximo pago tiene que estar entre el primero y el último."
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
            return fail("Revisa lo que vale hoy lo comprado, o déjalo vacío.")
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
