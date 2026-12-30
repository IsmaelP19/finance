//
//  CategoryDeletionService.swift
//  Finance
//

import Foundation
import SwiftData

enum CategoryDeletionService {
    /// Borra una categoría y deja sin ella todo lo que la usaba. Los recurrentes y las líneas
    /// del presupuesto no tienen relación inversa: SwiftData no los limpia por su cuenta y la
    /// app se cerraría al leerlos.
    @MainActor
    static func delete(_ category: MovementCategory, in modelContext: ModelContext) throws {
        let id = category.id
        do {
            for rule in try modelContext.fetch(FetchDescriptor<RecurringMovement>()) where rule.category?.id == id {
                rule.category = nil
            }
            for item in try modelContext.fetch(FetchDescriptor<BudgetItem>()) where item.category?.id == id {
                item.category = nil
            }
            modelContext.delete(category)
            try modelContext.save()
        } catch {
            modelContext.rollback()
            throw error
        }
    }
}
