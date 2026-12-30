//
//  AccountRowView.swift
//  Finance
//
//  Created by Ismael Pérez on 11/02/2026.
//

import SwiftUI

/// Fila que muestra un resumen de una cuenta bancaria en la lista principal.
struct AccountRowView: View {
    @AppStorage(HideBalances.storageKey) private var hideBalances = false
    let account: BankAccount

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: account.bank?.iconName ?? account.accountType.icon)
                .font(.body.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 40, height: 40)
                .background(
                    account.bank?.color ?? account.accountType.color,
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                )
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(account.name)
                    .foregroundStyle(.primary)
                Text(account.bankDisplayName)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .lineLimit(1)

            Spacer(minLength: 12)

            Text(account.balance.masked(hideBalances))
                .fontWeight(.medium)
                .monospacedDigit()
                .foregroundStyle(account.balance.isNegative ? .red : .primary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .layoutPriority(1)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}
