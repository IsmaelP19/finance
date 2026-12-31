//
//  MovementSearchQuery.swift
//  Finance
//

import Foundation

/// Texto buscado en Movimientos, preparado una vez para compararlo con cada movimiento.
///
/// Los textos se comprueban de menos a más costosos: dar formato a fechas e importes
/// solo se hace si lo escrito puede aparecer en ellos.
struct MovementSearchQuery {
    private let text: String
    private let hasLetters: Bool
    private let canMatchDate: Bool

    init(_ text: String) {
        let normalized = Self.normalized(text)
        self.text = normalized
        hasLetters = normalized.contains(where: \.isLetter)
        canMatchDate = normalized
            .split { !$0.isLetter }
            .allSatisfy { word in Self.dateWords.contains { $0.contains(word) } }
    }

    var isEmpty: Bool { text.isEmpty }

    func matches(_ movement: Movement, currencyCode: String) -> Bool {
        if isEmpty || contains(movement.concept) || contains(movement.notes) || contains(movement.type.displayName) {
            return true
        }
        if let category = movement.category, contains(category.name) { return true }
        if matches(movement.account) || matches(movement.destinationAccount) { return true }

        if canMatchDate {
            let date = movement.occurredAt
            if contains(date.asSpanishShortDate()) || contains(date.asSpanishDateTime()) { return true }
        }
        // Un importe con su símbolo no lleva letras.
        guard !hasLetters else { return false }
        return contains(movement.amount.asCurrency(code: currencyCode))
            || contains(movement.amount.asEditableAmount())
            || contains(movement.signedAmount.asEditableAmount())
    }

    private func matches(_ account: BankAccount?) -> Bool {
        guard let account else { return contains("Cuenta eliminada") }
        return contains(account.name) || contains(account.bankDisplayName)
    }

    private func contains(_ candidate: String) -> Bool {
        !candidate.isEmpty && Self.normalized(candidate).contains(text)
    }

    private static func normalized(_ text: String) -> String {
        text
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Todas las palabras que puede contener una fecha con formato.
    private static let dateWords: [String] = {
        let formatter = AppDateFormatter.spanishShortDate
        let months = [
            formatter.monthSymbols, formatter.standaloneMonthSymbols,
            formatter.shortMonthSymbols, formatter.shortStandaloneMonthSymbols
        ].compactMap { $0 }.flatMap { $0 }
        return (months + ["de"]).map { normalized($0) }
    }()
}
