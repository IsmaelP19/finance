//
//  PerformanceRegressionTests.swift
//  FinanceTests
//

import Foundation
import SwiftData
import Testing
@testable import Finance

/// Atajos de cálculo que no deben cambiar el resultado ni volver a hacer trabajo de más.
@MainActor
struct PerformanceRegressionTests {
    private func date(_ year: Int, _ month: Int, _ day: Int, hour: Int = 12) throws -> Date {
        try #require(Calendar.current.date(from: DateComponents(year: year, month: month, day: day, hour: hour)))
    }

    @Test func rebuildingBalancesOnlyTouchesWhatChanges() throws {
        let container = try ModelContainer(
            for: Bank.self, BankAccount.self, MovementCategory.self, Movement.self, InvestmentSnapshot.self,
            RecurringMovement.self, Budget.self, BudgetItem.self, Debt.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = container.mainContext
        let account = BankAccount(name: "Diaria", accountType: .checking, balance: 70)
        context.insert(account)
        for day in 1...3 {
            context.insert(Movement(concept: "Gasto \(day)", amount: 10, type: .expense, occurredAt: try date(2026, 1, day), account: account))
        }
        _ = try MovementBalanceService.rebuild(in: context)
        try context.save()

        account.balance -= 5
        let added = Movement(concept: "Nuevo", amount: 5, type: .expense, occurredAt: try date(2026, 1, 4), account: account)
        context.insert(added)
        _ = try MovementBalanceService.rebuild(in: context)

        let rewritten = context.changedModelsArray.compactMap { $0 as? Movement }.filter { $0.id != added.id }
        #expect(rewritten.isEmpty)
        #expect(added.resultingBalance == 65)
        #expect(account.balance == 65)

        // Al insertar uno anterior, los posteriores sí cambian.
        try context.save()
        account.balance -= 1
        context.insert(Movement(concept: "Olvidado", amount: 1, type: .expense, occurredAt: try date(2026, 1, 2, hour: 20), account: account))
        _ = try MovementBalanceService.rebuild(in: context)
        let balances = try context.fetch(FetchDescriptor<Movement>(sortBy: [SortDescriptor(\.occurredAt)])).map(\.resultingBalance)
        #expect(balances == [90, 80, 79, 69, 64])
    }

    @Test func latestClosedMonthMatchesTheFullList() throws {
        let now = try date(2026, 3, 1, hour: 0)
        let movements = try [(2025, 11, 30), (2026, 2, 28), (2026, 1, 15), (2026, 3, 1)].map {
            Movement(concept: "x", amount: 1, type: .expense, occurredAt: try date($0.0, $0.1, $0.2))
        }
        #expect(MonthlyWrappedService.latestClosedMonth(from: movements, now: now) == MonthlyWrappedService.closedMonths(from: movements, now: now).first)
        #expect(MonthlyWrappedService.latestClosedMonth(from: movements, now: now)?.month == 2)
        #expect(MonthlyWrappedService.latestClosedMonth(from: [], now: now) == nil)
    }

    @Test func findsTheNextPaymentEvenIfTheClosestOnesAreSkipped() throws {
        let calendar = RecurringMovementService.recurrenceCalendar
        let start = calendar.startOfDay(for: try date(2026, 1, 10))
        let account = BankAccount(name: "Diaria", accountType: .checking)
        let skipped = try (0..<5).map { try #require(calendar.date(byAdding: .month, value: $0, to: start)) }
        let rule = RecurringMovement(
            concept: "Revista", amount: 5, type: .expense, dayOfMonth: 10, startDate: start,
            account: account, skippedOccurrenceDates: skipped, isSubscription: true
        )
        let subscription = try #require(SubscriptionService.subscriptions(
            rules: [rule], movements: [], now: try date(2026, 1, 1), calendar: calendar
        ).first)
        #expect(subscription.nextDate == calendar.startOfDay(for: try date(2026, 6, 10)))
    }
}
