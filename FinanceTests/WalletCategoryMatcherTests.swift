//
//  WalletCategoryMatcherTests.swift
//  FinanceTests
//

import Foundation
import SwiftData
import Testing
@testable import Finance

struct WalletCategoryMatcherTests {
    @Test func normalizedMerchantIgnoresCaseAccentsAndPunctuation() {
        #expect(WalletCategoryMatcher.normalizedMerchant("  Café  Central, S.A. ") == "cafe central s a")
        #expect(WalletCategoryMatcher.normalizedMerchant("CAFE CENTRAL S.A.") == "cafe central s a")
        #expect(WalletCategoryMatcher.normalizedMerchant("   ") == nil)
        #expect(WalletCategoryMatcher.normalizedMerchant(nil) == nil)
    }

    @Test func preferredCategoryFollowsTheLatestPaymentAtThatMerchant() {
        let food = UUID()
        let transport = UUID()
        let samples = [
            WalletExpenseCategorySample(
                concept: "Cafe Central",
                categoryID: food,
                occurredAt: Date(timeIntervalSince1970: 10)
            ),
            WalletExpenseCategorySample(
                concept: "Otro comercio",
                categoryID: transport,
                occurredAt: Date(timeIntervalSince1970: 30)
            ),
            WalletExpenseCategorySample(
                concept: "CAFÉ CENTRAL",
                categoryID: transport,
                occurredAt: Date(timeIntervalSince1970: 20)
            )
        ]

        let merchant = WalletCategoryMatcher.normalizedMerchant("cafe central")
        #expect(WalletCategoryMatcher.preferredCategoryID(
            forNormalizedMerchant: merchant!,
            samples: samples
        ) == transport)
        #expect(WalletCategoryMatcher.preferredCategoryID(
            forNormalizedMerchant: "desconocido",
            samples: samples
        ) == nil)
    }

    @Test @MainActor func knownMerchantReusesItsCategoryWithoutCallingTheModel() async throws {
        let context = try makeContext()
        let account = BankAccount(name: "Cuenta", accountType: .checking, balance: 100)
        let food = MovementCategory(name: "Alimentación")
        let transport = MovementCategory(name: "Transporte")
        context.insert(account)
        context.insert(food)
        context.insert(transport)
        context.insert(Movement(
            concept: "Mercadona",
            amount: 10,
            type: .expense,
            occurredAt: Date(timeIntervalSince1970: 10),
            account: account,
            category: food
        ))
        context.insert(Movement(
            concept: "Mercadona",
            amount: 20,
            type: .income,
            occurredAt: Date(timeIntervalSince1970: 50),
            account: account,
            category: transport
        ))
        try context.save()

        let model = ScriptedWalletCategoryModel(result: "Transporte")
        let category = await WalletCategorySuggester.suggest(
            merchant: " mercadona ",
            in: context,
            model: model
        )

        #expect(category?.id == food.id)
        #expect(model.calls == 0)
    }

    @Test @MainActor func newMerchantUsesTheModelOnlyWhenTheNameExists() async throws {
        let context = try makeContext()
        let food = MovementCategory(name: "Alimentación")
        context.insert(food)
        try context.save()

        let matching = ScriptedWalletCategoryModel(result: "alimentacion")
        let category = await WalletCategorySuggester.suggest(
            merchant: "Panadería Norte",
            in: context,
            model: matching
        )
        #expect(category?.id == food.id)
        #expect(matching.calls == 1)

        let unknown = ScriptedWalletCategoryModel(result: "Ocio")
        let missing = await WalletCategorySuggester.suggest(
            merchant: "Panadería Norte",
            in: context,
            model: unknown
        )
        #expect(missing == nil)
        #expect(unknown.calls == 1)
    }

    @Test @MainActor func slowModelDoesNotBlockTheSuggestion() async throws {
        let context = try makeContext()
        context.insert(MovementCategory(name: "Alimentación"))
        try context.save()

        let model = ScriptedWalletCategoryModel(result: "Alimentación", delay: .seconds(2))
        let clock = ContinuousClock()
        let started = clock.now
        let category = await WalletCategorySuggester.suggest(
            merchant: "Comercio nuevo",
            in: context,
            model: model,
            modelTimeout: .milliseconds(200)
        )

        #expect(category == nil)
        #expect(clock.now - started < .seconds(1))
    }

    @Test @MainActor func modelIgnoringCancellationDoesNotOutliveTheTimeout() async throws {
        let context = try makeContext()
        context.insert(MovementCategory(name: "Alimentación"))
        try context.save()

        let clock = ContinuousClock()
        let started = clock.now
        let category = await WalletCategorySuggester.suggest(
            merchant: "Comercio nuevo",
            in: context,
            model: WalletCategoryModelStub {
                await withCheckedContinuation { continuation in
                    DispatchQueue.global().asyncAfter(deadline: .now() + 3) { continuation.resume() }
                }
                return "Alimentación"
            },
            modelTimeout: .milliseconds(200)
        )

        #expect(category == nil)
        #expect(clock.now - started < .seconds(1))
    }

    @Test @MainActor func walletExpenseIsSavedBeforeTheCategoryIsRequested() async throws {
        let (context, account) = try makeWalletContext()
        let container = context.container
        let result = try await register(in: context, account: account, model: WalletCategoryModelStub {
            await MainActor.run {
                let saved = try? ModelContext(container).fetch(FetchDescriptor<Movement>())
                #expect(saved?.count == 1)
                #expect(saved?.first?.category == nil)
                #expect(saved?.first?.account?.balance == Decimal(string: "87.50"))
            }
            return "Alimentación"
        })

        #expect(result.category?.name == "Alimentación")
        let saved = try ModelContext(container).fetch(FetchDescriptor<Movement>())
        #expect(saved.count == 1)
        #expect(saved.first?.category?.name == "Alimentación")
        #expect(saved.first?.resultingBalance == Decimal(string: "87.50"))
        #expect(saved.first?.account?.balance == Decimal(string: "87.50"))
    }

    @Test @MainActor func walletExpenseSurvivesWithoutASuggestion() async throws {
        let (context, account) = try makeWalletContext()
        let result = try await register(in: context, account: account, model: WalletCategoryModelStub { nil })

        #expect(result.category == nil)
        let saved = try ModelContext(context.container).fetch(FetchDescriptor<Movement>())
        #expect(saved.count == 1)
        #expect(saved.first?.category == nil)
    }

    @Test @MainActor func suggestionRespectsChangesMadeWhileItWasRunning() async throws {
        let (context, account) = try makeWalletContext()
        let container = context.container
        let edited = try await register(in: context, account: account, model: WalletCategoryModelStub {
            await MainActor.run {
                let other = ModelContext(container)
                let movement = try? other.fetch(FetchDescriptor<Movement>()).first
                let categories = try? other.fetch(FetchDescriptor<MovementCategory>())
                movement?.category = categories?.first { $0.name == "Transporte" }
                try? other.save()
            }
            return "Alimentación"
        })
        #expect(edited.category?.name == "Transporte")

        let (secondContext, secondAccount) = try makeWalletContext()
        let secondContainer = secondContext.container
        let deleted = try await register(in: secondContext, account: secondAccount, model: WalletCategoryModelStub {
            await MainActor.run {
                let other = ModelContext(secondContainer)
                if let movement = try? other.fetch(FetchDescriptor<Movement>()).first { other.delete(movement) }
                try? other.save()
            }
            return "Alimentación"
        })
        #expect(deleted.category == nil)
        #expect(try ModelContext(secondContainer).fetchCount(FetchDescriptor<Movement>()) == 0)
    }

    @MainActor private func makeWalletContext() throws -> (ModelContext, BankAccount) {
        let context = try makeContext()
        let account = BankAccount(name: "Cuenta", accountType: .checking, balance: 100)
        context.insert(account)
        context.insert(MovementCategory(name: "Alimentación"))
        context.insert(MovementCategory(name: "Transporte"))
        try context.save()
        return (context, account)
    }

    @MainActor private func register(
        in context: ModelContext, account: BankAccount, model: WalletCategoryModelStub
    ) async throws -> (movement: Movement, category: MovementCategory?) {
        try await RegisterWalletExpenseIntent.registerThenCategorize(
            amount: Decimal(string: "12.50")!, currencyCode: "EUR", accountID: account.id,
            merchant: "Comercio nuevo", in: context, appCurrencyCode: "EUR", model: model
        )
    }

    @Test @MainActor func blankMerchantSkipsHistoryAndTheModel() async throws {
        let context = try makeContext()
        context.insert(MovementCategory(name: "Alimentación"))
        try context.save()
        let model = ScriptedWalletCategoryModel(result: "Alimentación")

        let category = await WalletCategorySuggester.suggest(merchant: "  ", in: context, model: model)

        #expect(category == nil)
        #expect(model.calls == 0)
    }

    @MainActor private func makeContext() throws -> ModelContext {
        let schema = Schema([
            Bank.self, BankAccount.self, MovementCategory.self, Movement.self,
            InvestmentSnapshot.self, RecurringMovement.self, Budget.self, BudgetItem.self, Debt.self
        ])
        let container = try ModelContainer(
            for: schema,
            configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)]
        )
        let context = ModelContext(container)
        context.autosaveEnabled = false
        return context
    }
}

private struct WalletCategoryModelStub: WalletMerchantCategoryModeling {
    let body: @Sendable () async -> String?

    func categoryName(forMerchant merchant: String, allowedNames: [String]) async -> String? {
        await body()
    }
}

private final class ScriptedWalletCategoryModel: WalletMerchantCategoryModeling, @unchecked Sendable {
    var result: String?
    var delay: Duration
    private let lock = NSLock()
    private var callCount = 0

    init(result: String?, delay: Duration = .zero) {
        self.result = result
        self.delay = delay
    }

    var calls: Int {
        lock.lock()
        defer { lock.unlock() }
        return callCount
    }

    func categoryName(forMerchant merchant: String, allowedNames: [String]) async -> String? {
        lock.lock()
        callCount += 1
        lock.unlock()
        if delay > .zero {
            try? await Task.sleep(for: delay)
        }
        return result
    }
}
