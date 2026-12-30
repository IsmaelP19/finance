//
//  CategoryPieChart.swift
//  Finance
//
//  Created by OpenCode on 12/02/2026.
//

import SwiftUI
import Charts

struct CategoryAmountDatum: Identifiable {
    let id: String
    let name: String
    let iconName: String
    let iconRaw: String?
    let color: Color
    let amount: Decimal
    let movementCount: Int

    var amountDouble: Double {
        (amount as NSDecimalNumber).doubleValue
    }
}

struct CategoryPieChart: View {
    @Environment(\.colorScheme) private var colorScheme

    let title: String
    let emptyText: String
    let currencyCode: String
    private let data: [CategoryAmountDatum]
    private let shares: [Int]

    init(title: String, emptyText: String, data: [CategoryAmountDatum], currencyCode: String) {
        self.title = title
        self.emptyText = emptyText
        self.currencyCode = currencyCode
        self.data = data.filter { $0.amount > 0 }
        self.shares = FinancePercent.wholeShares(of: self.data.map(\.amountDouble))
    }

    var body: some View {
        FinanceBlock(title) {
            if data.isEmpty {
                Text(emptyText)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                if data.count > 1 {
                    Chart(data) { item in
                        SectorMark(
                            angle: .value("Importe", item.amountDouble),
                            innerRadius: .ratio(0.62),
                            angularInset: 1.5
                        )
                        .foregroundStyle(item.color.categoryForegroundColor(in: colorScheme))
                        .cornerRadius(3)
                    }
                    .chartLegend(.hidden)
                    .frame(height: 180)
                    .padding(.vertical, 4)
                    .accessibilityHidden(true)
                }

                ForEach(Array(zip(data, shares)), id: \.0.id) { item, share in
                    row(for: item, share: share)
                }
            }
        }
    }

    private func row(for item: CategoryAmountDatum, share: Int) -> some View {
        HStack(spacing: 10) {
            Group {
                if let emoji = CategoryIcon.emoji(from: item.iconRaw) {
                    Text(emoji)
                } else {
                    Image(systemName: item.iconName)
                        .foregroundStyle(item.color.categoryForegroundColor(in: colorScheme))
                }
            }
            .frame(width: 24)
            .accessibilityHidden(true)

            Text(item.name)
                .lineLimit(2)

            Spacer(minLength: 8)

            Text(FinancePercent.shareText(share, value: item.amountDouble))
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Text(item.amount.asCurrency(code: currencyCode))
                .fontWeight(.medium)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .layoutPriority(1)
        }
        .font(.subheadline)
        .accessibilityElement(children: .combine)
    }
}
