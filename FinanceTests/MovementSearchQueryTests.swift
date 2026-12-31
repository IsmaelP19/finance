//
//  MovementSearchQueryTests.swift
//  FinanceTests
//

import Foundation
import Testing
@testable import Finance

@MainActor
struct MovementSearchQueryTests {
    private func movement(
        concept: String = "Cena con amigos",
        amount: Decimal = 1234.56,
        type: MovementType = .expense,
        category: MovementCategory? = nil,
        account: BankAccount? = BankAccount(name: "Cuenta diaria", bank: Bank(name: "Banco Aurora"), accountType: .checking),
        destination: BankAccount? = BankAccount(name: "Ahorro", accountType: .savings)
    ) throws -> Movement {
        let date = try #require(Calendar.current.date(from: DateComponents(year: 2026, month: 3, day: 5, hour: 21, minute: 30)))
        return Movement(
            concept: concept, amount: amount, type: type, occurredAt: date,
            account: account, destinationAccount: destination, category: category, notes: "Cumpleaños de Lucía"
        )
    }

    private func matches(_ text: String, _ movement: Movement) -> Bool {
        MovementSearchQuery(text).matches(movement, currencyCode: "EUR")
    }

    @Test func findsTextIgnoringCaseAndAccents() throws {
        let category = MovementCategory(name: "Ocio nocturno", icon: .bag, color: .blue)
        let movement = try movement(category: category)
        for text in ["", "  ", "CENA", "lucia", "cumpleanos", "gasto", "nocturno", "diaria", "aurora", "ahorro", "sin banco"] {
            #expect(matches(text, movement), "\(text)")
        }
        #expect(!matches("zzzz", movement))
    }

    @Test func findsDates() throws {
        let movement = try movement()
        for text in ["5 mar 2026", "mar", "5 de marzo", "marzo de 2026", "de marzo de", "2026", "21:30", "2026, 21"] {
            #expect(matches(text, movement), "\(text)")
        }
        #expect(!matches("abril", movement))
        #expect(!matches("6 de marzo", movement))
    }

    @Test func findsAmounts() throws {
        let movement = try movement()
        for text in ["1.234,56", "234,5", "-1.234", ",56"] {
            #expect(matches(text, movement), "\(text)")
        }
        #expect(!matches("999,99", movement))
    }

    @Test func findsMovementsWithoutAccount() throws {
        let movement = try movement(account: nil)
        #expect(matches("cuenta eliminada", movement))
    }

    /// La versión rápida debe encontrar lo mismo que comparar todos los textos.
    @Test func agreesWithComparingEveryText() throws {
        let sample = [
            try movement(),
            try movement(concept: "Nómina", amount: 2180, type: .income, destination: nil),
            try movement(concept: "Café 5 €", amount: 3.2, account: nil, destination: nil)
        ]
        func normalized(_ text: String) -> String {
            text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        for movement in sample {
            let texts = [
                movement.concept, movement.notes, movement.type.displayName, movement.category?.name ?? "",
                movement.account?.name ?? "Cuenta eliminada", movement.account?.bankDisplayName ?? "",
                movement.destinationAccount?.name ?? "Cuenta eliminada", movement.destinationAccount?.bankDisplayName ?? "",
                movement.occurredAt.asSpanishShortDate(), movement.occurredAt.asSpanishDateTime(),
                movement.amount.asCurrency(code: "EUR"), movement.amount.asEditableAmount(),
                movement.signedAmount.asEditableAmount()
            ].map(normalized)
            // Todos los fragmentos posibles de sus propios textos, más algunos ajenos.
            var queries = Set(["zz", "m d", "1a", "€ d", "-", ":", "ene"])
            for text in texts {
                let characters = Array(text)
                for start in characters.indices {
                    for length in 1...4 where start + length <= characters.count {
                        queries.insert(String(characters[start..<(start + length)]))
                    }
                }
            }
            for query in queries {
                let text = normalized(query)
                let expected = text.isEmpty || texts.contains { $0.contains(text) }
                #expect(matches(query, movement) == expected, "«\(query)» en \(movement.concept)")
            }
        }
    }
}
