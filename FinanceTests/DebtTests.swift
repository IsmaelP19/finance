//
//  DebtTests.swift
//  FinanceTests
//

import Foundation
import SwiftData
import Testing
@testable import Finance

/// Préstamo inventado: 10.000 € al 6 % en 48 cuotas de 234,85 €.
@MainActor
struct DebtTests {
    private let calendar = RecurringMovementService.recurrenceCalendar

    // MARK: - Cálculo

    @Test func scheduleSplitsInterestAndSettlesTheRestInTheLastInstallment() throws {
        let summary = summarize(payments: [])

        #expect(summary.schedule.count == 48)
        let first = try #require(summary.nextInstallment)
        #expect(first.interest == 50)
        #expect(first.principal == decimal("184.85"))
        #expect(first.remainingPrincipal == decimal("9815.15"))
        let last = try #require(summary.lastInstallment)
        #expect(last.date == day(2030, 12, 5))
        #expect(last.remainingPrincipal == 0)
        // La suma pagada siempre es el capital más los intereses.
        #expect(summary.schedule.reduce(Decimal(0)) { $0 + $1.principal } == 10_000)
        #expect(summary.remainingInterest == decimal("1272.82"))
        #expect(last.amount == decimal("234.87"))
    }

    @Test func confirmedPaymentsReduceTheDebtAndTheirOrderDoesNotMatter() {
        let january = payment(2027, 1, "234.85")
        let february = payment(2027, 2, "234.85")
        let summary = summarize(payments: [february, january])

        #expect(summary == summarize(payments: [january, february]))
        #expect(summary.remainingPrincipal == decimal("9629.38"))
        #expect(summary.schedule.count == 46)
        #expect(summary.nextInstallment?.date == day(2027, 3, 5))
        #expect(summary.paidInstallments == 14)
    }

    @Test func paymentsAlreadyIncludedByTheBankAreIgnored() {
        let summary = summarize(payments: [payment(2026, 12, "234.85")])
        #expect(summary.remainingPrincipal == 10_000)
    }

    @Test func secondPaymentInTheSameMonthReducesOnlyPrincipal() {
        let summary = summarize(payments: [payment(2027, 1, "234.85"), payment(2027, 1, "1000")])
        #expect(summary.remainingPrincipal == decimal("8815.15"))
    }

    @Test func overduePaymentsStayPending() {
        let summary = summarize(payments: [], now: day(2027, 2, 20))
        #expect(summary.overdueCount == 2)
        #expect(summary.remainingPrincipal == 10_000)
    }

    @Test func payingEveryInstallmentLeavesNoRoundingRemainder() {
        let dates = DebtCalculator.paymentDates(
            from: day(2027, 1, 5), through: day(2030, 12, 5), calendar: calendar
        )
        let summary = summarize(payments: dates.map { .init(scheduledDate: $0, amount: decimal("234.85")) })
        #expect(summary.isPaidOff)
        #expect(summary.progress == 1)
        #expect(summary.paidInstallments == 60)
        #expect(summary.schedule.isEmpty)
    }

    @Test func lowInstallmentsProduceABalloonPayment() {
        let schedule = DebtCalculator.schedule(
            principal: 10_000, annualRate: 6, installmentAmount: 100,
            dates: DebtCalculator.paymentDates(
                from: day(2027, 1, 5), through: day(2027, 12, 5), calendar: calendar
            )
        )
        #expect(schedule.count == 12)
        #expect(schedule.last?.amount == decimal("9483.21"))
        #expect(schedule.last?.remainingPrincipal == 0)
    }

    @Test func interestFreeLoanHasNoInterest() {
        let schedule = DebtCalculator.schedule(
            principal: 300, annualRate: 0, installmentAmount: 100,
            dates: DebtCalculator.paymentDates(
                from: day(2027, 1, 5), through: day(2027, 6, 5), calendar: calendar
            )
        )
        #expect(schedule.map(\.amount) == [100, 100, 100])
        #expect(schedule.allSatisfy { $0.interest == 0 })
    }

