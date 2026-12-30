//
//  CalendarReminderScheduler.swift
//  Finance
//

import Foundation
import UserNotifications

/// Aviso local que, al tocarlo, abre el Calendario en `dayKey`.
struct CalendarReminder: Equatable {
    let identifier: String
    let dayKey: String
    let fireDate: Date
    let title: String
    let body: String
}

enum CalendarReminderScheduler {
    /// Deja programados solo los avisos recibidos, entre los que comparten prefijo.
    /// - Parameter validIdentifiers: avisos ya entregados que siguen teniendo sentido.
    static func synchronize(
        _ reminders: [CalendarReminder],
        identifierPrefix: String,
        isEnabled: Bool,
        validIdentifiers: Set<String>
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
        // Desde aquí todo es síncrono: una sincronización obsoleta no pisa a la nueva.
        guard !Task.isCancelled else { return }

        let planned = canNotify ? reminders : []
        let plannedIDs = Set(planned.map(\.identifier))
        center.removePendingNotificationRequests(withIdentifiers: pending.filter {
            $0.hasPrefix(identifierPrefix) && !plannedIDs.contains($0)
        })
        center.removeDeliveredNotifications(withIdentifiers: delivered.filter {
            $0.hasPrefix(identifierPrefix) && !validIdentifiers.contains($0)
        })
        for reminder in planned {
            schedule(reminder, center: center)
        }
    }

    private static func schedule(_ reminder: CalendarReminder, center: UNUserNotificationCenter) {
        let content = UNMutableNotificationContent()
        content.title = reminder.title
        content.body = reminder.body
        content.sound = .default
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
