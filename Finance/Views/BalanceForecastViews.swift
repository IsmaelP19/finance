//
//  BalanceForecastViews.swift
//  Finance
//

import SwiftUI
import SwiftData

private enum BalanceForecastText {
    static let scope = "Solo cuenta los movimientos recurrentes. No incluye compras ni otros gastos del día a día."

    static func shortfall(_ shortfall: BalanceForecast.Shortfall) -> String {
        Calendar.current.isDateInToday(shortfall.date)
            ? "No llega a los pagos de hoy"
            : "No llega a los pagos del \(shortfall.date.asSpanishShortDate())"
    }
}

/// Aviso de Inicio. Solo aparece si alguna cuenta no llega a sus pagos.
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
                    FinanceNoticeRow(
                        text: short.count == 1
                            ? "Faltan \(total.masked(hideBalances, code: currencyCode)) en la cuenta «\(first.accountName)»"
                            : "A \(short.count) cuentas les faltan \(total.masked(hideBalances, code: currencyCode))",
                        detail: short.count == 1
                            ? BalanceForecastText.shortfall(shortfall)
                            : "La primera, «\(first.accountName)»: \(BalanceForecastText.shortfall(shortfall).lowercasedFirst)",
                        systemImage: "exclamationmark.triangle.fill",
                        tint: .orange
                    ) {
                        showingDetail = true
                    }
                }
            }
            .sheet(isPresented: $showingDetail) {
                NavigationStack {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 24) {
                            ForEach(short) { forecast in
                                FinanceBlock(forecast.accountName) {
                                    BalanceForecastRows(
                                        forecast: forecast, currencyCode: currencyCode, hideBalances: hideBalances
                                    )
                                }
                            }
                            Text(short.isEmpty ? "Todas las cuentas llegan a sus pagos." : BalanceForecastText.scope)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 16)
                        .financePageMargins()
                    }
                    .financeGlassPageBackground()
                    .navigationTitle("Próximos \(BalanceForecastService.horizonDays) días")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            FinanceCloseButton { showingDetail = false }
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
                    FinanceBlock("Próximos \(BalanceForecastService.horizonDays) días") {
                        BalanceForecastRows(forecast: forecast, currencyCode: currencyCode, hideBalances: hideBalances)
                    }
                    Text(BalanceForecastText.scope)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .financeGlassClearListRow()
        }
    }
}

private struct BalanceForecastRows: View {
    let forecast: BalanceForecast
    let currencyCode: String
    let hideBalances: Bool

    var body: some View {
        Group {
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
                        .foregroundStyle(Color.orange)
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
                Text("\(entry.balanceAfter < 0 ? "Faltan" : "Quedan") \(abs(entry.balanceAfter).masked(hideBalances, code: currencyCode))")
                    .font(.caption)
                    .foregroundStyle(entry.balanceAfter < 0 ? Color.orange : Color.secondary)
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