    @Test func evolutionJoinsTheEstimatedPastTheConfirmedPaymentsAndTheSchedule() throws {
        let evolution = evolve(payments: [payment(2027, 1, "234.85")])

        // 60 cuotas, 48 por pagar: empieza 13 meses antes de la próxima.
        #expect(evolution.paid.first == .init(date: day(2025, 12, 5), balance: 12_000))
        #expect(evolution.estimatedUntil == day(2026, 12, 5))
        #expect(evolution.paid.count == 14)
        #expect(evolution.paid[12] == .init(date: day(2026, 12, 5), balance: 10_000))
        #expect(evolution.paid.last == .init(date: day(2027, 1, 5), balance: decimal("9815.15")))
        #expect(evolution.pending.first == evolution.paid.last)
        #expect(evolution.pending.count == 48)
        #expect(evolution.pending.last == .init(date: day(2030, 12, 5), balance: 0))
        let all = evolution.paid + evolution.pending.dropFirst()
        #expect(zip(all, all.dropFirst()).allSatisfy { $0.date < $1.date && $0.balance > $1.balance })
    }

    @Test func installmentDatesAndInterestAreEnoughToKnowTheLoan() throws {
        // 10.000 € al 6 % en 48 cuotas son 234,85 €; con la cuota redondeada sale casi lo mismo.
        let terms = try #require(complete(next: day(2027, 1, 5)))
        #expect(abs((terms.initialAmount ?? 0) - 10_000) < 1)
        #expect(terms.outstandingPrincipal == terms.initialAmount)
        #expect(terms.totalInstallments == 48)

        // Un año después quedan 36 cuotas y la última sale igual que las demás.
        let later = try #require(complete(next: day(2028, 1, 5)))
        #expect(later.initialAmount == terms.initialAmount)
        let schedule = DebtCalculator.schedule(
            principal: later.outstandingPrincipal, annualRate: 6, installmentAmount: later.installmentAmount,
            dates: DebtCalculator.paymentDates(from: later.nextPaymentDate, through: later.finalPaymentDate, calendar: calendar)
        )
        #expect(schedule.count == 36)
        #expect(abs((schedule.last?.amount ?? 0) - later.installmentAmount) < 1)
    }

    @Test func theLoanedAmountMovesTheDifferenceToTheLastInstallment() throws {
        let terms = try #require(complete(next: day(2027, 2, 5), initial: 12_000))
        #expect(terms.initialAmount == 12_000)
        // 12.000 € + 60 € de intereses − 234,85 €.
        #expect(terms.outstandingPrincipal == decimal("11825.15"))
    }

    @Test func theBankBalanceWinsAndGivesTheLoanedAmount() throws {
        let terms = try #require(complete(next: day(2028, 1, 5), outstanding: 9_000))
        #expect(terms.outstandingPrincipal == 9_000)
        let back = try #require(complete(next: day(2028, 1, 5), initial: terms.initialAmount))
        #expect(abs(back.outstandingPrincipal - 9_000) < decimal("0.1"))
    }

    @Test func interestFreeAndOutOfRangeLoans() throws {
        #expect(complete(next: day(2028, 1, 5), rate: 0)?.initialAmount == decimal("11272.8"))
        #expect(complete(next: day(2028, 1, 5), rate: 0)?.outstandingPrincipal == decimal("8454.6"))
        #expect(complete(next: day(2031, 1, 5)) == nil)
        #expect(complete(next: day(2026, 12, 5)) == nil)
        #expect(complete(next: day(2028, 1, 5), initial: 1_000)?.outstandingPrincipal == 0)
    }

    @Test func evolutionWithoutTheOriginalLoanStartsAtTheKnownBalance() {
        let evolution = evolve(payments: [], initialAmount: nil)
        #expect(evolution.estimatedUntil == nil)
        #expect(evolution.paid == [.init(date: day(2026, 12, 5), balance: 10_000)])
        #expect(evolution.pending.count == 49)
    }

    @Test func evolutionOfAPaidOffInterestFreeLoanEndsAtZero() {
        let dates = DebtCalculator.paymentDates(
            from: day(2027, 1, 5), through: day(2030, 12, 5), calendar: calendar
        )
        let evolution = evolve(
            payments: dates.map { .init(scheduledDate: $0, amount: decimal("208.33")) }, annualRate: 0
        )
        #expect(evolution.paid[6].balance == 11_000)
        #expect(evolution.paid.last?.balance == 0)
        #expect(evolution.pending.isEmpty)
    }

