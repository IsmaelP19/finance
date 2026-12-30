//
//  PatrimonyByTypeSection.swift
//  Finance
//

import SwiftUI

/// Reparto actual del saldo entre tipos de cuenta. No depende de ningún periodo.
struct PatrimonyByTypeSection: View {
    let data: [TypeBalanceDatum]
    let currencyCode: String
    let hideBalances: Bool

    var body: some View {
        // Un saldo negativo no es una parte del total: se lista sin porcentaje.
        let values = data.map { max($0.amountDouble, 0) }
        let shares = FinancePercent.wholeShares(of: values)
        let total = values.reduce(0, +)

        FinanceBlock("Patrimonio por tipo") {
            if total > 0 {
                shareBar(values: values, total: total)
            }

            ForEach(Array(data.enumerated()), id: \.element.id) { index, item in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Circle()
                        .fill(item.type.color)
                        .frame(width: 10, height: 10)
                        .accessibilityHidden(true)
                    Text(item.type.displayName)
                    Spacer(minLength: 8)
                    if values[index] > 0 {
                        Text(FinancePercent.shareText(shares[index], value: values[index]))
                            .foregroundStyle(.secondary)
                    }
                    Text(item.amount.masked(hideBalances, code: currencyCode))
                        .fontWeight(.medium)
                        .foregroundStyle(item.amount < 0 ? Color.red : Color.primary)
                        .lineLimit(1)
                        .frame(minWidth: 96, alignment: .trailing)
                }
                .font(.subheadline)
                .monospacedDigit()
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func shareBar(values: [Double], total: Double) -> some View {
        GeometryReader { proxy in
            let visible = values.indices.filter { values[$0] > 0 }
            let spacing: CGFloat = 2
            let available = proxy.size.width - spacing * CGFloat(max(visible.count - 1, 0))
            HStack(spacing: spacing) {
                ForEach(visible, id: \.self) { index in
                    Rectangle()
                        .fill(data[index].type.color)
                        .frame(width: available * values[index] / total)
                }
            }
        }
        .frame(height: 12)
        .clipShape(Capsule())
        .accessibilityHidden(true)
    }
}
