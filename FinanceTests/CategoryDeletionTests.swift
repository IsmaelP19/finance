import Foundation
import SwiftData
import Testing
@testable import Finance

@MainActor
struct CategoryDeletionTests {
    private func makeContainer(at url: URL) throws -> ModelContainer {
        let schema = Schema([
            Bank.self, BankAccount.self, MovementCategory.self, Movement.self, InvestmentSnapshot.self,
            RecurringMovement.self, Budget.self, BudgetItem.self, Debt.self
        ])
        return try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, url: url)])
    }

    private func temporaryStore() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("test.store")
    }

    /// Una categoría usada por un gasto, un recurrente y una línea del presupuesto.
    private func seed(_ context: ModelContext) throws -> MovementCategory {
        let category = MovementCategory(name: "Prueba")
        let other = MovementCategory(name: "Otra")
        context.insert(category)
        context.insert(other)
        for current in [category, other] {
            context.insert(Movement(concept: "Gasto", amount: 10, type: .expense, category: current))
            context.insert(RecurringMovement(
                concept: "Recurrente", amount: 5, type: .expense, dayOfMonth: 1, startDate: Date(), category: current
            ))
            context.insert(BudgetItem(allocatedAmount: 20, category: current))
        }
        try context.save()
        return category
    }

    private func expectOnlyOtherCategoryRemains(at url: URL) throws {
        let context = ModelContext(try makeContainer(at: url))
        #expect(try context.fetch(FetchDescriptor<MovementCategory>()).map(\.name) == ["Otra"])
        let movements = try context.fetch(FetchDescriptor<Movement>()).map { $0.category?.name }
        let rules = try context.fetch(FetchDescriptor<RecurringMovement>()).map { $0.category?.name }
        let items = try context.fetch(FetchDescriptor<BudgetItem>()).map { $0.category?.name }
        for names in [movements, rules, items] {
            #expect(names.count == 2)
            #expect(names.compactMap { $0 } == ["Otra"])
        }
    }

    @Test func deletingClearsEveryReference() throws {
        let url = try temporaryStore()
        let context = ModelContext(try makeContainer(at: url))
        try CategoryDeletionService.delete(seed(context), in: context)
        try expectOnlyOtherCategoryRemains(at: url)
    }

    @Test func repairFixesReferencesBrokenByOlderVersions() throws {
        let url = try temporaryStore()
        do {
            let context = ModelContext(try makeContainer(at: url))
            context.delete(try seed(context))
            try context.save()
        }
        DataIntegrityRepairService.repairStore(at: url)
        try expectOnlyOtherCategoryRemains(at: url)
    }
}
