//
//  BudgetHistory.swift
//  Finance
//

import Foundation
import SwiftData

/// Versiones del presupuesto a lo largo del tiempo. Cada `Budget` vale desde el mes de
/// `createdAt` hasta que empieza el siguiente; `updatedAt` es la última vez que cambiaron
/// sus importes.
enum BudgetHistory {
    /// La versión vigente: la única que se edita y que avisa.
    static func current(in budgets: [Budget]) -> Budget? {
        budgets.max { $0.createdAt < $1.createdAt }
    }

    /// La versión que valía ese mes o, si es anterior a todas, la más antigua.
    static func version(for month: Date, in budgets: [Budget], calendar: Calendar = .current) -> Budget? {
        let monthEnd = calendar.dateInterval(of: .month, for: month)?.end ?? month
        return budgets.filter { $0.createdAt < monthEnd }.max { $0.createdAt < $1.createdAt }
            ?? budgets.min { $0.createdAt < $1.createdAt }
    }

    /// Falso en los meses anteriores al último cambio de importes: antes de guardar versiones,
    /// editar el presupuesto sobrescribía el que había.
    static func isLimitKnown(_ budget: Budget, for month: Date, calendar: Calendar = .current) -> Bool {
        calendar.compare(month, to: budget.updatedAt, toGranularity: .month) != .orderedAscending
    }

    /// Guarda el presupuesto sin perder el de los meses anteriores: si los importes cambian en un
    /// mes posterior, crea una versión nueva; si es el mismo mes, corrige la que hay.
    static func save(
        total: Decimal,
        allocations: [(category: MovementCategory, amount: Decimal)],
        isActive: Bool,
        notifyAt80Percent: Bool,
        notifyAt100Percent: Bool,
        replacing budget: Budget?,
        in modelContext: ModelContext,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> Budget {
        if let budget {
            let changesAmounts = !hasSameAmounts(budget, total: total, allocations: allocations)
            let startsNewVersion = changesAmounts
                && calendar.compare(now, to: budget.createdAt, toGranularity: .month) == .orderedDescending

            if !startsNewVersion {
                budget.isActive = isActive
                budget.notifyAt80Percent = notifyAt80Percent
                budget.notifyAt100Percent = notifyAt100Percent
                if changesAmounts {
                    budget.totalAmount = total
                    budget.updatedAt = now
                    for item in budget.items { modelContext.delete(item) }
                    budget.items = makeItems(allocations, for: budget, in: modelContext)
                }
                return budget
            }
        }

        let version = Budget(
            totalAmount: total,
            isActive: isActive,
            notifyAt80Percent: notifyAt80Percent,
            notifyAt100Percent: notifyAt100Percent
        )
        version.createdAt = now
        version.updatedAt = now
        modelContext.insert(version)
        version.items = makeItems(allocations, for: version, in: modelContext)
        return version
    }

    private static func hasSameAmounts(
        _ budget: Budget,
        total: Decimal,
        allocations: [(category: MovementCategory, amount: Decimal)]
    ) -> Bool {
        guard budget.totalAmount == total, budget.items.count == allocations.count else { return false }
        return budget.items.allSatisfy { item in
            allocations.contains { $0.category.id == item.category?.id && $0.amount == item.allocatedAmount }
        }
    }

    private static func makeItems(
        _ allocations: [(category: MovementCategory, amount: Decimal)],
        for budget: Budget,
        in modelContext: ModelContext
    ) -> [BudgetItem] {
        allocations.map { allocation in
            let item = BudgetItem(allocatedAmount: allocation.amount, category: allocation.category)
            item.budget = budget
            modelContext.insert(item)
            return item
        }
    }
}

/// Movimientos repartidos por mes, para que cada página lea solo los suyos.
struct BudgetMonths: Identifiable {
    let id = UUID()
    /// Del primer mes con gasto del presupuesto al actual, sin saltos.
    let months: [Date]

    private let now: Date
    private let calendar: Calendar
    private let movementsByMonth: [Date: [Movement]]

    init(movements: [Movement], budgets: [Budget], now: Date = Date(), calendar: Calendar = .current) {
        self.now = now
        self.calendar = calendar

        let currentMonth = calendar.dateInterval(of: .month, for: now)?.start ?? now
        var grouped: [Date: [Movement]] = [:]
        // Llegan ordenados por fecha: casi siempre se repite el mes anterior.
        var interval: DateInterval?
        for movement in movements {
            let date = movement.occurredAt
            guard date <= now else { continue }
            if let known = interval, date >= known.start, date < known.end {} else {
                interval = calendar.dateInterval(of: .month, for: date)
            }
            guard let start = interval?.start else { continue }
            grouped[start, default: []].append(movement)
        }
        movementsByMonth = grouped

        let firstMonth = grouped.keys.sorted().first { month in
            guard let budget = BudgetHistory.version(for: month, in: budgets, calendar: calendar) else { return false }
            let categoryIDs = Set(budget.items.compactMap { $0.category?.id })
            return grouped[month, default: []].contains { movement in
                guard movement.type == .expense, let categoryID = movement.category?.id else { return false }
                return categoryIDs.contains(categoryID)
            }
        } ?? currentMonth

        var months: [Date] = []
        var month = firstMonth
        while month < currentMonth, let next = calendar.date(byAdding: .month, value: 1, to: month) {
            months.append(month)
            month = next
        }
        self.months = months + [currentMonth]
    }

    var currentMonth: Date { months[months.count - 1] }

    /// Ahora en el mes en curso; en uno cerrado, su último instante.
    func referenceDate(for month: Date) -> Date {
        guard month < currentMonth, let end = calendar.dateInterval(of: .month, for: month)?.end else { return now }
        return end.addingTimeInterval(-0.001)
    }

    /// Los de ese mes y los de los meses anteriores con los que se compara.
    func movements(for month: Date) -> [Movement] {
        (0...6).flatMap { offset -> [Movement] in
            guard let date = calendar.date(byAdding: .month, value: -offset, to: month) else { return [] }
            return movementsByMonth[date, default: []]
        }
    }
}
