//
//  SubscriptionTests.swift
//  FinanceTests
//

import Foundation
import SwiftData
import Testing
@testable import Finance

/// Datos inventados.
@MainActor
struct SubscriptionTests {
    private let calendar = RecurringMovementService.recurrenceCalendar
    private let context: ModelContext
    private let account = BankAccount(name: "Diario", accountType: .checking, balance: 500)
    private var now: Date { day(2027, 1, 15) }

    init() throws {
        let schema = Schema([
            Bank.self, BankAccount.self, MovementCategory.self, Movement.self,
            InvestmentSnapshot.self, RecurringMovement.self, Budget.self, BudgetItem.self, Debt.self
        ])
        context = ModelContext(try ModelContainer(
            for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)]
        ))
        context.insert(account)
    }

    @Test(arguments: [
        (RecurringMovementFrequency.weekly, Decimal(520)), (.monthly, 120), (.bimonthly, 60),
        (.quarterly, 40), (.semiannual, 20), (.yearly, 10)
    ])
    func costsAreComparable(frequency: RecurringMovementFrequency, yearly: Decimal) {
        #expect(SubscriptionService.yearlyCost(of: 10, frequency: frequency) == yearly)
    }

    @Test func onlyLiveMarkedExpensesCount() {
        let music = rule("Música", 10, from: day(2026, 3, 20))
        let cloud = rule("Nube", 60, from: day(2026, 5, 2), frequency: .yearly)
        rule("Sin marcar", 10, from: day(2026, 3, 20)).isSubscription = false
        rule("Terminada", 10, from: day(2026, 3, 20)).endDate = day(2026, 12, 31)
        rule("Pausada", 10, from: day(2026, 3, 20)).isActive = false
        rule("Cuota", 10, from: day(2026, 3, 20)).debtId = UUID()
        rule("Ingreso", 10, from: day(2026, 3, 20)).type = .income

        let result = subscriptions()
        #expect(result.map(\.concept) == ["Música", "Nube"])
        #expect(result.map(\.id) == [music.id, cloud.id])
        #expect(result.map(\.nextDate) == [day(2027, 1, 20), day(2027, 5, 2)])
        #expect(result.last?.monthlyCost == 5)
    }

    @Test func nextDateSkipsConfirmedAndOmittedPayments() {
        let music = rule("Música", 10, from: day(2026, 12, 15))
        #expect(subscriptions().first?.nextDate == now)
        pay(music, 10, on: now)
        #expect(subscriptions().first?.nextDate == day(2027, 2, 15))
        music.skippedOccurrenceDates = [day(2027, 2, 15)]
        #expect(subscriptions().first?.nextDate == day(2027, 3, 15))
    }

    @Test func historyFollowsARuleSplitByAPriceChange() throws {
        let old = rule("Vídeo", 8, from: day(2026, 9, 5))
        pay(old, 8, on: day(2026, 9, 5))
        pay(old, 8.2, on: day(2026, 10, 5))
        let future = RecurringMovementService.ruleForFutureChanges(
            from: old, boundaryDate: day(2026, 11, 5), movements: [], in: context
        )
        future.amount = 11
        #expect(future.isSubscription)
        pay(future, 11, on: day(2026, 11, 5))

        let video = try #require(subscriptions().first)
        #expect(video.payments.map(\.amount) == [11, 8.2, 8])
        // 8 → 8,20 es ruido; 8,20 → 11 es una subida.
        #expect(video.payments.map(\.raisedFrom) == [8.2, nil, nil])
        #expect(video.recentRaise?.date == day(2026, 11, 5))
        #expect(video.duplicates.isEmpty)
        #expect(video.yearlyCost == 132)
    }

    @Test func smallOldOrIncomparableChangesAreNotRecentRaises() {
        let cheap = rule("Barata", 1.4, from: day(2026, 11, 1))
        pay(cheap, 1, on: day(2026, 11, 1))
        pay(cheap, 1.4, on: day(2026, 12, 1))
        let old = rule("Antigua", 10, from: day(2025, 1, 1))
        pay(old, 5, on: day(2025, 1, 1))
        pay(old, 10, on: day(2025, 2, 1))
        let monthly = rule("Cambio", 5, from: day(2026, 10, 1))
        monthly.endDate = day(2026, 10, 31)
        pay(monthly, 5, on: day(2026, 10, 1))
        pay(rule("Cambio", 50, from: day(2026, 11, 1), frequency: .yearly), 50, on: day(2026, 11, 1))
        let promo = rule("Promoción", 5, from: day(2026, 10, 1))
        pay(promo, 5, on: day(2026, 10, 1))
        pay(promo, 9, on: day(2026, 11, 1))
        pay(promo, 5, on: day(2026, 12, 1))
        #expect(subscriptions().count == 4)
        #expect(subscriptions().allSatisfy { $0.recentRaise == nil })
    }

    @Test func sharedSubscriptionsCountOnlyYourPart() throws {
        let music = rule("Música", 20, from: day(2026, 9, 1))
        pay(music, 20, own: 4, on: day(2026, 9, 1))
        var result = try #require(subscriptions().first)
        #expect(result.isShared && result.ownAmount == 4 && result.amount == 20)
        #expect(result.yearlyCost == 48 && result.yearlyCharge == 240)

        // Recién confirmado y sin repartir: sigue siendo compartida.
        pay(music, 20, on: day(2026, 10, 1))
        #expect(subscriptions().first?.ownAmount == 4)
        // Al subir el precio se mantiene la proporción.
        music.amount = 25
        #expect(subscriptions().first?.ownAmount == 5)
        // Dos seguidos sin repartir: ya no se comparte.
        pay(music, 25, on: day(2026, 11, 1))
        result = try #require(subscriptions().first)
        #expect(!result.isShared && result.ownAmount == 25)
    }

    @Test func duplicatesAreFlaggedAndCountedOnce() throws {
        let original = rule("Cine", 50, from: day(2026, 5, 25), frequency: .yearly)
        let copy = rule(" CINÉ ", 49, from: day(2027, 5, 24), frequency: .yearly)
        let result = subscriptions()
        #expect(result.count == 1)
        #expect(result.first?.id == original.id)
        #expect(result.first?.yearlyCost == 50)
        #expect(result.first?.duplicates.map(\.id) == [copy.id])
        #expect(result.first?.duplicates.first?.nextDate == day(2027, 5, 24))

        let other = BankAccount(name: "Otra", accountType: .checking, balance: 0)
        context.insert(other)
        copy.account = other
        #expect(subscriptions().count == 2)
    }

    @Test func suggestsTheSubscriptionsCategory() {
        let category = MovementCategory(name: "Suscripciones")
        context.insert(category)
        let music = rule("Música", 10, from: day(2026, 3, 20))
        music.category = category
        let gym = rule("Gimnasio", 30, from: day(2026, 3, 20))
        let candidates = SubscriptionService.candidates(in: [music, gym], now: now, calendar: calendar)
        #expect(candidates.map(\.id) == [gym.id, music.id])
        #expect(SubscriptionService.suggested(in: candidates).map(\.id) == [music.id])
    }

    @Test func onlyYearlyRenewalsAreAnnouncedAWeekBefore() throws {
        _ = rule("Música", 10, from: day(2026, 3, 20))
        _ = rule("Dominio", 12, from: day(2026, 2, 10), frequency: .yearly)
        func reminders(amounts: Bool, at date: Date) -> [CalendarReminder] {
            SubscriptionRenewalReminderService.reminders(
                for: subscriptions(), hour: 9, minute: 30, showsAmounts: amounts, currencyCode: "EUR",
                now: date, calendar: calendar
            )
        }
        let reminder = try #require(reminders(amounts: false, at: now).first)
        #expect(reminders(amounts: false, at: now).count == 1)
        #expect(reminder.fireDate == calendar.date(bySettingHour: 9, minute: 30, second: 0, of: day(2027, 2, 3)))
        #expect(reminder.dayKey == "2027-02-10")
        #expect(reminder.title == "Dominio se renueva pronto")
        #expect(reminder.body == "El 10 de febrero se renueva. Si no la quieres, aún puedes cancelarla.")
        #expect(try #require(reminders(amounts: true, at: now).first).body.contains("12,00"))
        #expect(reminders(amounts: false, at: day(2027, 2, 4)).isEmpty)
    }

    @Test func backupKeepsTheMarkAndOldOnesDefaultToFalse() throws {
        let music = rule("Música", 10, from: day(2026, 3, 20))
        let data = try JSONEncoder().encode(RecurringMovementDTO(from: music))
        #expect(try JSONDecoder().decode(RecurringMovementDTO.self, from: data).toModel().isSubscription)
        var json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        json["isSubscription"] = nil
        let old = try JSONSerialization.data(withJSONObject: json)
        #expect(try !JSONDecoder().decode(RecurringMovementDTO.self, from: old).toModel().isSubscription)
    }

    @Test func exportedFileIncludesTheMark() throws {
        _ = rule("Música", 10, from: day(2026, 3, 20))
        try context.save()
        let data = try DataExportService.fetchSnapshot(in: context)
        let url = try DataExportService.exportData(
            banks: data.banks, accounts: data.accounts, categories: data.categories,
            movements: data.movements, investmentSnapshots: data.investmentSnapshots,
            recurringMovements: data.recurringMovements, budgets: data.budgets, debts: data.debts
        )
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(try String(contentsOf: url, encoding: .utf8).contains("\"isSubscription\""))
    }

    // MARK: - Ayudas

    private func subscriptions() -> [Subscription] {
        let rules = (try? context.fetch(FetchDescriptor<RecurringMovement>())) ?? []
        let movements = (try? context.fetch(FetchDescriptor<Movement>())) ?? []
        return SubscriptionService.subscriptions(rules: rules, movements: movements, now: now, calendar: calendar)
    }

    @discardableResult
    private func rule(
        _ concept: String, _ amount: Decimal, from start: Date, frequency: RecurringMovementFrequency = .monthly
    ) -> RecurringMovement {
        let rule = RecurringMovement(
            concept: concept, amount: amount, type: .expense, frequency: frequency,
            dayOfMonth: calendar.component(.day, from: start), startDate: start, account: account, isSubscription: true
        )
        context.insert(rule)
        return rule
    }

    private func pay(_ rule: RecurringMovement, _ amount: Decimal, own: Decimal? = nil, on date: Date) {
        let movement = Movement(concept: rule.concept, amount: amount, type: .expense, occurredAt: date, account: account)
        movement.personalAmount = own
        movement.recurringRuleId = rule.id
        movement.recurringScheduledAt = date
        context.insert(movement)
    }

    private func day(_ year: Int, _ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day))!
    }
}
