import Foundation
import Testing
@testable import Finance

struct BudgetPaceTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Madrid")!
        return calendar
    }()

    private func expense(_ year: Int, _ month: Int, _ day: Int, _ amount: Decimal) -> BudgetPace.Expense {
        BudgetPace.Expense(date: date(year, month, day), amount: amount)
    }

    private func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
    }

    @Test func comparesWithTheAverageOfPreviousMonthsAtTheSameDay() {
        let pace = BudgetPace(expenses: [
            expense(2026, 4, 5, 100), expense(2026, 4, 20, 300),
            expense(2026, 5, 10, 200),
            expense(2026, 6, 3, 180), expense(2026, 6, 25, 999)
        ], asOf: date(2026, 6, 10), calendar: calendar)

        #expect(pace.monthsUsed == 2)
        #expect(pace.current.count == 10)
        #expect(pace.current.last == 180)
        #expect(pace.usual[4] == 50)
        #expect(pace.usual[9] == 150)
        #expect(pace.usual.last == 300)
        #expect(pace.difference == 30)
    }

    @Test func needsTwoMonthsAndIgnoresOlderThanSix() {
        let pace = BudgetPace(expenses: [
            expense(2025, 11, 30, 500), expense(2026, 5, 10, 200), expense(2026, 6, 1, 10)
        ], asOf: date(2026, 6, 10), calendar: calendar)

        #expect(pace.usual.isEmpty)
        #expect(pace.difference == nil)
        #expect(pace.current.last == 10)
    }

    @Test func shortMonthKeepsTheWholeSpendingOfLongerOnes() {
        let pace = BudgetPace(expenses: [
            expense(2025, 12, 31, 100), expense(2026, 1, 30, 300)
        ], asOf: date(2026, 2, 28), calendar: calendar)

        #expect(pace.usual.count == 28)
        #expect(pace.usual[26] == 0)
        #expect(pace.usual.last == 200)
        #expect(pace.current.last == 0)
        #expect(pace.difference == -200)
    }
}