    @Test func endOfMonthPaymentsKeepTheirDay() {
        let dates = DebtCalculator.paymentDates(
            from: day(2027, 2, 28), through: day(2027, 5, 31), calendar: calendar
        )
        #expect(dates == [day(2027, 2, 28), day(2027, 3, 31), day(2027, 4, 30), day(2027, 5, 31)])
    }

    @Test func ratesAcceptCommaOrPointAsDecimals() {
        #expect(DebtRateText.parse("7,5") == decimal("7.5"))
        #expect(DebtRateText.parse("7.5000 %") == decimal("7.5"))
        #expect(DebtRateText.parse("101") == nil)
        #expect(DebtRateText.parse("-1") == nil)
        #expect(DebtRateText.format(decimal("8.1234")) == "8,1234")
    }

    // MARK: - Recurrentes

    @Test func confirmingAndDeletingAnInstallmentUpdatesTheDebt() throws {
        let store = try makeStore()
        let movement = try confirm(store.rule, in: store.context, amount: "234.85", applyToFuture: false)

        #expect(movement.debtId == store.debt.id)
        #expect(store.account.balance == decimal("765.15"))
        #expect(try summary(store).remainingPrincipal == decimal("9815.15"))

        store.context.delete(movement)
        try store.context.save()
        #expect(try summary(store).remainingPrincipal == 10_000)
    }

    @Test func changingFutureInstallmentsKeepsTheLink() throws {
        let store = try makeStore()
        _ = try confirm(store.rule, in: store.context, amount: "234.85", applyToFuture: false)
        _ = try confirm(store.rule, in: store.context, amount: "300", applyToFuture: true, month: 2)

        let rules = try store.context.fetch(FetchDescriptor<RecurringMovement>())
        #expect(rules.count == 2)
        #expect(rules.allSatisfy { $0.debtId == store.debt.id })
        #expect(DebtService.currentInstallment(of: store.debt, rules: rules) == 300)
        // 9.815,15 € + 49,08 € de intereses − 300 €.
        #expect(try summary(store).remainingPrincipal == decimal("9564.23"))
    }

    @Test func linkingAnExistingRuleIncludesOnlyInstallmentsAfterTheBankBalance() throws {
        let store = try makeStore(linked: false)
        _ = try confirm(store.rule, in: store.context, amount: "234.85", applyToFuture: false, year: 2026, month: 12)
        _ = try confirm(store.rule, in: store.context, amount: "234.85", applyToFuture: false)
        DebtService.link(
            store.debt, to: store.rule,
            rules: try store.context.fetch(FetchDescriptor<RecurringMovement>()),
            movements: try store.context.fetch(FetchDescriptor<Movement>())
        )
        #expect(try summary(store).remainingPrincipal == decimal("9815.15"))
        #expect(try store.context.fetch(FetchDescriptor<Movement>()).filter { $0.debtId != nil }.count == 1)
    }

    @Test func pausedRuleStaysLinkedUntilItIsResumed() throws {
        let store = try makeStore()
        store.rule.endDate = nil
        #expect(DebtService.pausedRule(for: store.debt, in: [store.rule]) == nil)

        try RecurringMovementService.pauseRecurrence(store.rule, in: store.context)
        #expect(DebtService.activeRule(for: store.debt, in: [store.rule]) == nil)
        #expect(DebtService.pausedRule(for: store.debt, in: [store.rule])?.id == store.rule.id)

        try RecurringMovementService.resumeRecurrence(store.rule, in: store.context, now: day(2027, 1, 1))
        #expect(DebtService.activeRule(for: store.debt, in: [store.rule])?.id == store.rule.id)
        #expect(DebtService.pausedRule(for: store.debt, in: [store.rule]) == nil)
    }

