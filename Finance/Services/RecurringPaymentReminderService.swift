//
//  RecurringPaymentReminderService.swift
//  Finance
//

import Foundation
import SwiftData
import SwiftUI
import UserNotifications

/// Preferencias globales de los avisos de pagos recurrentes.
struct RecurringPaymentReminderSettings: Equatable {
    static let enabledStorageKey = "recurringPaymentReminderEnabled"
    static let leadDaysStorageKey = "recurringPaymentReminderLeadDays"
    static let hourStorageKey = "recurringPaymentReminderHour"
    static let minuteStorageKey = "recurringPaymentReminderMinute"
    static let sameDayStorageKey = "recurringPaymentReminderSameDay"
    static let showAmountsStorageKey = "recurringPaymentReminderShowAmounts"

    static let defaultLeadDays = 1
    static let defaultHour = 9
    static let defaultMinute = 0
    static let leadDayOptions = [0, 1, 3, 7]

    var isEnabled = false
    var leadDays = defaultLeadDays
    var hour = defaultHour
    var minute = defaultMinute
    var alsoNotifiesSameDay = false
    var showsAmounts = false

    static func leadDaysLabel(_ days: Int) -> String {
        switch days {
        case 0: return "El mismo día"
        case 1: return "1 día antes"
        default: return "\(days) días antes"
        }
    }
}

/// Pago recurrente sin resolver, desacoplado de SwiftData.
struct RecurringPaymentOccurrence: Equatable {
    let ruleID: UUID
    let concept: String
    let amount: Decimal
    let dueDay: Date
    var isTransfer = false
}

/// Notificación planificada. Agrupa todos los pagos de un mismo día.
struct RecurringPaymentReminder: Equatable {
    enum Kind: String {
        case advance
        case sameDay = "same-day"
    }

    let identifier: String
    let kind: Kind
    let dayKey: String
    let fireDate: Date
    let title: String
    let body: String
    /// Claves de los pagos incluidos en el aviso.
    let occurrenceKeys: [String]
}

/// Planifica los avisos locales de pagos recurrentes. El estado completo se
/// recalcula siempre desde los pagos pendientes: ninguna pantalla programa ni
/// cancela avisos por su cuenta.
enum RecurringPaymentReminderService {
    static let identifierPrefix = "recurring-payment-"
    static let dayUserInfoKey = "recurringPaymentDay"
    /// Días de avisos que se dejan programados por si no se vuelve a abrir la app.
    static let horizonDays = 60
    /// iOS admite 64 notificaciones pendientes por app; se reserva margen para el resto.
    static let maximumReminders = 50

    private static let ledgerStorageKey = "recurringPaymentReminderLedger"
    private static let maximumListedPayments = 3

    // MARK: - Planificación

    static func unresolvedPayments(
        rules: [RecurringMovement],
        confirmedMovements: [Movement],
        leadDays: Int,
        now: Date = Date(),
        calendar: Calendar = RecurringMovementService.recurrenceCalendar
    ) -> [RecurringPaymentOccurrence] {
        RecurringMovementService.pendingMovements(
            for: rules,
            confirmedMovements: confirmedMovements,
            now: now,
            horizonDays: horizonDays + leadDays,
            calendar: calendar
        )
        // Una transferencia automática no requiere nada; de un pago automático sí se
        // avisa, porque sale dinero.
        .filter { $0.rule.type == .expense || ($0.rule.type == .transfer && !$0.rule.registersAutomatically) }
        .map {
            RecurringPaymentOccurrence(
                ruleID: $0.rule.id,
                concept: $0.rule.concept,
                amount: $0.rule.amount,
                dueDay: calendar.startOfDay(for: $0.dueDate),
                isTransfer: $0.rule.type == .transfer
            )
        }
        .sorted {
            if $0.dueDay != $1.dueDay { return $0.dueDay < $1.dueDay }
            if $0.amount != $1.amount { return $0.amount > $1.amount }
            return $0.ruleID.uuidString < $1.ruleID.uuidString
        }
    }

