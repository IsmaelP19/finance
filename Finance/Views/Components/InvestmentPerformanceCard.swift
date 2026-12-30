//
//  InvestmentPerformanceCard.swift
//  Finance
//
//  Created by OpenCode on 14/02/2026.
//

import SwiftUI

/// Recuadros de rentabilidad de una o varias inversiones, para colocar dentro de una tarjeta.
struct InvestmentPerformanceGrid: View {
    @AppStorage(HideBalances.storageKey) private var hideBalances = false
    let invested: Decimal
    let marketValue: Decimal
    let annualizedReturn: InvestmentAnnualizedReturn?
    let maximumReturn: InvestmentPeakMetric?
    let currencyCode: String

    private var profit: Decimal { marketValue - invested }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                InvestmentMetricTile(
                    title: "Invertido",
                    value: money(invested),
                    systemImage: "tray.and.arrow.down.fill",
                    tint: .purple
                )
                InvestmentMetricTile(
                    title: "Mercado",
                    value: money(marketValue),
                    systemImage: "chart.line.uptrend.xyaxis",
                    tint: .blue
                )
            }

            HStack(spacing: 10) {
                InvestmentMetricTile(
                    title: profit.isNegative ? "Pérdida" : "Ganancia",
                    value: money(profit),
                    systemImage: profit.isNegative ? "arrow.down.right" : "arrow.up.right",
                    tint: tint(for: profit),
                    valueColor: tint(for: profit)
                )
                InvestmentMetricTile(
                    title: "Rentabilidad",
                    value: invested > 0 ? percent(profit / invested * 100) : "—",
                    systemImage: "percent",
                    tint: tint(for: profit),
                    valueColor: tint(for: profit)
                )
            }

            if let annualizedReturn {
                InvestmentMetricTile(
                    title: "Rentabilidad al año",
                    value: percent(annualizedReturn.percent),
                    systemImage: "calendar",
                    tint: tint(for: annualizedReturn.percent),
                    valueColor: tint(for: annualizedReturn.percent),
                    details: [
                        annualizedReturn.profitText(currencyCode: currencyCode, hidden: hideBalances),
                        annualizedReturn.noteText
                    ],
                    emphasized: true
                )
            }

            if let maximumReturn {
                InvestmentMetricTile(
                    title: "Máxima rentabilidad",
                    value: percent(maximumReturn.value),
                    systemImage: "trophy.fill",
                    tint: tint(for: maximumReturn.value),
                    valueColor: tint(for: maximumReturn.value),
                    details: [
                        maximumReturn.monetaryValue.map { "Equivale a \(money($0))" },
                        "Registrada el \(maximumReturn.date.asSpanishShortDate())"
                    ].compactMap { $0 },
                    emphasized: true
                )
            }
        }
    }

    private func money(_ value: Decimal) -> String {
        value.masked(hideBalances, code: currencyCode)
    }

    private func percent(_ value: Decimal) -> String {
        hideBalances ? HideBalances.mask : FinancePercent.text(value)
    }

    private func tint(for value: Decimal) -> Color {
        value.isNegative ? .red : .green
    }
}

private struct InvestmentMetricTile: View {
    @Environment(\.colorScheme) private var colorScheme

    let title: String
    let value: String
    let systemImage: String
    let tint: Color
    var valueColor: Color = .primary
    var details: [String] = []
    var emphasized = false

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Image(systemName: systemImage)
                .font(.caption.weight(.semibold))
                .foregroundStyle(tint)
                .frame(width: 30, height: 30)
                .background(tint.opacity(0.14), in: Circle())
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                Text(value)
                    .font(emphasized ? .title2.weight(.bold) : .headline)
                    .monospacedDigit()
                    .foregroundStyle(valueColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                ForEach(details, id: \.self) { detail in
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(
            tint.opacity(colorScheme == .dark ? 0.12 : 0.08),
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
        .accessibilityElement(children: .combine)
    }
}

/// Botones flotantes para actualizar una inversión sin subir al principio de la pantalla.
struct InvestmentUpdateBar: View {
    let onUpdateInvested: () -> Void
    let onUpdateMarket: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            segment("Invertido", systemImage: "plus", label: "Actualizar total invertido", action: onUpdateInvested)
            Divider()
                .frame(height: 26)
            segment(
                "Mercado",
                systemImage: "chart.line.uptrend.xyaxis",
                label: "Actualizar valor de mercado",
                action: onUpdateMarket
            )
        }
        .frame(maxWidth: 344)
        .glassEffect(.regular.interactive(), in: .capsule)
    }

    private func segment(
        _ title: String,
        systemImage: String,
        label: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, minHeight: 52)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}