    @Test func deletingADebtKeepsItsMovementsAndRule() throws {
        let store = try makeStore()
        _ = try confirm(store.rule, in: store.context, amount: "234.85", applyToFuture: false)
        try DebtService.delete(store.debt, in: store.context)

        #expect(try store.context.fetchCount(FetchDescriptor<Debt>()) == 0)
        let movements = try store.context.fetch(FetchDescriptor<Movement>())
        #expect(movements.count == 1)
        #expect(movements.first?.debtId == nil)
        #expect(try store.context.fetch(FetchDescriptor<RecurringMovement>()).first?.debtId == nil)
        #expect(store.account.balance == decimal("765.15"))
    }

    @Test func netWorthSubtractsDebtsAndAddsAssets() throws {
        let store = try makeStore()
        store.debt.assetValue = 8000
        let worth = DebtService.netWorth(
            accountsBalance: 1000, debts: [store.debt], rules: [store.rule], movements: []
        )
        #expect(worth.total == -1000)
        #expect(DebtService.netWorth(accountsBalance: 1000, debts: [], rules: [], movements: []).total == 1000)
    }

    // MARK: - Copias

    @Test func backupRestoresTheDebtWithItsLinks() throws {
        let store = try makeStore()
        store.debt.assetValue = 8000
        store.debt.annualEquivalentRate = decimal("6.1678")
        _ = try confirm(store.rule, in: store.context, amount: "234.85", applyToFuture: false)
        let url = try export(store.context)
        defer { try? FileManager.default.removeItem(at: url) }

        let restored = try makeContext()
        let report = try DataExportService.importData(
            DataExportService.importData(from: url), into: restored, mode: .replace, currencyCode: "EUR"
        )
        #expect(report.imported.debts == 1)
        #expect(report.repairedReferences == 0)
        let debt = try #require(try restored.fetch(FetchDescriptor<Debt>()).first)
        #expect(debt.id == store.debt.id)
        #expect(debt.annualEquivalentRate == decimal("6.1678"))
        #expect(debt.assetValue == 8000)
        #expect(try summary(debt, in: restored).remainingPrincipal == decimal("9815.15"))

        // Sumar la misma copia no duplica la deuda.
        let merge = try DataExportService.importData(
            DataExportService.importData(from: url), into: restored, mode: .merge, currencyCode: "EUR"
        )
        #expect(merge.conflicts.debts == 1)
        #expect(merge.imported.debts == 0)
        #expect(try restored.fetchCount(FetchDescriptor<Debt>()) == 1)
        #expect(try summary(debt, in: restored).remainingPrincipal == decimal("9815.15"))
    }

    @Test func backupsWithoutDebtsStillImport() throws {
        let store = try makeStore()
        _ = try confirm(store.rule, in: store.context, amount: "234.85", applyToFuture: false)
        let url = try export(store.context)
        defer { try? FileManager.default.removeItem(at: url) }
        var json = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        json.removeValue(forKey: "debts")
        try JSONSerialization.data(withJSONObject: json).write(to: url)

        let result = try DataExportService.importData(from: url)
        #expect(result.debts.isEmpty)
        #expect(result.movements.first?.debtId == nil)
        #expect(result.recurringMovements.first?.debtId == nil)
        #expect(result.repairedReferences == 2)
    }

    @Test func revisionDetectsDebtChanges() throws {
        let store = try makeStore()
        let before = try DataExportService.revision(in: store.context)
        store.debt.outstandingPrincipal = 9000
        #expect(try DataExportService.revision(in: store.context) != before)
    }

    // MARK: - Ayudas

    private struct Store {
        let context: ModelContext
        let account: BankAccount
        let debt: Debt
        let rule: RecurringMovement
    }

