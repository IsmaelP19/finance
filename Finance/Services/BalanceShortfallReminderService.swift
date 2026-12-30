//
//  BalanceShortfallReminderService.swift
//  Finance
//

import Foundation
import SwiftData
import SwiftUI
import UserNotifications

/// Aviso local opcional antes de que una cuenta se quede sin saldo para sus pagos.
enum BalanceShortfallReminderService {
    static let enabledStorageKey = "balanceShortfallReminderEnabled"
    static let identifierPrefix = "balance-shortfall-"
    static let leadDays = 3

    struct Reminder: Equatable {
        let identifier: String
        let dayKey: String
        let fireDate: Date
        let title: String
        let body: String
    }

    /// Si ya ha pasado el momento del aviso no se programa: Inicio ya lo muestra.
    static func reminders(
        for forecasts: [BalanceForecast],
        hour: Int,
        minute: Int,
        showsAmounts: Bool,
        currencyCode: String,
        now: Date = Date(),
        calendar: Calendar = RecurringMovementService.recurrenceCalendar
    ) -> [Reminder] {
        forecasts.compactMap { forecast in
            guard let shortfall = forecast.shortfall,
                  let day = calendar.date(byAdding: .day, value: -leadDays, to: shortfall.date),
                  let fireDate = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day),
                  fireDate > now else { return nil }
            let dayText = shortfall.date.formatted(
                Date.FormatStyle(locale: Locale(identifier: "es_ES"), calendar: calendar, timeZone: calendar.timeZone)
                    .day().month(.wide)
            )
            var body = "El \(dayText) no tendrá saldo para sus pagos."
            if showsAmounts {
                body += " Faltan \(shortfall.amount.asCurrency(code: currencyCode)) para los próximos \(BalanceForecastService.horizonDays) días."
            }
            return Reminder(
                identifier: identifierPrefix + forecast.accountID.uuidString,
                dayKey: RecurringPaymentReminderService.dayKey(for: shortfall.date, calendar: calendar),
                fireDate: fireDate,
                title: "\(forecast.accountName) se queda corta",
                body: body
            )
        }
    }

    static func synchronize(
        forecasts: [BalanceForecast],
        isEnabled: Bool,
        hour: Int,
        minute: Int,
        showsAmounts: Bool,
        currencyCode: String
    ) async {
        let center = UNUserNotificationCenter.current()
        var canNotify = false
        if isEnabled {
            switch await RecurringPaymentReminderService.requestAuthorizationIfNeeded() {
            case .authorized, .provisional, .ephemeral: canNotify = true
            default: break
            }
        }
        let pending = await center.pendingNotificationRequests().map(\.identifier)
        let delivered = await center.deliveredNotifications().map(\.request.identifier)
        guard !Task.isCancelled else { return }

        let planned = canNotify
            ? reminders(for: forecasts, hour: hour, minute: minute, showsAmounts: showsAmounts, currencyCode: currencyCode)
            : []
        let plannedIDs = Set(planned.map(\.identifier))
        center.removePendingNotificationRequests(withIdentifiers: pending.filter {
            $0.hasPrefix(identifierPrefix) && !plannedIDs.contains($0)
        })
        let shortIDs = Set(forecasts.filter { $0.shortfall != nil }.map { identifierPrefix + $0.accountID.uuidString })
        center.removeDeliveredNotifications(withIdentifiers: delivered.filter {
            $0.hasPrefix(identifierPrefix) && !shortIDs.contains($0)
        })

        for reminder in planned {
            schedule(reminder, center: center)
        }
    }

    private static func schedule(_ reminder: Reminder, center: UNUserNotificationCenter) {
        let content = UNMutableNotificationContent()
        content.title = reminder.title
        content.body = reminder.body
        content.sound = .default
        // Al tocarlo se abre el Calendario en el día del cargo.
        content.userInfo = [RecurringPaymentReminderService.dayUserInfoKey: reminder.dayKey]
        let components = RecurringMovementService.recurrenceCalendar.dateComponents(
            [.year, .month, .day, .hour, .minute], from: reminder.fireDate
        )
        center.add(UNNotificationRequest(
            identifier: reminder.identifier,
            content: content,
            trigger: UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
        ))
    }
}

/// Vista invisible que reprograma el aviso cuando cambian saldos o recurrentes.
struct BalanceShortfallReminderSync: View {
    private struct Snapshot: Equatable {
        let forecasts: [BalanceForecast]
        let isEnabled: Bool
        let hour: Int
        let minute: Int
        let showsAmounts: Bool
        let currencyCode: String
        let refreshedAt: Date
    }

    @Environment(\.scenePhase) private var scenePhase
    @Query private var accounts: [BankAccount]
    @Query private var rules: [RecurringMovement]
    @Query(filter: #Predicate<Movement> { $0.recurringRuleId != nil }) private var confirmedMovements: [Movement]

    @AppStorage(AppCurrency.storageKey) private var currencyCode = AppCurrency.fallbackCode
    @AppStorage(HideBalances.storageKey) private var hideBalances = false
    @AppStorage(BalanceShortfallReminderService.enabledStorageKey) private var isEnabled = false
    @AppStorage(RecurringPaymentReminderSettings.hourStorageKey) private var hour = RecurringPaymentReminderSettings.defaultHour
    @AppStorage(RecurringPaymentReminderSettings.minuteStorageKey) private var minute = RecurringPaymentReminderSettings.defaultMinute
    @AppStorage(RecurringPaymentReminderSettings.showAmountsStorageKey) private var showsAmounts = false

    @State private var refreshedAt = Date()

    private var snapshot: Snapshot {
        Snapshot(
            forecasts: isEnabled
                ? BalanceForecastService.forecasts(accounts: accounts, rules: rules, confirmedMovements: confirmedMovements)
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
                await BalanceShortfallReminderService.synchronize(
                    forecasts: snapshot.forecasts,
                    isEnabled: snapshot.isEnabled,
                    hour: snapshot.hour,
                    minute: snapshot.minute,
                    showsAmounts: snapshot.showsAmounts,
                    currencyCode: snapshot.currencyCode
                )
            }
            .onChange(of: scenePhase) { _, newPhase in
                if newPhase == .active { refreshedAt = Date() }
            }
    }
}
