//
//  SubscriptionRenewalReminderService.swift
//  Finance
//

import Foundation
import SwiftData
import SwiftUI

/// Aviso local opcional antes de que se renueve una suscripción anual, con tiempo
/// para cancelarla.
enum SubscriptionRenewalReminderService {
    static let enabledStorageKey = "subscriptionRenewalReminderEnabled"
    static let identifierPrefix = "subscription-renewal-"
    static let leadDays = 7

    static func reminders(
        for subscriptions: [Subscription],
        hour: Int,
        minute: Int,
        showsAmounts: Bool,
        currencyCode: String,
        now: Date = Date(),
        calendar: Calendar = RecurringMovementService.recurrenceCalendar
    ) -> [CalendarReminder] {
        subscriptions.filter { $0.frequency == .yearly }.compactMap { subscription in
            guard let day = calendar.date(byAdding: .day, value: -leadDays, to: subscription.nextDate),
                  let fireDate = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day),
                  fireDate > now else { return nil }
            let dayText = subscription.nextDate.formatted(
                Date.FormatStyle(locale: Locale(identifier: "es_ES"), calendar: calendar, timeZone: calendar.timeZone)
                    .day().month(.wide)
            )
            let amountText = showsAmounts ? " por \(subscription.amount.asCurrency(code: currencyCode))" : ""
            return CalendarReminder(
                identifier: identifierPrefix + subscription.id.uuidString,
                dayKey: RecurringPaymentReminderService.dayKey(for: subscription.nextDate, calendar: calendar),
                fireDate: fireDate,
                title: "\(subscription.concept) se renueva pronto",
                body: "El \(dayText) se renueva\(amountText). Si no la quieres, aún puedes cancelarla."
            )
        }
    }
}

/// Vista invisible que reprograma los avisos cuando cambian las suscripciones.
struct SubscriptionRenewalReminderSync: View {
    private struct Snapshot: Equatable {
        let subscriptions: [Subscription]
        let isEnabled: Bool
        let hour: Int
        let minute: Int
        let showsAmounts: Bool
        let currencyCode: String
        let refreshedAt: Date
    }

    @Environment(\.scenePhase) private var scenePhase
    @Query private var rules: [RecurringMovement]
    @Query(filter: #Predicate<Movement> { $0.recurringRuleId != nil }) private var confirmedMovements: [Movement]

    @AppStorage(AppCurrency.storageKey) private var currencyCode = AppCurrency.fallbackCode
    @AppStorage(HideBalances.storageKey) private var hideBalances = false
    @AppStorage(SubscriptionRenewalReminderService.enabledStorageKey) private var isEnabled = false
    @AppStorage(RecurringPaymentReminderSettings.hourStorageKey) private var hour = RecurringPaymentReminderSettings.defaultHour
    @AppStorage(RecurringPaymentReminderSettings.minuteStorageKey) private var minute = RecurringPaymentReminderSettings.defaultMinute
    @AppStorage(RecurringPaymentReminderSettings.showAmountsStorageKey) private var showsAmounts = false

    @State private var refreshedAt = Date()

    private var snapshot: Snapshot {
        Snapshot(
            subscriptions: isEnabled
                ? SubscriptionService.subscriptions(rules: rules, movements: confirmedMovements)
                : [],
            isEnabled: isEnabled,
            hour: hour,
            minute: minute,
            showsAmounts: showsAmounts && !hideBalances,
            currencyCode: currencyCode,
            refreshedAt: refreshedAt
        )
    }

    var body: some View {
        let snapshot = snapshot
        Color.clear
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
            .task(id: snapshot) {
                let prefix = SubscriptionRenewalReminderService.identifierPrefix
                await CalendarReminderScheduler.synchronize(
                    SubscriptionRenewalReminderService.reminders(
                        for: snapshot.subscriptions,
                        hour: snapshot.hour,
                        minute: snapshot.minute,
                        showsAmounts: snapshot.showsAmounts,
                        currencyCode: snapshot.currencyCode
                    ),
                    identifierPrefix: prefix,
                    isEnabled: snapshot.isEnabled,
                    validIdentifiers: Set(snapshot.subscriptions.map { prefix + $0.id.uuidString })
                )
            }
            .onChange(of: scenePhase) { _, newPhase in
                if newPhase == .active { refreshedAt = Date() }
            }
    }
}
