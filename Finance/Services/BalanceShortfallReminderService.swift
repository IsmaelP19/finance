//
//  BalanceShortfallReminderService.swift
//  Finance
//

import Foundation
import SwiftData
import SwiftUI

/// Aviso local opcional antes de que una cuenta se quede sin saldo para sus pagos.
enum BalanceShortfallReminderService {
    static let enabledStorageKey = "balanceShortfallReminderEnabled"
    static let identifierPrefix = "balance-shortfall-"
    static let leadDays = 3

    /// Si ya ha pasado el momento del aviso no se programa: Inicio ya lo muestra.
    static func reminders(
        for forecasts: [BalanceForecast],
        hour: Int,
        minute: Int,
        showsAmounts: Bool,
        currencyCode: String,
        now: Date = Date(),
        calendar: Calendar = RecurringMovementService.recurrenceCalendar
    ) -> [CalendarReminder] {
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
            return CalendarReminder(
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
        await CalendarReminderScheduler.synchronize(
            reminders(for: forecasts, hour: hour, minute: minute, showsAmounts: showsAmounts, currencyCode: currencyCode),
            identifierPrefix: identifierPrefix,
            isEnabled: isEnabled,
            validIdentifiers: Set(forecasts.filter { $0.shortfall != nil }.map { identifierPrefix + $0.accountID.uuidString })
        )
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
