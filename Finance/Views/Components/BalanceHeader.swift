//
//  BalanceHeader.swift
//  Finance
//
//  Created by Ismael Pérez on 11/02/2026.
//

import SwiftUI

/// Importe principal de una pantalla, sin tarjeta.
struct BalanceHeader: View {
    @AppStorage(HideBalances.storageKey) private var hideBalances = false
    let title: String
    let amount: Decimal
    let currencyCode: String
    var detail: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.subheadline)
                .foregroundStyle(Color.secondary)
            Text(amount.masked(hideBalances, code: currencyCode))
                .font(.system(.largeTitle, design: .rounded, weight: .bold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .foregroundStyle(amount.isNegative ? Color.red : Color.primary)
            if let detail {
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(Color.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
