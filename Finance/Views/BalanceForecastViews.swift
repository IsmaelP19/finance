//
//  BalanceForecastViews.swift
//  Finance
//

import SwiftUI
import SwiftData

private extension Color {
    static let forecastWarning = Color(red: 0.93, green: 0.49, blue: 0.00)
}

private enum BalanceForecastText {
    static let scope = "Solo cuenta los movimientos recurrentes. No incluye compras ni otros gastos del día a día."

    static func timeLeft(until date: Date) -> String {
        let calendar = Calendar.current
        let days = calendar.dateComponents(
            [.day], from: calendar.startOfDay(for: Date()), to: calendar.startOfDay(for: date)
        ).day ?? 0
        switch days {
        case ...0: return "Hoy"
        case 1: return "Mañana"
        default: return "En \(days) días"
        }
    }

    static func shortfall(_ shortfall: BalanceForecast.Shortfall) -> String {
        Calendar.current.isDateInToday(shortfall.date)
            ? "Sin saldo suficiente desde hoy"
            : "Sin saldo suficiente el \(shortfall.date.asSpanishShortDate())"
    }
}

/// Tarjeta de Inicio. Solo aparece si alguna cuenta no llega a sus pagos.
struct BalanceShortfallBanner: View {
    @AppStorage(AppCurrency.storageKey) private var currencyCode = AppCurrency.fallbackCode
    @AppStorage(HideBalances.storageKey) private var hideBalances = false
    @Query private var accounts: [BankAccount]
    @Query private var rules: [RecurringMovement]
    @Query(filter: #Predicate<Movement> { $0.recurringRuleId != nil }) private var confirmedMovements: [Movement]

    @State private var showingDetail = false

    var body: some View {
        let short = BalanceForecastService.forecasts(
            accounts: accounts, rules: rules, confirmedMovements: confirmedMovements
        ).filter { $0.shortfall != nil }

        // Mientras la hoja está abierta se mantiene, aunque deje de faltar saldo.
        if !short.isEmpty || showingDetail {
            VStack(spacing: 0) {
                if let first = short.first, let shortfall = first.shortfall {
                    let total = short.compactMap(\.shortfall?.amount).reduce(0, +)
                    FinanceHomeActionBanner(
                        title: short.count == 1
                            ? "\(first.accountName) no llega a sus pagos"
                            : "\(short.count) cuentas no llegan a sus pagos",
                        value: "Faltan \(total.masked(hideBalances, code: currencyCode))",
                        subtitle: short.count == 1
                            ? BalanceForecastText.shortfall(shortfall)
                            : "La primera, \(first.accountName): \(BalanceForecastText.shortfall(shortfall).lowercasedFirst)",
                        systemImage: "exclamationmark.triangle.fill",
                        pillText: BalanceForecastText.timeLeft(until: shortfall.date),
                        tint: .forecastWarning,
                        showsChevron: true
                    ) {
                        showingDetail = true
                    }
                }
            }
            .sheet(isPresented: $showingDetail) {
                NavigationStack {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            ForEach(short) { forecast in
                                VStack(alignment: .leading, spacing: 10) {
                                    Text(forecast.accountName)
                                        .font(.headline)
                                    BalanceForecastCard(
                                        forecast: forecast, currencyCode: currencyCode, hideBalances: hideBalances
                                    )
                                }
                            }
                            Text(short.isEmpty ? "Todas las cuentas llegan a sus pagos." : BalanceForecastText.scope)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(18)
                    }
                    .financeGlassPageBackground()
                    .navigationTitle("Próximos \(BalanceForecastService.horizonDays) días")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Cerrar") { showingDetail = false }
                        }
                    }
                }
            }
        }
    }
}

/// Cobros y pagos previstos en el detalle de una cuenta.
struct AccountBalanceForecastSection: View {
    let account: BankAccount

    @AppStorage(AppCurrency.storageKey) private var currencyCode = AppCurrency.fallbackCode
    @AppStorage(HideBalances.storageKey) private var hideBalances = false
    @Query private var rules: [RecurringMovement]
    @Query(filter: #Predicate<Movement> { $0.recurringRuleId != nil }) private var confirmedMovements: [Movement]

    var body: some View {
        if let forecast = BalanceForecastService.forecasts(
            accounts: [account], rules: rules, confirmedMovements: confirmedMovements
        ).first {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    FinanceGlassSectionHeader(
                        title: "Próximos \(BalanceForecastService.horizonDays) días",
                        systemImage: "calendar"
                    )
                    BalanceForecastCard(forecast: forecast, currencyCode: currencyCode, hideBalances: hideBalances)
                    Text(BalanceForecastText.scope)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .financeGlassClearListRow()
        }
    }
}

private struct BalanceForecastCard: View {
    let forecast: BalanceForecast
    let currencyCode: String
    let hideBalances: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let shortfall = forecast.shortfall {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Faltan \(shortfall.amount.masked(hideBalances, code: currencyCode))")
                            .font(.subheadline.weight(.semibold))
                        Text(BalanceForecastText.shortfall(shortfall))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(Color.forecastWarning)
                }
                .accessibilityElement(children: .combine)
                Divider()
            }

            ForEach(forecast.entries) { entry in
                row(entry)
                if entry.id != forecast.entries.last?.id {
                    Divider()
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }

    private func row(_ entry: BalanceForecast.Entry) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.concept)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(2)
                Text(entry.isOverdue ? "Vencido, sin confirmar" : entry.date.asSpanishShortDate())
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 2) {
                Text("\(entry.amount > 0 && !hideBalances ? "+" : "")\(entry.amount.masked(hideBalances, code: currencyCode))")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(entry.amount > 0 ? Color.green : Color.primary)
                Text("Saldo: \(entry.balanceAfter.masked(hideBalances, code: currencyCode))")
                    .font(.caption)
                    .foregroundStyle(entry.balanceAfter < 0 ? Color.forecastWarning : Color.secondary)
            }
            .monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }
}

private extension String {
    var lowercasedFirst: String {
        prefix(1).lowercased() + dropFirst()
    }
}
