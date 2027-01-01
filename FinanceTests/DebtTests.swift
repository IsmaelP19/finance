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

    // MARK: - Amortizaciones

    @Test func repayingPartOfTheDebtFinishesEarlier() throws {
        let store = try makeStore()
        let movement = try repay(store, "2000", cost: "20")

        #expect(movement.amount == 2020)
        #expect(store.account.balance == -1020)
        let after = try summary(store)
        // La comisión no baja la deuda.
        #expect(after.remainingPrincipal == 8000)
        #expect(after.nextInstallment?.amount == decimal("234.85"))
        #expect(after.schedule.count == 38)
        #expect(after.nextInstallment?.date == day(2027, 1, 5))
        #expect(store.rule.endDate == after.lastInstallment?.date)
        #expect(movement.installmentBeforeRepayment == nil)

        try undo(movement, in: store)
        #expect(try summary(store).remainingPrincipal == 10_000)
        #expect(store.rule.endDate == day(2030, 12, 5))
    }

    @Test func theLastInstallmentIsConfirmedWithWhatIsLeft() throws {
        let store = try makeStore()
        _ = try repay(store, "9700", cost: "0")
        // Quedan 300 €: una cuota normal y otra de 66,98 €.
        func due(_ month: Int) -> Decimal {
            DebtService.amountDue(for: store.rule, on: day(2027, month, 5), in: store.context)
        }
        #expect(due(1) == decimal("234.85"))
        #expect(due(2) == decimal("66.98"))
        _ = try confirm(store.rule, in: store.context, amount: "234.85", applyToFuture: false)
        #expect(due(2) == decimal("66.98"))
        _ = try confirm(store.rule, in: store.context, amount: "66.98", applyToFuture: false, month: 2)
        #expect(try summary(store).isPaidOff)
    }

    @Test func repayingToLowerTheInstallmentKeepsTheEndDateAndPastPayments() throws {
        let store = try makeStore()
        _ = try confirm(store.rule, in: store.context, amount: "234.85", applyToFuture: false)
        let movement = try repay(store, "2000", cost: "0", lowersInstallment: true, on: day(2027, 1, 10))

        let rules = try store.context.fetch(FetchDescriptor<RecurringMovement>())
        let after = try summary(store)
        #expect(after.remainingPrincipal == decimal("7815.15"))
        #expect(after.schedule.count == 47)
        #expect(after.lastInstallment?.date == day(2030, 12, 5))
        // 7.815,15 € al 6 % en 47 meses.
        #expect(DebtService.currentInstallment(of: store.debt, rules: rules) == 187)
        #expect(abs((after.lastInstallment?.amount ?? 0) - 187) < 1)
        #expect(rules.contains { !$0.isActive && $0.amount == decimal("234.85") })

        try undo(movement, in: store)
        #expect(DebtService.currentInstallment(
            of: store.debt, rules: try store.context.fetch(FetchDescriptor<RecurringMovement>())
        ) == decimal("234.85"))
        #expect(try summary(store).remainingPrincipal == decimal("9815.15"))
    }

    @Test func undoingAnOldRepaymentKeepsTheLaterInstallment() throws {
        let store = try makeStore()
        let first = try repay(store, "2000", cost: "0", lowersInstallment: true)
        let second = try repay(store, "1000", cost: "0", lowersInstallment: true)
        let current = store.debt.installmentAmount

        try undo(first, in: store)
        #expect(store.debt.installmentAmount == current)
        #expect(second.installmentBeforeRepayment == decimal("234.85"))
        try undo(second, in: store)
        #expect(store.debt.installmentAmount == decimal("234.85"))
        #expect(store.rule.amount == decimal("234.85"))
    }

    @Test func repayingEverythingClosesTheDebtAndCanBeUndone() throws {
        let store = try makeStore()
        let movement = try repay(store, "10000", cost: "125")

        let after = try summary(store)
        #expect(after.isPaidOff)
        #expect(after.schedule.isEmpty)
        #expect(!store.rule.isActive)
        #expect(store.rule.endDate == day(2027, 1, 4))

        try undo(movement, in: store)
        #expect(try summary(store).remainingPrincipal == 10_000)
        #expect(store.rule.isActive)
        #expect(store.rule.endDate == day(2030, 12, 5))
    }

    @Test func aHigherFinalInstallmentIsKeptWhenLoweringTheRest() {
        let terms = DebtCalculator.Terms(
            outstandingPrincipal: 10_800, annualRate: decimal("6.5"), installmentAmount: 230,
            nextPaymentDate: day(2027, 1, 5), finalPaymentDate: day(2030, 12, 5)
        )
        func plan(_ principal: Decimal, lowers: Bool) -> DebtCalculator.EarlyRepayment {
            DebtCalculator.earlyRepayment(
                of: principal, on: day(2027, 1, 1), lowersInstallment: lowers, terms: terms,
                payments: [], now: day(2027, 1, 1), calendar: calendar
            )
        }
        let lower = plan(2000, lowers: true)
        #expect(lower.installmentAmount < 230)
        #expect(abs((lower.after.lastInstallment?.amount ?? 0) - (lower.before.lastInstallment?.amount ?? 0)) < 1)
        #expect(lower.savedInterest > 0)

        // Con la misma cuota, primero baja la última.
        let shorter = plan(500, lowers: false)
        #expect(shorter.after.schedule.count == 48)
        #expect((shorter.after.lastInstallment?.amount ?? 0) < (shorter.before.lastInstallment?.amount ?? 0))
        #expect(plan(5000, lowers: false).after.schedule.count < 48)
    }

    @Test func correctingTheBalanceWithTheBankIncludesEarlierRepayments() throws {
        let store = try makeStore()
        _ = try repay(store, "2000", cost: "0")
        store.debt.outstandingPrincipal = 7990
        store.debt.principalSetAt = Date()
        #expect(try summary(store).remainingPrincipal == 7990)

        _ = try repay(store, "1000", cost: "0")
        #expect(try summary(store).remainingPrincipal == 6990)
    }

    @Test func interestUntilTheSettlementDayAndPercentageFee() {
        func interest(_ rate: Decimal, until date: Date) -> Decimal {
            DebtCalculator.accruedInterest(
                on: 10_000, annualRate: rate, nextPaymentDate: day(2027, 2, 5), until: date, calendar: calendar
            )
        }
        // 15 días de 10.000 € al 6 %.
        #expect(interest(6, until: day(2027, 1, 20)) == decimal("24.66"))
        #expect(interest(6, until: day(2026, 12, 1)) == 0)
        #expect(interest(0, until: day(2027, 1, 20)) == 0)
        #expect(DebtCalculator.percentage(decimal("0.5"), of: decimal("2879.61")) == decimal("14.4"))
    }

    @Test func evolutionDropsOnTheRepaymentDay() {
        let evolution = evolve(payments: [
            .init(scheduledDate: day(2026, 12, 20), amount: 2000, isEarlyRepayment: true), payment(2027, 1, "234.85")
        ])
        #expect(evolution.paid.suffix(3).map(\.balance) == [10_000, 8000, decimal("7805.15")])
        #expect(zip(evolution.paid, evolution.paid.dropFirst()).allSatisfy { $0.date <= $1.date })
    }

    // MARK: - Copias

    @Test func backupRestoresTheDebtWithItsLinks() throws {
        let store = try makeStore()
        store.debt.assetValue = 8000
        store.debt.annualEquivalentRate = decimal("6.1678")
        _ = try confirm(store.rule, in: store.context, amount: "234.85", applyToFuture: false)
        store.debt.principalSetAt = day(2026, 1, 1)
        _ = try repay(store, "1000", cost: "10")
        let expected = try summary(store).remainingPrincipal
        #expect(expected < 9000)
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
        #expect(debt.principalSetAt == store.debt.principalSetAt)
        let repayment = try #require(try restored.fetch(FetchDescriptor<Movement>()).first(where: \.isEarlyRepayment))
        #expect(repayment.earlyRepaymentCost == 10)
        #expect(try summary(debt, in: restored).remainingPrincipal == expected)

        // Sumar la misma copia no duplica la deuda.
        let merge = try DataExportService.importData(
            DataExportService.importData(from: url), into: restored, mode: .merge, currencyCode: "EUR"
        )
        #expect(merge.conflicts.debts == 1)
        #expect(merge.imported.debts == 0)
        #expect(try restored.fetchCount(FetchDescriptor<Debt>()) == 1)
        #expect(try summary(debt, in: restored).remainingPrincipal == expected)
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

    private func repay(
        _ store: Store, _ principal: String, cost: String, lowersInstallment: Bool = false, on date: Date? = nil
    ) throws -> Movement {
        try DebtService.repayEarly(
            store.debt, principal: decimal(principal), cost: decimal(cost), lowersInstallment: lowersInstallment,
            on: date ?? day(2027, 1, 1), account: store.account, category: nil, currencyCode: "EUR",
            in: store.context, now: day(2027, 1, 1)
        )
    }

    private func undo(_ movement: Movement, in store: Store) throws {
        DebtService.undoEarlyRepayment(
            movement, debts: [store.debt],
            rules: try store.context.fetch(FetchDescriptor<RecurringMovement>()),
            movements: try store.context.fetch(FetchDescriptor<Movement>())
        )
        store.context.delete(movement)
        try store.context.save()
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