    /// - Parameter alreadyNotified: claves de pagos cuyo aviso previo ya se entregó.
    ///   Evita repetirlos el mismo día cuando esa opción está desactivada.
    static func reminders(
        for payments: [RecurringPaymentOccurrence],
        settings: RecurringPaymentReminderSettings,
        alreadyNotified: Set<String> = [],
        currencyCode: String,
        now: Date = Date(),
        calendar: Calendar = RecurringMovementService.recurrenceCalendar
    ) -> [RecurringPaymentReminder] {
        guard settings.isEnabled else { return [] }

        var reminders: [RecurringPaymentReminder] = []
        for (dueDay, dayPayments) in Dictionary(grouping: payments, by: \.dueDay) {
            guard let sameDayDate = fireDate(dueDay: dueDay, leadDays: 0, settings: settings, calendar: calendar),
                  sameDayDate > now else { continue }

            func append(_ kind: RecurringPaymentReminder.Kind, at date: Date, leadDays: Int) {
                let key = dayKey(for: dueDay, calendar: calendar)
                reminders.append(RecurringPaymentReminder(
                    identifier: "\(identifierPrefix)\(kind.rawValue)-\(key)",
                    kind: kind,
                    dayKey: key,
                    fireDate: date,
                    title: title(for: dayPayments, leadDays: leadDays),
                    body: body(for: dayPayments, showsAmounts: settings.showsAmounts, currencyCode: currencyCode),
                    occurrenceKeys: dayPayments.map { occurrenceKey(for: $0, calendar: calendar) }
                ))
            }

            var needsSameDay = settings.alsoNotifiesSameDay || settings.leadDays == 0
            if settings.leadDays > 0,
               let advanceDate = fireDate(
                   dueDay: dueDay,
                   leadDays: settings.leadDays,
                   settings: settings,
                   calendar: calendar
               ) {
                if advanceDate > now {
                    append(.advance, at: advanceDate, leadDays: settings.leadDays)
                } else if dayPayments.contains(where: {
                    !alreadyNotified.contains(occurrenceKey(for: $0, calendar: calendar))
                }) {
                    // Pago creado, o avisos activados, cuando ya había pasado el aviso previo.
                    needsSameDay = true
                }
            }

            if needsSameDay {
                append(.sameDay, at: sameDayDate, leadDays: 0)
            }
        }

        return Array(
            reminders
                .sorted {
                    $0.fireDate == $1.fireDate
                        ? $0.identifier < $1.identifier
                        : $0.fireDate < $1.fireDate
                }
                .prefix(maximumReminders)
        )
    }

    static func occurrenceKey(
        for payment: RecurringPaymentOccurrence,
        calendar: Calendar = RecurringMovementService.recurrenceCalendar
    ) -> String {
        "\(payment.ruleID.uuidString)|\(dayKey(for: payment.dueDay, calendar: calendar))"
    }

    static func dayKey(for date: Date, calendar: Calendar = RecurringMovementService.recurrenceCalendar) -> String {
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        return String(
            format: "%04d-%02d-%02d",
            components.year ?? 0,
            components.month ?? 0,
            components.day ?? 0
        )
    }

    static func date(
        fromDayKey key: String,
        calendar: Calendar = RecurringMovementService.recurrenceCalendar
    ) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    private static func fireDate(
        dueDay: Date,
        leadDays: Int,
        settings: RecurringPaymentReminderSettings,
        calendar: Calendar
    ) -> Date? {
        guard let day = calendar.date(byAdding: .day, value: -leadDays, to: dueDay) else { return nil }
        return calendar.date(bySettingHour: settings.hour, minute: settings.minute, second: 0, of: day)
    }

    private static func title(for items: [RecurringPaymentOccurrence], leadDays: Int) -> String {
        let count = items.count
        let transferCount = items.filter(\.isTransfer).count
        let noun: String
        switch transferCount {
        case 0: noun = count == 1 ? "pago" : "pagos"
        case count: noun = count == 1 ? "transferencia" : "transferencias"
        default: noun = "movimientos"
        }
        let payments = "\(count) \(noun)"
        switch leadDays {
        case 0: return "Hoy tienes \(payments)"
        case 1: return "Mañana tienes \(payments)"
        default: return "En \(leadDays) días tienes \(payments)"
        }
    }

