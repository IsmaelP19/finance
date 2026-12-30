//
//  SettingsNoticesView.swift
//  Finance
//

import SwiftUI
import UserNotifications

/// Avisos de la app. La hora y los importes son comunes a pagos, saldo y
/// suscripciones; el aviso de inversiones tiene su propia hora.
struct SettingsNoticesView: View {
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase

    @AppStorage(RecurringPaymentReminderSettings.enabledStorageKey) private var paymentsEnabled = false
    @AppStorage(RecurringPaymentReminderSettings.leadDaysStorageKey) private var leadDays = RecurringPaymentReminderSettings.defaultLeadDays
    @AppStorage(RecurringPaymentReminderSettings.sameDayStorageKey) private var sameDay = false
    @AppStorage(BalanceShortfallReminderService.enabledStorageKey) private var shortfallEnabled = false
    @AppStorage(SubscriptionRenewalReminderService.enabledStorageKey) private var renewalEnabled = false
    @AppStorage(RecurringPaymentReminderSettings.hourStorageKey) private var hour = RecurringPaymentReminderSettings.defaultHour
    @AppStorage(RecurringPaymentReminderSettings.minuteStorageKey) private var minute = RecurringPaymentReminderSettings.defaultMinute
    @AppStorage(RecurringPaymentReminderSettings.showAmountsStorageKey) private var showAmounts = false
    @AppStorage(SettingsInvestmentReminder.enabledKey) private var investmentEnabled = false
    @AppStorage(SettingsInvestmentReminder.hourKey) private var investmentHour = SettingsInvestmentReminder.defaultHour
    @AppStorage(SettingsInvestmentReminder.minuteKey) private var investmentMinute = SettingsInvestmentReminder.defaultMinute

    @State private var notificationsDenied = false

    private var usesSharedSettings: Bool {
        paymentsEnabled || shortfallEnabled || renewalEnabled
    }

    var body: some View {
        Form {
            if notificationsDenied && (usesSharedSettings || investmentEnabled) {
                deniedSection
            }
            paymentsSection
            sharedSettingsSection
            investmentSection
        }
        .financeFormContainer()
        .navigationTitle("Avisos")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: [paymentsEnabled, shortfallEnabled, renewalEnabled, investmentEnabled]) {
            await refreshNotificationPermission()
        }
        .onChange(of: scenePhase) { _, newPhase in
            guard newPhase == .active else { return }
            Task { await refreshNotificationPermission() }
        }
        .onChange(of: investmentEnabled) { _, _ in updateInvestmentReminder() }
        .onChange(of: investmentHour) { _, _ in updateInvestmentReminder() }
        .onChange(of: investmentMinute) { _, _ in updateInvestmentReminder() }
    }

    private var deniedSection: some View {
        Section {
            FinanceNoticeRow(
                text: "Las notificaciones de Finance están desactivadas",
                detail: "No recibirás avisos hasta que las actives en los ajustes de iOS.",
                systemImage: "bell.slash.fill",
                tint: .orange
            ) {
                if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                    openURL(url)
                }
            }
        }
        .financeGlassFormSection()
    }

    private var paymentsSection: some View {
        Section {
            Toggle("Pagos recurrentes", isOn: $paymentsEnabled)

            if paymentsEnabled {
                Picker("Cuándo", selection: $leadDays) {
                    ForEach(RecurringPaymentReminderSettings.leadDayOptions, id: \.self) { days in
                        Text(RecurringPaymentReminderSettings.leadDaysLabel(days)).tag(days)
                    }
                }
                .pickerStyle(.navigationLink)

                if leadDays != 0 {
                    Toggle(isOn: $sameDay) {
                        Text("Avisar también el mismo día")
                        Text("Si el pago sigue pendiente")
                    }
                }
            }

            Toggle(isOn: $shortfallEnabled) {
                Text("Cuenta sin saldo suficiente")
                Text("\(BalanceShortfallReminderService.leadDays) días antes, según tus movimientos recurrentes")
            }

            Toggle(isOn: $renewalEnabled) {
                Text("Renovación de suscripciones")
                Text("\(SubscriptionRenewalReminderService.leadDays) días antes, solo las anuales")
            }
        } header: {
            FinanceGlassSectionHeader(title: "¿De qué quieres que te avise?")
        }
        .financeGlassFormSection()
    }

    private var sharedSettingsSection: some View {
        Section {
            SettingsTimePicker(hour: $hour, minute: $minute)
            Toggle("Mostrar importes", isOn: $showAmounts)
        } header: {
            FinanceGlassSectionHeader(title: "Pagos, saldo y suscripciones")
        } footer: {
            Text("Valen para los tres avisos de arriba. Los importes se ven en la pantalla bloqueada, salvo que tengas los saldos ocultos.")
        }
        .financeGlassFormSection()
        .disabled(!usesSharedSettings)
    }

    private var investmentSection: some View {
        Section {
            Toggle(isOn: $investmentEnabled) {
                Text("Actualizar el valor de mercado")
                Text("De lunes a viernes")
            }

            if investmentEnabled {
                SettingsTimePicker(hour: $investmentHour, minute: $investmentMinute)
            }
        } header: {
            FinanceGlassSectionHeader(title: "Inversiones")
        }
        .financeGlassFormSection()
    }

    private func refreshNotificationPermission() async {
        if usesSharedSettings {
            notificationsDenied = await RecurringPaymentReminderService.requestAuthorizationIfNeeded() == .denied
        } else if investmentEnabled {
            // El permiso lo pide InvestmentReminderService al activarlo.
            notificationsDenied = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .denied
        }
    }

    private func updateInvestmentReminder() {
        InvestmentReminderService.configureWeekdayReminder(
            enabled: investmentEnabled,
            hour: investmentHour,
            minute: investmentMinute
        )
    }
}

enum SettingsInvestmentReminder {
    static let enabledKey = "investmentReminderEnabled"
    static let hourKey = "investmentReminderHour"
    static let minuteKey = "investmentReminderMinute"
    static let defaultHour = 21
    static let defaultMinute = 0
}

/// Fila de hora sobre los dos enteros que guarda cada aviso.
struct SettingsTimePicker: View {
    @Binding var hour: Int
    @Binding var minute: Int

    var body: some View {
        DatePicker(
            "Hora",
            selection: Binding(
                get: {
                    Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: Date()) ?? Date()
                },
                set: { newDate in
                    hour = Calendar.current.component(.hour, from: newDate)
                    minute = Calendar.current.component(.minute, from: newDate)
                }
            ),
            displayedComponents: .hourAndMinute
        )
    }
}
