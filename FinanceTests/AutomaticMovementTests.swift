//
//  AutomaticMovementTests.swift
//  FinanceTests
//

import Foundation
import SwiftData
import Testing
@testable import Finance

/// Frecuencias, registro automático de gastos e ingresos y vencidos. Datos inventados.
@MainActor
struct AutomaticMovementTests {
    private let calendar = RecurringMovementService.recurrenceCalendar
    private let context: ModelContext
    private let account: BankAccount

    init() throws {
        let schema = Schema([
            Bank.self, BankAccount.self, MovementCategory.self, Movement.self,
            InvestmentSnapshot.self, RecurringMovement.self, Budget.self, BudgetItem.self, Debt.self
        ])
        context = ModelContext(try ModelContainer(
            for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)]
        ))
        context.autosaveEnabled = false
        account = BankAccount(name: "Recibos", accountType: .checking, balance: 1000)
        context.insert(account)
        try context.save()
    }

    // MARK: - Frecuencias

    @Test(arguments: [
        (RecurringMovementFrequency.monthly, ["2027-01-31", "2027-02-28", "2027-03-31", "2027-04-30"]),
        (.bimonthly, ["2027-01-31", "2027-03-31", "2027-05-31", "2027-07-31"]),
        (.quarterly, ["2027-01-31", "2027-04-30", "2027-07-31", "2027-10-31"]),
        (.semiannual, ["2027-01-31", "2027-07-31", "2028-01-31", "2028-07-31"]),
        (.yearly, ["2027-01-31", "2028-01-31", "2029-01-31", "2030-01-31"])
    ])
    func datesKeepTheOriginalDay(frequency: RecurringMovementFrequency, expected: [String]) {
        let rule = makeRule(from: day(2027, 1, 31), frequency: frequency)
        #expect(Array(keys(rule, day(2027, 1, 1), day(2031, 1, 1)).prefix(4)) == expected)
    }

    @Test func windowsStartingBetweenTwoDatesFindTheNextOne() {
        let quarterly = makeRule(from: day(2026, 11, 30), frequency: .quarterly)
        #expect(keys(quarterly, day(2027, 1, 15), day(2027, 6, 1)) == ["2027-02-28", "2027-05-30"])
        #expect(keys(quarterly, day(2027, 3, 1), day(2027, 5, 30)).isEmpty)
        let leap = makeRule(from: day(2028, 2, 29), frequency: .yearly)
        #expect(keys(leap, day(2029, 1, 1), day(2033, 1, 1))
            == ["2029-02-28", "2030-02-28", "2031-02-28", "2032-02-29"])
        let weekly = makeRule(from: day(2027, 1, 4), frequency: .weekly)
        #expect(keys(weekly, day(2027, 1, 12), day(2027, 1, 26)) == ["2027-01-18", "2027-01-25"])
    }

    @Test(arguments: RecurringMovementFrequency.allCases)
    func backupKeepsTheFrequency(frequency: RecurringMovementFrequency) throws {
        let rule = makeRule(from: day(2027, 1, 10), frequency: frequency)
        let data = try JSONEncoder().encode(RecurringMovementDTO(from: rule))
        let restored = try JSONDecoder().decode(RecurringMovementDTO.self, from: data).toModel()
        #expect(restored.frequency == frequency)
        #expect(restored.registersAutomatically)
    }

    // MARK: - Registro automático

    @Test func expensesAndIncomesMoveTheBalanceOnce() throws {
        _ = makeRule("Alquiler", 400, from: day(2027, 1, 5))
        _ = makeRule("Nómina", 900, type: .income, from: day(2027, 1, 7))
        let manual = makeRule("Luz", 50, from: day(2027, 1, 6), automatic: false)

        let outcome = try register(on: day(2027, 1, 10))
        #expect(outcome.registered.map(\.concept) == ["Alquiler", "Nómina"])
        #expect(outcome.registered.map { calendar.startOfDay(for: $0.occurredAt) } == [day(2027, 1, 5), day(2027, 1, 7)])
        #expect(account.balance == 1500)
        #expect(!manual.registersAutomatically)
        #expect(try register(on: day(2027, 1, 10)).registered.isEmpty)
        #expect(account.balance == 1500)
    }

    @Test func anEqualExpenseAsksButUnrelatedOnesDoNot() throws {
        let gym = makeRule("Gimnasio", 30, from: day(2027, 1, 10))
        // Mismo importe, pero no puede ser el mismo cargo.
        add(30, .income, on: day(2027, 1, 10))
        add(30, .expense, on: day(2027, 1, 10)).debtId = UUID()
        add(30, .expense, on: day(2027, 1, 3))
        add(31, .expense, on: day(2027, 1, 10))
        #expect(try register(on: day(2027, 1, 11)).registered.count == 1)

        let wallet = add(30, .expense, on: day(2027, 2, 8))
        let outcome = try register(on: day(2027, 2, 11))
        #expect(outcome.registered.isEmpty)
        let duplicate = try #require(outcome.possibleDuplicates.first)
        #expect(duplicate.movement.id == wallet.id)
        let balance = account.balance
        try AutomaticMovementService.link(duplicate, in: context)
        #expect(wallet.recurringRuleId == gym.id)
        #expect(try register(on: day(2027, 2, 11)).possibleDuplicates.isEmpty)
        #expect(account.balance == balance)
    }

    @Test func reimbursementsAreNotTakenForAnIncome() throws {
        _ = makeRule("Pensión", 200, type: .income, from: day(2027, 1, 10))
        add(200, .income, on: day(2027, 1, 10)).reimbursementForId = UUID()
        #expect(try register(on: day(2027, 1, 10)).registered.count == 1)
    }

    // MARK: - Deudas

    @Test func installmentsReduceTheDebtButTheLastOneWaits() throws {
        let debt = makeDebt()
        let rule = DebtService.makeRule(for: debt, account: account, category: nil)
        rule.autoRegisterFrom = day(2027, 1, 5)
        context.insert(rule)

        let outcome = try register(on: day(2027, 6, 1))
        #expect(outcome.registered.map { calendar.component(.month, from: $0.occurredAt) } == [1, 2])
        #expect(outcome.registered.allSatisfy { $0.debtId == debt.id })
        #expect(rule.registersAutomatically(on: day(2027, 2, 5), calendar: calendar))
        #expect(!rule.registersAutomatically(on: day(2027, 3, 5), calendar: calendar))

        let pending = RecurringMovementService.pendingMovements(
            for: [rule], confirmedMovements: outcome.registered, now: day(2027, 3, 1), calendar: calendar
        )
        #expect(pending.map(\.dueDate) == [day(2027, 3, 5)])
        #expect(pending.first?.isScheduledAutomatically == false)
    }

    @Test func theLastInstallmentWaitsEvenIfTheRuleHasNoEnd() throws {
        let debt = makeDebt()
        let rule = makeRule("Cuota", 100, from: day(2027, 1, 5))
        rule.debtId = debt.id
        #expect(try register(on: day(2027, 6, 1)).registered.count == 2)
    }

    @Test func linkingADuplicateInstallmentCountsForTheDebt() throws {
        let debt = makeDebt()
        let rule = makeRule("Cuota", 100, from: day(2027, 1, 5))
        rule.debtId = debt.id
        let manual = add(100, .expense, on: day(2027, 1, 6))
        let duplicate = try #require(try register(on: day(2027, 1, 7)).possibleDuplicates.first)
        try AutomaticMovementService.link(duplicate, in: context)
        #expect(manual.debtId == debt.id)
    }

    // MARK: - Avisos y vencidos

    @Test func automaticExpensesAreStillAnnounced() {
        let expense = makeRule("Alquiler", 400, from: day(2027, 1, 5))
        let income = makeRule("Nómina", 900, type: .income, from: day(2027, 1, 5))
        let payments = RecurringPaymentReminderService.unresolvedPayments(
            rules: [expense, income], confirmedMovements: [], leadDays: 1, now: day(2027, 1, 2)
        )
        #expect(Set(payments.map(\.concept)) == ["Alquiler"])
    }

    @Test func overduePaymentsSurviveTheChangeOfMonthForThirtyDays() {
        let rule = makeRule("Seguro", 60, from: day(2027, 1, 30), frequency: .quarterly, automatic: false)
        func overdue(on now: Date) -> [Date] {
            RecurringMovementService.pendingMovements(
                for: [rule], confirmedMovements: [], now: now, horizonDays: 5, calendar: calendar
            ).filter { $0.status == .overdue }.map(\.dueDate)
        }
        #expect(overdue(on: day(2027, 1, 31)) == [day(2027, 1, 30)])
        #expect(overdue(on: day(2027, 2, 1)) == [day(2027, 1, 30)])
        #expect(overdue(on: day(2027, 3, 1)) == [day(2027, 1, 30)])
        #expect(overdue(on: day(2027, 3, 2)).isEmpty)
    }

    // MARK: - Ayudas

    private func makeRule(
        _ concept: String = "Regla", _ amount: Decimal = 10, type: MovementType = .expense,
        from start: Date, frequency: RecurringMovementFrequency = .monthly, automatic: Bool = true
    ) -> RecurringMovement {
        let rule = RecurringMovement(
            concept: concept, amount: amount, type: type, frequency: frequency,
            dayOfMonth: calendar.component(.day, from: start), startDate: start, account: account,
            autoRegisterFrom: automatic ? start : nil
        )
        context.insert(rule)
        return rule
    }

    /// Tres cuotas: enero, febrero y marzo.
    private func makeDebt() -> Debt {
        let debt = Debt(
            name: "Moto", outstandingPrincipal: 290, nextPaymentDate: day(2027, 1, 5),
            finalPaymentDate: day(2027, 3, 5), annualRate: 5, installmentAmount: 100
        )
        context.insert(debt)
        return debt
    }

    @discardableResult
    private func add(_ amount: Decimal, _ type: MovementType, on date: Date) -> Movement {
        let movement = Movement(concept: "Apuntado", amount: amount, type: type, occurredAt: date, account: account)
        context.insert(movement)
        return movement
    }

    private func register(on now: Date) throws -> AutomaticMovementService.Outcome {
        try AutomaticMovementService.registerDueMovements(
            currencyCode: "EUR", in: context, now: now, calendar: calendar
        )
    }

    private func keys(_ rule: RecurringMovement, _ start: Date, _ end: Date) -> [String] {
        RecurringMovementService.dueDates(of: rule, in: DateInterval(start: start, end: end), calendar: calendar)
            .map { RecurringPaymentReminderService.dayKey(for: $0, calendar: calendar) }
    }

    private func day(_ year: Int, _ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day))!
    }
}