    private static func body(
        for payments: [RecurringPaymentOccurrence],
        showsAmounts: Bool,
        currencyCode: String
    ) -> String {
        var items = payments.prefix(maximumListedPayments).map { payment in
            let concept = payment.concept.trimmingCharacters(in: .whitespacesAndNewlines)
            let name = concept.isEmpty ? "Pago recurrente" : concept
            return showsAmounts ? "\(name) (\(payment.amount.asCurrency(code: currencyCode)))" : name
        }
        let remaining = payments.count - items.count
        if remaining > 0 {
            items.append("\(remaining) más")
        }
        guard items.count > 1, let last = items.popLast() else { return items.first ?? "" }
        return "\(items.joined(separator: ", ")) y \(last)"
    }

    // MARK: - Sincronización con iOS

    /// Pide permiso solo si el usuario aún no ha respondido.
    static func requestAuthorizationIfNeeded() async -> UNAuthorizationStatus {
        let center = UNUserNotificationCenter.current()
        let status = await center.notificationSettings().authorizationStatus
        guard status == .notDetermined else { return status }
        _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
        return await center.notificationSettings().authorizationStatus
    }

    static func synchronize(
        payments: [RecurringPaymentOccurrence],
        settings: RecurringPaymentReminderSettings,
        currencyCode: String
    ) async {
        let center = UNUserNotificationCenter.current()
        var canNotify = false
        if settings.isEnabled {
            switch await requestAuthorizationIfNeeded() {
            case .authorized, .provisional, .ephemeral: canNotify = true
            default: break
            }
        }

        let pending = await center.pendingNotificationRequests().map(\.identifier)
        let delivered = await center.deliveredNotifications().map(\.request)
        // Desde aquí todo es síncrono: una sincronización obsoleta no pisa a la nueva.
        guard !Task.isCancelled else { return }

        let now = Date()
        let ledger = storedLedger()
        let notified = Set(ledger.filter { $0.value <= now.timeIntervalSince1970 }.keys)
        let reminders = canNotify
            ? Self.reminders(
                for: payments,
                settings: settings,
                alreadyNotified: notified,
                currencyCode: currencyCode,
                now: now
            )
            : []

        let plannedIdentifiers = Set(reminders.map(\.identifier))
        center.removePendingNotificationRequests(withIdentifiers: pending.filter {
            $0.hasPrefix(identifierPrefix) && !plannedIdentifiers.contains($0)
        })

        // Retira del centro de notificaciones los días que ya no tienen nada pendiente.
        let unresolvedDays = Set(payments.map { dayKey(for: $0.dueDay) })
        center.removeDeliveredNotifications(withIdentifiers: delivered.filter { request in
            guard request.identifier.hasPrefix(identifierPrefix) else { return false }
            guard let day = request.content.userInfo[dayUserInfoKey] as? String else { return true }
            return !unresolvedDays.contains(day)
        }.map(\.identifier))

        for reminder in reminders {
            schedule(reminder, center: center)
        }
        storeLedger(updatedLedger(ledger, reminders: reminders, now: now))
    }

    private static func schedule(_ reminder: RecurringPaymentReminder, center: UNUserNotificationCenter) {
        let content = UNMutableNotificationContent()
        content.title = reminder.title
        content.body = reminder.body
        content.sound = .default
        content.userInfo = [dayUserInfoKey: reminder.dayKey]

        let components = RecurringMovementService.recurrenceCalendar.dateComponents(
            [.year, .month, .day, .hour, .minute],
            from: reminder.fireDate
        )
        // Un identificador ya programado se sustituye por el contenido nuevo.
        center.add(UNNotificationRequest(
            identifier: reminder.identifier,
            content: content,
            trigger: UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
        ))
    }

    // MARK: - Registro de avisos previos

    /// Conserva los avisos previos ya entregados de pagos vigentes y sustituye
    /// los futuros por los que acaban de programarse.
    static func updatedLedger(
        _ ledger: [String: TimeInterval],
        reminders: [RecurringPaymentReminder],
        now: Date,
        calendar: Calendar = RecurringMovementService.recurrenceCalendar
    ) -> [String: TimeInterval] {
        let today = dayKey(for: now, calendar: calendar)
        var updated = ledger.filter { key, fireTime in
            guard fireTime <= now.timeIntervalSince1970,
                  let day = key.split(separator: "|").last else { return false }
            return day >= today
        }
        for reminder in reminders where reminder.kind == .advance {
            for key in reminder.occurrenceKeys {
                updated[key] = reminder.fireDate.timeIntervalSince1970
            }
        }
        return updated
    }

