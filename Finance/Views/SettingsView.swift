//
//  SettingsView.swift
//  Finance
//
//  Created by Ismael Perez on 11/02/2026.
//

import SwiftUI
import SwiftData

/// Ajustes de la aplicación. Cada entrada abre su propia pantalla.
@MainActor
struct SettingsView: View {
    let onSelectCategoryMovements: (UUID) -> Void

    @Environment(\.modelContext) private var modelContext
    @ObservedObject private var persistenceCoordinator = PersistenceOperationCoordinator.shared
    @AppStorage(AppCurrency.storageKey) private var appCurrencyCode = AppCurrency.fallbackCode
    @AppStorage(SettingsInvestmentReminder.enabledKey) private var investmentReminderEnabled = false
    @AppStorage(SettingsInvestmentReminder.hourKey) private var investmentReminderHour = SettingsInvestmentReminder.defaultHour
    @AppStorage(SettingsInvestmentReminder.minuteKey) private var investmentReminderMinute = SettingsInvestmentReminder.defaultMinute

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    NavigationLink {
                        BankManagementView()
                    } label: {
                        Label("Bancos", systemImage: "building.columns")
                    }

                    NavigationLink {
                        CategoryManagementView(onSelectCategoryMovements: onSelectCategoryMovements)
                    } label: {
                        Label("Categorías", systemImage: "tag")
                    }
                } header: {
                    FinanceGlassSectionHeader(title: "Organización")
                }
                .financeGlassFormSection()

                Section {
                    Picker(selection: $appCurrencyCode) {
                        ForEach(AppCurrency.supported, id: \.code) { option in
                            Text("\(option.name) (\(AppCurrency.symbol(for: option.code)))")
                                .tag(option.code)
                        }
                    } label: {
                        Label("Moneda", systemImage: "eurosign")
                    }
                    .pickerStyle(.navigationLink)
                } footer: {
                    Text("Al cambiarla, los importes no se convierten.")
                }
                .financeGlassFormSection()

                Section {
                    NavigationLink {
                        SettingsNoticesView()
                    } label: {
                        Label("Avisos", systemImage: "bell")
                    }

                    NavigationLink {
                        SettingsDataView()
                    } label: {
                        Label("Copias y datos", systemImage: "externaldrive")
                    }

                    if !persistenceCoordinator.isRestoring {
                        NavigationLink {
                            WalletAutomationSetupView()
                        } label: {
                            Label("Pagos con Wallet", systemImage: "wallet.pass")
                        }
                    }
                } footer: {
                    Text("Versión \(AppVersion.current)")
                        .frame(maxWidth: .infinity)
                        .padding(.top, 12)
                }
                .financeGlassFormSection()
            }
            .financeFormContainer()
            .navigationTitle("Ajustes")
            .navigationBarTitleDisplayMode(.large)
        }
        .onAppear {
            applyGlobalCurrencyToAccounts()
            InvestmentReminderService.configureWeekdayReminder(
                enabled: investmentReminderEnabled,
                hour: investmentReminderHour,
                minute: investmentReminderMinute
            )
            AutoBackupService.refreshBackgroundScheduleFromSettings()
        }
        .onChange(of: appCurrencyCode) { _, _ in
            applyGlobalCurrencyToAccounts()
        }
        .disabled(persistenceCoordinator.isBusy)
    }

    private func applyGlobalCurrencyToAccounts() {
        guard let accounts = try? DataExportService.fetchBankAccounts(in: modelContext) else { return }
        for account in accounts where account.currency != appCurrencyCode {
            account.currency = appCurrencyCode
            account.updatedAt = Date()
        }
    }
}
