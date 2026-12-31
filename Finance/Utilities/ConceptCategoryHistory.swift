//
//  ConceptCategoryHistory.swift
//  Finance
//

import Foundation

/// Última categoría usada con cada concepto. No distingue mayúsculas, acentos ni signos.
struct ConceptCategoryHistory {
    private let categories: [String: MovementCategory]

    /// `movements` va del más reciente al más antiguo.
    init(movements: [Movement], type: MovementType) {
        var seenConcepts: Set<String> = []
        var categories: [String: MovementCategory] = [:]
        for movement in movements where movement.type == type {
            // Los conceptos se repiten mucho: cada uno se normaliza una sola vez.
            let concept = movement.concept
            guard !seenConcepts.contains(concept), let category = movement.category else { continue }
            seenConcepts.insert(concept)
            guard let key = WalletCategoryMatcher.normalizedMerchant(concept), categories[key] == nil else { continue }
            categories[key] = category
        }
        self.categories = categories
    }

    func category(for concept: String) -> MovementCategory? {
        WalletCategoryMatcher.normalizedMerchant(concept).flatMap { categories[$0] }
    }
}
