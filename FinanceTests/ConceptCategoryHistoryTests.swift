//
//  ConceptCategoryHistoryTests.swift
//  FinanceTests
//

import Foundation
import Testing
@testable import Finance

@MainActor
struct ConceptCategoryHistoryTests {
    private let food = MovementCategory(name: "Supermercado")
    private let leisure = MovementCategory(name: "Ocio")
    private let salary = MovementCategory(name: "Nómina")

    private func movement(_ concept: String, _ category: MovementCategory?, type: MovementType = .expense) -> Movement {
        Movement(concept: concept, amount: 1, type: type, category: category)
    }

    @Test func reusesTheLatestCategory() {
        let history = ConceptCategoryHistory(movements: [
            movement("Café Central", nil),
            movement("CAFE CENTRAL", leisure),
            movement("Café Central", food)
        ], type: .expense)
        #expect(history.category(for: " café  central ")?.id == leisure.id)
    }

    @Test func onlyMatchesTheWholeConcept() {
        let history = ConceptCategoryHistory(movements: [movement("Mercadona", food)], type: .expense)
        #expect(history.category(for: "Mercadona")?.id == food.id)
        for concept in ["Merca", "Mercadona online", "", "  "] {
            #expect(history.category(for: concept) == nil, "«\(concept)»")
        }
    }

    @Test func keepsExpensesAndIncomeApart() {
        let movements = [movement("Empresa", salary, type: .income), movement("Empresa", food)]
        #expect(ConceptCategoryHistory(movements: movements, type: .expense).category(for: "empresa")?.id == food.id)
        #expect(ConceptCategoryHistory(movements: movements, type: .income).category(for: "empresa")?.id == salary.id)
    }
}