    private func makeContext() throws -> ModelContext {
        let schema = Schema([
            Bank.self, BankAccount.self, MovementCategory.self, Movement.self,
            InvestmentSnapshot.self, RecurringMovement.self, Budget.self, BudgetItem.self, Debt.self
        ])
        let context = ModelContext(try ModelContainer(
            for: schema,
            configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)]
        ))
        context.autosaveEnabled = false
        return context
    }

    private func makeStore(linked: Bool = true) throws -> Store {
        let context = try makeContext()
        let account = BankAccount(name: "Cuenta", accountType: .checking, balance: 1000)
        let debt = Debt(
            name: "Préstamo",
            outstandingPrincipal: 10_000,
            nextPaymentDate: day(2027, 1, 5),
            finalPaymentDate: day(2030, 12, 5),
            annualRate: 6,
            installmentAmount: decimal("234.85")
        )
        context.insert(account)
        context.insert(debt)
        let rule = DebtService.makeRule(for: debt, account: account, category: nil)
        if !linked {
            rule.debtId = nil
            rule.startDate = day(2026, 11, 5)
        }
        context.insert(rule)
        try context.save()
        return Store(context: context, account: account, debt: debt, rule: rule)
    }

    private func confirm(
        _ rule: RecurringMovement, in context: ModelContext, amount: String,
        applyToFuture: Bool, year: Int = 2027, month: Int = 1
    ) throws -> Movement {
        try RecurringMovementService.confirmOccurrence(
            rule: rule, dueDate: day(year, month, 5), amount: decimal(amount),
            applyToFuture: applyToFuture, currencyCode: "EUR", in: context
        )
    }

    private func export(_ context: ModelContext) throws -> URL {
        let data = try DataExportService.fetchSnapshot(in: context)
        let url = try DataExportService.exportData(
            banks: data.banks, accounts: data.accounts, categories: data.categories,
            movements: data.movements, investmentSnapshots: data.investmentSnapshots,
            recurringMovements: data.recurringMovements, budgets: data.budgets, debts: data.debts
        )
        // Nombre propio para no coincidir con otras pruebas en paralelo.
        let copy = FileManager.default.temporaryDirectory.appendingPathComponent("DebtTests-\(UUID().uuidString).json")
        try FileManager.default.moveItem(at: url, to: copy)
        return copy
    }

    private func summary(_ store: Store) throws -> DebtCalculator.Summary {
        try summary(store.debt, in: store.context)
    }

    private func summary(_ debt: Debt, in context: ModelContext) throws -> DebtCalculator.Summary {
        DebtService.summary(
            of: debt,
            rules: try context.fetch(FetchDescriptor<RecurringMovement>()),
            movements: try context.fetch(FetchDescriptor<Movement>()),
            now: day(2027, 1, 1)
        )
    }

    private func summarize(
        payments: [DebtCalculator.Payment], now: Date? = nil
    ) -> DebtCalculator.Summary {
        DebtCalculator.summary(
            terms: .init(
                outstandingPrincipal: 10_000, annualRate: 6, installmentAmount: decimal("234.85"),
                nextPaymentDate: day(2027, 1, 5), finalPaymentDate: day(2030, 12, 5),
                initialAmount: 12_000, totalInstallments: 60
            ),
            payments: payments, now: now ?? day(2027, 1, 1), calendar: calendar
        )
    }

    private func complete(
        next: Date, rate: Decimal = 6, initial: Decimal? = nil, outstanding: Decimal? = nil
    ) -> DebtCalculator.Terms? {
        DebtCalculator.completedTerms(
            installmentAmount: decimal("234.85"), annualRate: rate,
            firstPaymentDate: day(2027, 1, 5), nextPaymentDate: next, finalPaymentDate: day(2030, 12, 5),
            initialAmount: initial, outstandingPrincipal: outstanding, calendar: calendar
        )
    }

    private func evolve(
        payments: [DebtCalculator.Payment], annualRate: Decimal = 6, initialAmount: Decimal? = 12_000
    ) -> DebtCalculator.Evolution {
        let terms = DebtCalculator.Terms(
            outstandingPrincipal: 10_000, annualRate: annualRate, installmentAmount: decimal("234.85"),
            nextPaymentDate: day(2027, 1, 5), finalPaymentDate: day(2030, 12, 5),
            initialAmount: initialAmount, totalInstallments: 60
        )
        let summary = DebtCalculator.summary(
            terms: terms, payments: payments, now: day(2027, 1, 1), calendar: calendar
        )
        return DebtCalculator.evolution(terms: terms, payments: payments, summary: summary, calendar: calendar)
    }

    private func payment(_ year: Int, _ month: Int, _ amount: String) -> DebtCalculator.Payment {
        .init(scheduledDate: day(year, month, 5), amount: decimal(amount))
    }

    private func decimal(_ text: String) -> Decimal { Decimal(string: text)! }

    private func day(_ year: Int, _ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day))!
    }
}
