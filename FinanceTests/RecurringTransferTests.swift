//
//  RecurringTransferTests.swift
//  FinanceTests
//

import Foundation
import SwiftData
import Testing
@testable import Finance

/// Datos inventados: 300 € al mes, el día 10, de «Nómina» a «Recibos».
@MainActor
struct RecurringTransferTests {
    private let calendar = RecurringMovementService.recurrenceCalendar

    // MARK: - Registro

    @Test func confirmingATransferMovesBothBalances() throws {
        let store = try makeStore(automatic: false)
        let movement = try RecurringMovementService.confirmOccurrence(
            rule: store.rule, dueDate: day(2027, 1, 10), amount: 300, applyToFuture: false,
            currencyCode: "EUR", in: store.context
        )
        #expect(movement.type == .transfer)
        #expect(movement.destinationAccount?.id == store.destination.id)
        #expect(movement.category == nil)
        #expect(store.source.balance == 700)
        #expect(store.destination.balance == 350)
    }

    @Test func transferToAnInvestmentAccountRaisesTheInvestedAmount() throws {
        let store = try makeStore(automatic: false)
        store.destination.accountType = .investment
        store.destination.investedAmount = 40
        _ = try RecurringMovementService.confirmOccurrence(
            rule: store.rule, dueDate: day(2027, 1, 10), amount: 300, applyToFuture: false,
            currencyCode: "EUR", in: store.context
        )
        #expect(store.destination.investedAmount == 340)
    }

    @Test func manualTransfersAreNeverRegisteredAlone() throws {
        let store = try makeStore(automatic: false)
        #expect(try register(store, now: day(2027, 3, 1)).registered.isEmpty)
        #expect(store.source.balance == 1000)
    }

    @Test func automaticTransfersAreRegisteredOnceWithTheirOwnDate() throws {
        let store = try makeStore()
        #expect(try register(store, now: day(2027, 1, 9)).registered.isEmpty)

        // Tres meses sin abrir la app: se anotan todas, cada una en su día.
        let outcome = try register(store, now: day(2027, 3, 20))
        #expect(outcome.registered.map { calendar.startOfDay(for: $0.occurredAt) }
            == [day(2027, 1, 10), day(2027, 2, 10), day(2027, 3, 10)])
        #expect(store.source.balance == 100)
        #expect(store.destination.balance == 950)