    private static func storedLedger() -> [String: TimeInterval] {
        UserDefaults.standard.dictionary(forKey: ledgerStorageKey) as? [String: TimeInterval] ?? [:]
    }

    private static func storeLedger(_ ledger: [String: TimeInterval]) {
        UserDefaults.standard.set(ledger, forKey: ledgerStorageKey)
    }
}

// MARK: - Apertura desde la notificación

final class RecurringPaymentNotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    static let shared = RecurringPaymentNotificationDelegate()

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        // El resto de avisos conserva su comportamiento con la app abierta.
        let isRecurringPayment = notification.request.content.userInfo["recurringPaymentDay"] != nil
        completionHandler(isRecurringPayment ? [.banner, .list, .sound] : [])
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let day = response.actionIdentifier == UNNotificationDefaultActionIdentifier
            ? response.notification.request.content.userInfo["recurringPaymentDay"] as? String
            : nil
        DispatchQueue.main.async {
            if let day, let date = RecurringPaymentReminderService.date(fromDayKey: day) {
                DeepLinkRouter.shared.pendingCalendarDate = date
            }
            completionHandler()
        }
    }
}

// MARK: - Observación de datos

/// Vista invisible que mantiene los avisos al día ante cualquier cambio en
/// recurrentes, confirmaciones, cuentas o ajustes, y al volver a la app.
struct RecurringPaymentReminderSync: View {
    private struct Snapshot: Equatable {
        let payments: [RecurringPaymentOccurrence]
        let settings: RecurringPaymentReminderSettings
        let currencyCode: String
        let refreshedAt: Date
    }

    @Environment(\.scenePhase) private var scenePhase
    @Query private var rules: [RecurringMovement]
    @Query(filter: #Predicate<Movement> { $0.recurringRuleId != nil }) private var confirmedMovements: [Movement]

    @AppStorage(AppCurrency.storageKey) private var currencyCode = AppCurrency.fallbackCode
    @AppStorage(HideBalances.storageKey) private var hideBalances = false
    @AppStorage(RecurringPaymentReminderSettings.enabledStorageKey) private var isEnabled = false
    @AppStorage(RecurringPaymentReminderSettings.leadDaysStorageKey) private var leadDays = RecurringPaymentReminderSettings.defaultLeadDays
    @AppStorage(RecurringPaymentReminderSettings.hourStorageKey) private var hour = RecurringPaymentReminderSettings.defaultHour
    @AppStorage(RecurringPaymentReminderSettings.minuteStorageKey) private var minute = RecurringPaymentReminderSettings.defaultMinute
    @AppStorage(RecurringPaymentReminderSettings.sameDayStorageKey) private var alsoNotifiesSameDay = false
    @AppStorage(RecurringPaymentReminderSettings.showAmountsStorageKey) private var showsAmounts = false

    @State private var refreshedAt = Date()

    private var snapshot: Snapshot {
        Snapshot(
            payments: isEnabled
                ? RecurringPaymentReminderService.unresolvedPayments(
                    rules: rules,
                    confirmedMovements: confirmedMovements,
                    leadDays: leadDays
                )
                : [],
            settings: RecurringPaymentReminderSettings(
                isEnabled: isEnabled,
                leadDays: leadDays,
                hour: hour,
                minute: minute,
                alsoNotifiesSameDay: alsoNotifiesSameDay,
                // El modo de ocultar saldos prevalece también en la pantalla bloqueada.
                showsAmounts: showsAmounts && !hideBalances
            ),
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
                await RecurringPaymentReminderService.synchronize(
                    payments: snapshot.payments,
                    settings: snapshot.settings,
                    currencyCode: snapshot.currencyCode
                )
            }
            .onChange(of: scenePhase) { _, newPhase in
                if newPhase == .active { refreshedAt = Date() }
            }
    }
}
