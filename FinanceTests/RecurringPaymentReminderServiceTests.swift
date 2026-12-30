//
//  RecurringPaymentReminderServiceTests.swift
//  FinanceTests
//

import Testing
import Foundation
@testable import Finance

@MainActor
struct RecurringPaymentReminderServiceTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Madrid")!
        return calendar
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    private func payment(_ concept: String, _ amount: Decimal = 10, due: Date) -> RecurringPaymentOccurrence {
        RecurringPaymentOccurrence(ruleID: UUID(), concept: concept, amount: amount, dueDay: due)
    }

    private func plan(
        _ payments: [RecurringPaymentOccurrence],
        leadDays: Int = 1,
        sameDay: Bool = false,
        showsAmounts: Bool = false,
        alreadyNotified: Set<String> = [],
        now: Date
    ) -> [RecurringPaymentReminder] {
        RecurringPaymentReminderService.reminders(
            for: payments,
            settings: RecurringPaymentReminderSettings(
                isEnabled: true,
                leadDays: leadDays,
                alsoNotifiesSameDay: sameDay,
                showsAmounts: showsAmounts
            ),
            alreadyNotified: alreadyNotified,
            currencyCode: "EUR",
            now: now,
            calendar: calendar
        )
    }

    @Test func groupsPaymentsOfTheSameDayInOneReminder() {
        let due = date(2027, 3, 5)
        let reminders = plan(
            [payment("Préstamo coche", 245, due: due), payment("Netflix", 13.99, due: due)],
            now: date(2027, 3, 1, 12)
        )

        #expect(reminders.count == 1)
        #expect(reminders.first?.title == "Mañana tienes 2 pagos")
        #expect(reminders.first?.body == "Préstamo coche y Netflix")
        #expect(reminders.first?.fireDate == date(2027, 3, 4, 9))
    }

    @Test func includesAmountsOnlyWhenRequestedAndSummarizesLongLists() {
        let due = date(2027, 3, 5)
        // `asCurrency` depende del ajuste global de ocultar saldos.
        let expected = Decimal(245).asCurrency(code: "EUR")
        let withAmount = plan([payment("Coche", 245, due: due)], showsAmounts: true, now: date(2027, 3, 1))
        #expect(withAmount.first?.title == "Mañana tienes 1 pago")
        #expect(withAmount.first?.body == "Coche (\(expected))")

        let many = plan(["A", "B", "C", "D", "E"].map { payment($0, due: due) }, now: date(2027, 3, 1))
        #expect(many.first?.body == "A, B, C y 2 más")
    }

    @Test func leadTimeCrossesMonthBoundaryAndDaylightSaving() {
        let monthBoundary = plan([payment("Alquiler", due: date(2027, 3, 1))], leadDays: 3, now: date(2027, 2, 1))
        #expect(monthBoundary.first?.fireDate == date(2027, 2, 26, 9))
        #expect(monthBoundary.first?.title == "En 3 días tienes 1 pago")

        // El cambio de hora de 2027 es el 28 de marzo.
        let daylightSaving = plan([payment("Seguro", due: date(2027, 3, 30))], leadDays: 7, now: date(2027, 3, 1))
        #expect(daylightSaving.first?.fireDate == date(2027, 3, 23, 9))
    }

    @Test func sameDayReminderIsOptionalAndNotDuplicatedWithoutLeadTime() {
        let payments = [payment("Luz", due: date(2027, 3, 5))]
        let both = plan(payments, sameDay: true, now: date(2027, 3, 1))
        #expect(both.map(\.kind) == [.advance, .sameDay])
        #expect(both.last?.fireDate == date(2027, 3, 5, 9))
        #expect(both.last?.title == "Hoy tienes 1 pago")

        let onlySameDay = plan(payments, leadDays: 0, sameDay: true, now: date(2027, 3, 1))
        #expect(onlySameDay.map(\.kind) == [.sameDay])
    }

    @Test func lateCreatedPaymentFallsBackToSameDay() {
        let reminders = plan([payment("Gimnasio", due: date(2027, 3, 5))], now: date(2027, 3, 4, 18))
        #expect(reminders.map(\.kind) == [.sameDay])
    }

    @Test func deliveredAdvanceReminderIsNotRepeatedOnReopen() {
        let payments = [payment("Gimnasio", due: date(2027, 3, 5))]
        let scheduled = plan(payments, now: date(2027, 3, 1))
        let reopenedAt = date(2027, 3, 4, 18)
        let ledger = RecurringPaymentReminderService.updatedLedger(
            [:], reminders: scheduled, now: date(2027, 3, 1), calendar: calendar
        )
        let notified = Set(ledger.filter { $0.value <= reopenedAt.timeIntervalSince1970 }.keys)

        #expect(notified.count == 1)
        #expect(plan(payments, alreadyNotified: notified, now: reopenedAt).isEmpty)
    }

    @Test func ledgerDropsReplacedFutureRemindersAndPastPayments() {
        let now = date(2027, 3, 4, 18)
        let ledger = [
            "A|2027-03-05": date(2027, 3, 4, 9).timeIntervalSince1970,
            "B|2027-03-20": date(2027, 3, 19, 9).timeIntervalSince1970,
            "C|2027-03-02": date(2027, 3, 1, 9).timeIntervalSince1970
        ]
        let updated = RecurringPaymentReminderService.updatedLedger(ledger, reminders: [], now: now, calendar: calendar)
        #expect(Set(updated.keys) == ["A|2027-03-05"])
    }

    @Test func overduePaymentsAndDisabledSettingsProduceNoReminders() {
        let now = date(2027, 3, 5, 12)
        #expect(plan([payment("Vencido", due: date(2027, 3, 4))], now: now).isEmpty)
        #expect(plan([payment("Hoy", due: date(2027, 3, 5))], now: now).isEmpty)

        let disabled = RecurringPaymentReminderService.reminders(
            for: [payment("Luz", due: date(2027, 3, 20))],
            settings: RecurringPaymentReminderSettings(),
            currencyCode: "EUR",
            now: now,
            calendar: calendar
        )
        #expect(disabled.isEmpty)
    }

    @Test func keepsOnlyTheNearestRemindersWithinTheLimit() {
        let payments = (1...60).map { offset in
            payment("Pago", due: calendar.date(byAdding: .day, value: offset, to: date(2027, 3, 1))!)
        }
        let reminders = plan(payments, sameDay: true, now: date(2027, 3, 1))
        #expect(reminders.count == RecurringPaymentReminderService.maximumReminders)
        #expect(reminders.first?.fireDate == date(2027, 3, 1, 9))
        #expect(reminders == reminders.sorted { $0.fireDate < $1.fireDate || ($0.fireDate == $1.fireDate && $0.identifier < $1.identifier) })
    }

    @Test func dayKeyRoundTrips() {
        let day = date(2027, 12, 31)
        let key = RecurringPaymentReminderService.dayKey(for: day, calendar: calendar)
        #expect(key == "2027-12-31")
        #expect(RecurringPaymentReminderService.date(fromDayKey: key, calendar: calendar) == day)
        #expect(RecurringPaymentReminderService.date(fromDayKey: "inválida", calendar: calendar) == nil)
    }

    @Test func excludesIncomeSkippedPausedAndConfirmedOccurrences() {
        let account = BankAccount(name: "Cuenta", accountType: .checking)
        let due = date(2027, 3, 5)
        func rule(
            _ concept: String,
            type: MovementType = .expense,
            isActive: Bool = true,
            skipped: [Date] = []
        ) -> RecurringMovement {
            RecurringMovement(
                concept: concept, amount: 10, type: type, dayOfMonth: 5, startDate: due,
                account: account, isActive: isActive, skippedOccurrenceDates: skipped
            )
        }
        let confirmedRule = rule("Confirmado")
        let confirmation = Movement(
            concept: "Confirmado", amount: 10, type: .expense,
            recurringRuleId: confirmedRule.id, recurringScheduledAt: due
        )

        let payments = RecurringPaymentReminderService.unresolvedPayments(
            rules: [
                rule("Pendiente"),
                rule("Nómina", type: .income),
                rule("Pausado", isActive: false),
                rule("Omitido", skipped: [due]),
                confirmedRule
            ],
            confirmedMovements: [confirmation],
            leadDays: 1,
            now: date(2027, 3, 1),
            calendar: calendar
        )

        #expect(payments.filter { $0.dueDay == due }.map(\.concept) == ["Pendiente"])
    }
}