        #expect(try register(store, now: day(2027, 3, 20)).registered.isEmpty)
        #expect(store.source.balance == 100)
    }

    @Test func registersOnTheDueDayWithoutUsingAFutureTime() throws {
        let store = try makeStore()
        let now = calendar.date(byAdding: .hour, value: 7, to: day(2027, 1, 10))!
        #expect(try register(store, now: now).registered.first?.occurredAt == now)
    }

    @Test func similarManualTransferAsksInsteadOfDuplicating() throws {
        let store = try makeStore()
        let manual = try addManualTransfer(store, on: day(2027, 1, 12))

        let outcome = try register(store, now: day(2027, 1, 15))
        #expect(outcome.registered.isEmpty)
        let duplicate = try #require(outcome.possibleDuplicates.first)
        #expect(duplicate.movement.id == manual.id)
        #expect(store.source.balance == 1000)

        try AutomaticMovementService.link(duplicate, in: store.context)
        let after = try register(store, now: day(2027, 1, 15))
        #expect(after.registered.isEmpty && after.possibleDuplicates.isEmpty)
        #expect(store.source.balance == 1000)
    }

    @Test func distantOrDifferentTransfersAreNotDuplicates() throws {
        let store = try makeStore()
        _ = try addManualTransfer(store, on: day(2027, 1, 5))
        _ = try addManualTransfer(store, on: day(2027, 1, 10), amount: 299)
        #expect(try register(store, now: day(2027, 1, 15)).registered.count == 1)
    }

    @Test func deletedAutomaticTransferDoesNotComeBack() throws {
        let store = try makeStore()
        let movement = try #require(try register(store, now: day(2027, 1, 15)).registered.first)
        RecurringMovementService.skipAutomaticOccurrence(of: movement, rules: [store.rule], calendar: calendar)
        store.context.delete(movement)
        try store.context.save()
        #expect(try register(store, now: day(2027, 1, 15)).registered.isEmpty)
    }

    @Test func pausedOrArchivedTransfersAreNotRegistered() throws {
        let paused = try makeStore()
        try RecurringMovementService.pauseRecurrence(paused.rule, in: paused.context)
        #expect(try register(paused, now: day(2027, 3, 1)).registered.isEmpty)
        // Al reactivarla no se recuperan los meses en pausa.
        try RecurringMovementService.resumeRecurrence(paused.rule, in: paused.context, now: day(2027, 3, 1))
        #expect(try register(paused, now: day(2027, 3, 1)).registered.isEmpty)
        #expect(try register(paused, now: day(2027, 3, 10)).registered.count == 1)

        let archived = try makeStore()
        archived.destination.isArchived = true
        #expect(try register(archived, now: day(2027, 3, 1)).registered.isEmpty)
    }

    @Test func changingFutureTransfersKeepsDestinationAndDoesNotRepeatPastOnes() throws {
        let store = try makeStore()
        _ = try register(store, now: day(2027, 2, 15))
        let movements = try store.context.fetch(FetchDescriptor<Movement>())
        let future = RecurringMovementService.ruleForFutureChanges(
            from: store.rule, boundaryDate: day(2027, 2, 10), movements: movements, in: store.context
        )
        try store.context.save()
        #expect(future.id != store.rule.id)
        #expect(future.destinationAccount?.id == store.destination.id)
        #expect(future.registersAutomatically)
        #expect(try register(store, now: day(2027, 2, 15)).registered.isEmpty)
    }

    // MARK: - Avisos

    @Test func onlyManualTransfersAreAnnounced() throws {
        for automatic in [false, true] {
            let store = try makeStore(automatic: automatic)
            let payments = RecurringPaymentReminderService.unresolvedPayments(
                rules: [store.rule], confirmedMovements: [], leadDays: 1, now: day(2027, 1, 2)
            )
            #expect(payments.isEmpty == automatic)
            if let first = payments.first {
                let title = RecurringPaymentReminderService.reminders(
                    for: [first], settings: .init(isEnabled: true), currencyCode: "EUR", now: day(2027, 1, 2)
                ).first?.title
                #expect(title == "Mañana tienes 1 transferencia")
            }
        }
    }

    // MARK: - Copias

    @Test func backupKeepsDestinationAndMode() throws {
        let store = try makeStore()
        let url = try export(store.context)
        defer { try? FileManager.default.removeItem(at: url) }

        let restored = try makeContext()
        for mode in [DataExportService.ImportMode.replace, .merge] {
            _ = try DataExportService.importData(
                DataExportService.importData(from: url), into: restored, mode: mode, currencyCode: "EUR"
            )
            let rules = try restored.fetch(FetchDescriptor<RecurringMovement>())
            #expect(rules.count == 1)
            #expect(rules.first?.type == .transfer)
            #expect(rules.first?.destinationAccount?.name == "Recibos")
            #expect(rules.first?.autoRegisterFrom == day(2027, 1, 10))
        }
    }

    @Test func oldBackupsWithoutDestinationBecomeExpenses() throws {
        let store = try makeStore()
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        var json = try #require(
            try JSONSerialization.jsonObject(with: encoder.encode(RecurringMovementDTO(from: store.rule))) as? [String: Any]
        )
        json["destinationAccountId"] = nil
        json["autoRegisterFrom"] = nil
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let rule = try decoder.decode(
            RecurringMovementDTO.self, from: JSONSerialization.data(withJSONObject: json)
        ).toModel()
        #expect(rule.type == .expense)
        #expect(!rule.registersAutomatically)
    }

    // MARK: - Previsión

    @Test func forecastFindsWhatIsMissingAndWhen() throws {
        let store = try makeStore()
        store.rule.amount = 100
        let insurance = expense("Seguro", 200, on: day(2027, 1, 5), store)
        let rent = expense("Local", 90, on: day(2027, 1, 20), store)
        let forecasts = forecast(store, [store.rule, insurance, rent])

        // Recibos: 50 − 200 + 100 − 90 = −140, y la primera vez en negativo es el día 5.
        let bills = try #require(forecasts.first)
        #expect(bills.accountName == "Recibos")
        #expect(bills.entries.map(\.balanceAfter) == [-150, -50, -140])
        #expect(bills.shortfall == .init(amount: 150, date: day(2027, 1, 5)))
        // Nómina solo ve salir el traspaso.
        #expect(forecasts.last?.entries.map(\.amount) == [-100])
        #expect(forecasts.last?.shortfall == nil)
    }

    @Test func moneyArrivingTheSameDayAvoidsAFalseAlarm() throws {
        let store = try makeStore()
        let insurance = expense("Seguro", 320, on: day(2027, 1, 10), store)
        let bills = try #require(forecast(store, [insurance, store.rule]).first { $0.accountName == "Recibos" })
        #expect(bills.lowestBalance == 30)
        #expect(bills.shortfall == nil)
    }

    @Test func forecastIncludesRecentOverduePaymentsAndIgnoresConfirmedOnes() throws {
        let store = try makeStore()
        // Vencido el mes anterior, a dos días del cambio de mes.
        let overdue = expense("Seguro", 60, on: day(2026, 12, 30), store)
        let entry = try #require(forecast(store, [overdue]).first?.entries.first)
        #expect(entry.isOverdue)
        #expect(entry.date == day(2027, 1, 1))

        let confirmed = Movement(concept: "Seguro", amount: 60, type: .expense, occurredAt: day(2026, 12, 30), account: store.destination)
        confirmed.recurringRuleId = overdue.id
        confirmed.recurringScheduledAt = day(2026, 12, 30)
        let after = forecast(store, [overdue], confirmed: [confirmed])
        #expect(after.first?.entries.contains { $0.isOverdue } != true)
    }

    @Test func forecastCoversThirtyDaysAndSkipsInvestments() throws {
        let store = try makeStore()
        let last = expense("Último", 10, on: day(2027, 1, 31), store)
        let outside = expense("Fuera", 10, on: day(2027, 2, 1), store)
        #expect(forecast(store, [last, outside]).first?.entries.map(\.concept) == ["Último"])

        store.destination.accountType = .investment
        #expect(forecast(store, [last]).isEmpty)
    }

    @Test func shortfallReminderFiresThreeDaysBeforeAndHidesAmounts() throws {
        let store = try makeStore()
        let forecasts = forecast(store, [expense("Seguro", 200, on: day(2027, 1, 8), store)])
        func reminders(at now: Date) -> [BalanceShortfallReminderService.Reminder] {
            BalanceShortfallReminderService.reminders(
                for: forecasts, hour: 9, minute: 0, showsAmounts: false, currencyCode: "EUR",
                now: now, calendar: calendar
            )
        }
        let reminder = try #require(reminders(at: day(2027, 1, 1)).first)
        #expect(reminder.fireDate == calendar.date(byAdding: .hour, value: 9, to: day(2027, 1, 5)))
        #expect(reminder.dayKey == "2027-01-08")
        #expect(reminder.title == "Recibos se queda corta")
        #expect(reminder.body == "El 8 de enero no tendrá saldo para sus pagos.")
        #expect(reminders(at: day(2027, 1, 6)).isEmpty)
    }

    // MARK: - Ayudas

    private struct Store {
        let context: ModelContext
        let source: BankAccount
        let destination: BankAccount
        let rule: RecurringMovement
    }

    private func makeContext() throws -> ModelContext {
        let schema = Schema([
            Bank.self, BankAccount.self, MovementCategory.self, Movement.self,
            InvestmentSnapshot.self, RecurringMovement.self, Budget.self, BudgetItem.self, Debt.self
        ])
        let context = ModelContext(try ModelContainer(
            for: schema,
            configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)]
        ))
        context.autosaveEnabled = false
        return context
    }

    private func makeStore(automatic: Bool = true) throws -> Store {
        let context = try makeContext()
        let source = BankAccount(name: "Nómina", accountType: .checking, balance: 1000)
        let destination = BankAccount(name: "Recibos", accountType: .checking, balance: 50)
        context.insert(source)
        context.insert(destination)
        let rule = RecurringMovement(
            concept: "Para recibos", amount: 300, type: .transfer, frequency: .monthly,
            dayOfMonth: 10, startDate: day(2027, 1, 10), account: source,
            destinationAccount: destination, autoRegisterFrom: automatic ? day(2027, 1, 10) : nil
        )
        context.insert(rule)
        try context.save()
        return Store(context: context, source: source, destination: destination, rule: rule)
    }

    private func register(_ store: Store, now: Date) throws -> AutomaticMovementService.Outcome {
        try AutomaticMovementService.registerDueMovements(
            currencyCode: "EUR", in: store.context, now: now, calendar: calendar
        )
    }

    /// Apunta la transferencia sin tocar saldos: solo interesa si se detecta.
    private func addManualTransfer(_ store: Store, on date: Date, amount: Decimal = 300) throws -> Movement {
        let movement = Movement(
            concept: "A mano", amount: amount, type: .transfer, occurredAt: date,
            account: store.source, destinationAccount: store.destination
        )
        store.context.insert(movement)
        try store.context.save()
        return movement
    }

    private func expense(_ concept: String, _ amount: Decimal, on date: Date, _ store: Store) -> RecurringMovement {
        let rule = RecurringMovement(
            concept: concept, amount: amount, type: .expense, frequency: .monthly,
            dayOfMonth: calendar.component(.day, from: date), startDate: date, account: store.destination
        )
        store.context.insert(rule)
        return rule
    }

    private func forecast(
        _ store: Store, _ rules: [RecurringMovement], confirmed: [Movement] = []
    ) -> [BalanceForecast] {
        BalanceForecastService.forecasts(
            accounts: [store.source, store.destination], rules: rules,
            confirmedMovements: confirmed, now: day(2027, 1, 1), calendar: calendar
        )
    }

    private func export(_ context: ModelContext) throws -> URL {
        let data = try DataExportService.fetchSnapshot(in: context)
        let url = try DataExportService.exportData(
            banks: data.banks, accounts: data.accounts, categories: data.categories,
            movements: data.movements, investmentSnapshots: data.investmentSnapshots,
            recurringMovements: data.recurringMovements, budgets: data.budgets, debts: data.debts
        )
        let copy = FileManager.default.temporaryDirectory
            .appendingPathComponent("TransferTests-\(UUID().uuidString).json")
        try FileManager.default.moveItem(at: url, to: copy)
        return copy
    }

    private func day(_ year: Int, _ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day))!
    }
}
