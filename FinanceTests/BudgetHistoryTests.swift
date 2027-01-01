//
//  BudgetHistoryTests.swift
//  FinanceTests
//

import Foundation
import SwiftData
import Testing
@testable import Finance

@MainActor
struct BudgetHistoryTests {
    private let calendar = Calendar.current

    private func date(_ year: Int, _ month: Int, _ day: Int = 10) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12)) ?? Date()
    }

    private func makeContext() throws -> ModelContext {
        let schema = Schema([
            Bank.self, BankAccount.self, MovementCategory.self, Movement.self, InvestmentSnapshot.self,
            RecurringMovement.self, Budget.self, BudgetItem.self, Debt.self
        ])
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        return ModelContext(try ModelContainer(for: schema, configurations: [configuration]))
    }

    private func save(
        _ amounts: [(category: MovementCategory, amount: Decimal)],
        replacing budget: Budget? = nil,
        isActive: Bool = true,
        in context: ModelContext,
        now: Date
    ) throws -> Budget {
        let saved = BudgetHistory.save(
            total: amounts.reduce(0) { $0 + $1.amount }, allocations: amounts, isActive: isActive,
            notifyAt80Percent: true, notifyAt100Percent: true, replacing: budget, in: context, now: now
        )
        try context.save()
        return saved
    }

    @Test func changingTheAmountsInALaterMonthKeepsThePreviousOnes() throws {
        let context = try makeContext()
        let food = MovementCategory(name: "Supermercado")
        let fun = MovementCategory(name: "Ocio")
        context.insert(food)
        context.insert(fun)

        let first = try save([(food, 300)], in: context, now: date(2026, 10))
        let second = try save([(food, 250), (fun, 50)], replacing: first, in: context, now: date(2026, 12))

        // Mismo total y distinto reparto: también cuenta como cambio.
        #expect(second.id != first.id)
        let budgets = try context.fetch(FetchDescriptor<Budget>())
        #expect(budgets.count == 2)
        #expect(try context.fetchCount(FetchDescriptor<BudgetItem>()) == 3)
        #expect(BudgetHistory.current(in: budgets)?.id == second.id)
        #expect(BudgetHistory.version(for: date(2026, 11), in: budgets)?.id == first.id)
        #expect(BudgetHistory.version(for: date(2026, 12, 1), in: budgets)?.id == second.id)
        #expect(BudgetHistory.version(for: date(2026, 9), in: budgets)?.id == first.id)
        #expect(first.items.map(\.allocatedAmount) == [300])
    }

    @Test func changingItInTheSameMonthCorrectsIt() throws {
        let context = try makeContext()
        let food = MovementCategory(name: "Supermercado")
        context.insert(food)

        let first = try save([(food, 300)], in: context, now: date(2026, 12, 2))
        let second = try save([(food, 400)], replacing: first, in: context, now: date(2026, 12, 20))

        #expect(second.id == first.id)
        #expect(second.totalAmount == 400)
        #expect(try context.fetchCount(FetchDescriptor<Budget>()) == 1)
        #expect(try context.fetchCount(FetchDescriptor<BudgetItem>()) == 1)
    }

    @Test func changingOnlyTheAlertsDoesNotStartAVersion() throws {
        let context = try makeContext()
        let food = MovementCategory(name: "Supermercado")
        context.insert(food)

        let first = try save([(food, 300)], in: context, now: date(2026, 10))
        let second = try save([(food, 300)], replacing: first, isActive: false, in: context, now: date(2026, 12))

        #expect(second.id == first.id)
        #expect(!second.isActive)
        #expect(second.updatedAt == date(2026, 10))
        #expect(try context.fetchCount(FetchDescriptor<Budget>()) == 1)
    }

    @Test func theLimitIsOnlyKnownSinceTheLastChange() {
        // Presupuesto anterior a esta función: creado en marzo y sobrescrito en octubre.
        let budget = Budget(totalAmount: 300)
        budget.createdAt = date(2026, 3)
        budget.updatedAt = date(2026, 10, 20)

        #expect(!BudgetHistory.isLimitKnown(budget, for: date(2026, 9, 30)))
        #expect(BudgetHistory.isLimitKnown(budget, for: date(2026, 10, 1)))
        #expect(BudgetHistory.isLimitKnown(budget, for: date(2026, 12, 1)))
    }

    @Test func monthsGoFromTheFirstBudgetExpenseToTheCurrentOne() throws {
        let context = try makeContext()
        let food = MovementCategory(name: "Supermercado")
        let other = MovementCategory(name: "Otra")
        context.insert(food)
        context.insert(other)
        let budget = try save([(food, 300)], in: context, now: date(2026, 12))

        let endOfOctober = try #require(calendar.dateInterval(of: .month, for: date(2026, 10))).end.addingTimeInterval(-1)
        let expenses: [(Date, MovementCategory, Decimal)] = [
            (date(2027, 1, 3), food, 5), (date(2026, 12), food, 90), (endOfOctober, food, 70),
            (date(2026, 10, 1), food, 30), (date(2026, 9), other, 999)
        ]
        let movements = expenses.map { expense in
            let movement = Movement(
                concept: "Gasto", amount: expense.2, type: .expense, occurredAt: expense.0, category: expense.1
            )
            context.insert(movement)
            return movement
        }
        try context.save()

        let now = date(2027, 1, 5)
        let months = BudgetMonths(movements: movements, budgets: [budget], now: now)
        #expect(months.months.map { calendar.component(.month, from: $0) } == [10, 11, 12, 1])
        #expect(months.referenceDate(for: months.currentMonth) == now)

        let october = months.months[0]
        let reference = months.referenceDate(for: october)
        let forecast = BudgetService.forecast(for: budget, movements: months.movements(for: october), asOf: reference)
        #expect(forecast.spentSoFar == 100)
        #expect(forecast.daysRemaining == 0)
        let pace = BudgetService.pace(for: budget, movements: months.movements(for: october), asOf: reference)
        #expect(pace.current.count == 31)
        #expect(pace.current.last == 100)

        // Enero se compara con los meses anteriores aunque cambie el año.
        let january = months.currentMonth
        let januaryPace = BudgetService.pace(for: budget, movements: months.movements(for: january), asOf: now)
        #expect(januaryPace.monthsUsed == 2)
        #expect(januaryPace == BudgetService.pace(for: budget, movements: movements, asOf: now))
    }

    @Test func withoutExpensesOnlyTheCurrentMonthIsShown() {
        #expect(BudgetMonths(movements: [], budgets: [], now: date(2027, 1)).months.count == 1)
    }
}
