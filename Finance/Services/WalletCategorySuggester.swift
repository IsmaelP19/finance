//
//  WalletCategorySuggester.swift
//  Finance
//

import Foundation
import SwiftData

/// Suggests a category for a Wallet payment without loading anything at app launch.
enum WalletCategorySuggester {
    static let historyLimit = 400
    static let maximumModelCategories = 40

    @MainActor
    static func suggest(
        merchant: String?,
        in context: ModelContext,
        model: (any WalletMerchantCategoryModeling)? = nil,
        modelTimeout: Duration = .seconds(8)
    ) async -> MovementCategory? {
        guard let normalized = WalletCategoryMatcher.normalizedMerchant(merchant) else { return nil }
        let samples = (try? recentExpenseSamples(in: context)) ?? []
        if let categoryID = WalletCategoryMatcher.preferredCategoryID(
            forNormalizedMerchant: normalized,
            samples: samples
        ), let category = category(id: categoryID, in: context) {
            return category
        }

        let categories = (try? context.fetch(FetchDescriptor<MovementCategory>())) ?? []
        let allowed = allowedCategoryNames(from: categories)
        guard !allowed.isEmpty else { return nil }

        let displayMerchant = merchant?.trimmingCharacters(in: .whitespacesAndNewlines) ?? normalized
        guard let suggestedName = await modelName(
            model: model ?? SystemWalletCategoryModel(),
            merchant: displayMerchant,
            allowedNames: allowed,
            timeout: modelTimeout
        ) else { return nil }

        let suggestedKey = WalletCategoryMatcher.normalizedMerchant(suggestedName)
        return categories.first {
            WalletCategoryMatcher.normalizedMerchant($0.name) == suggestedKey
        }
    }

    @MainActor
    private static func recentExpenseSamples(in context: ModelContext) throws -> [WalletExpenseCategorySample] {
        var descriptor = FetchDescriptor<Movement>(
            predicate: #Predicate { $0.typeRaw == "expense" },
            sortBy: [SortDescriptor(\.occurredAt, order: .reverse)]
        )
        descriptor.fetchLimit = historyLimit
        return try context.fetch(descriptor).compactMap { movement in
            guard let category = movement.category else { return nil }
            return WalletExpenseCategorySample(
                concept: movement.concept,
                categoryID: category.id,
                occurredAt: movement.occurredAt
            )
        }
    }

    @MainActor
    private static func category(id: UUID, in context: ModelContext) -> MovementCategory? {
        var descriptor = FetchDescriptor<MovementCategory>(
            predicate: #Predicate { $0.id == id }
        )
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }

    private static func allowedCategoryNames(from categories: [MovementCategory]) -> [String] {
        var seen: Set<String> = []
        var names: [String] = []
        for category in categories {
            let name = category.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let key = WalletCategoryMatcher.normalizedMerchant(name), seen.insert(key).inserted else {
                continue
            }
            names.append(name)
            if names.count == maximumModelCategories { break }
        }
        return names
    }

    /// Leaves the main actor while the model runs and stops waiting after the timeout.
    /// The tasks are unstructured on purpose: a task group would wait for a model that
    /// ignores cancellation, making the timeout ineffective.
    private nonisolated static func modelName(
        model: any WalletMerchantCategoryModeling,
        merchant: String,
        allowedNames: [String],
        timeout: Duration
    ) async -> String? {
        let (results, continuation) = AsyncStream.makeStream(of: String?.self)
        let work = Task.detached {
            continuation.yield(await model.categoryName(forMerchant: merchant, allowedNames: allowedNames))
            continuation.finish()
        }
        let timer = Task.detached {
            try? await Task.sleep(for: timeout)
            continuation.finish()
        }
        defer {
            work.cancel()
            timer.cancel()
        }
        for await name in results { return name }
        return nil
    }
}
