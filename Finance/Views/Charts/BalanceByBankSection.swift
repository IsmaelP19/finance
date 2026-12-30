//
//  BalanceByBankSection.swift
//  Finance
//

import SwiftUI

/// Saldo actual en cada banco, de mayor a menor. No depende de ningún periodo.
struct BalanceByBankSection: View {
    @Environment(\.colorScheme) private var colorScheme

    let data: [BankBalanceDatum]
    let currencyCode: String
    let hideBalances: Bool

    var body: some View {
        FinanceBlock("Saldo por banco") {
            ForEach(data) { item in
                HStack(spacing: 12) {
                    Image(systemName: item.iconName)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(item.color.categoryForegroundColor(in: colorScheme))
                        .frame(width: 30, height: 30)
                        .background(item.color.categoryForegroundColor(in: colorScheme).opacity(0.15), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.name)
                            .lineLimit(1)
                        if item.count > 1 {
                            Text("\(item.count) cuentas")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    Spacer(minLength: 8)

                    Text(item.amount.masked(hideBalances, code: currencyCode))
                        .fontWeight(.medium)
                        .monospacedDigit()
                        .foregroundStyle(item.amount < 0 ? Color.red : Color.primary)
                        .lineLimit(1)
                        .layoutPriority(1)
                }
                .font(.subheadline)
                .accessibilityElement(children: .combine)
            }
        }
    }
}
