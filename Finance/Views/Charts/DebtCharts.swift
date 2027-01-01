//
//  DebtCharts.swift
//  Finance
//

import Charts
import SwiftUI

/// Lo que queda por pagar, del inicio a la última cuota: línea continua hasta hoy y discontinua después.
struct DebtEvolutionChart: View {
    @AppStorage(HideBalances.storageKey) private var hideBalances = false

    let evolution: DebtCalculator.Evolution
    let currencyCode: String

    private struct Point: Identifiable {
        let id: Int
        let date: Date
        let amount: Double
    }

    private func points(_ balances: [DebtCalculator.BalancePoint]) -> [Point] {
        balances.enumerated().map { Point(id: $0.offset, date: $0.element.date, amount: debtChartValue($0.element.balance)) }
    }

    var body: some View {
        let paid = points(evolution.paid)
        let pending = points(evolution.pending)

        VStack(alignment: .leading, spacing: 10) {
            Chart {
                ForEach(paid) { point in
                    AreaMark(x: .value("Fecha", point.date), y: .value("Queda", point.amount))
                        .foregroundStyle(Color.financeAccent.opacity(0.15))
                    LineMark(
                        x: .value("Fecha", point.date),
                        y: .value("Queda", point.amount),
                        series: .value("Serie", "Pagado")
                    )
                    .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                    .foregroundStyle(Color.financeAccent)
                }

                ForEach(pending) { point in
                    LineMark(
                        x: .value("Fecha", point.date),
                        y: .value("Queda", point.amount),
                        series: .value("Serie", "Pendiente")
                    )
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, dash: [4, 5]))
                    .foregroundStyle(Color.secondary)
                }

                if let current = paid.last {
                    PointMark(x: .value("Fecha", current.date), y: .value("Queda", current.amount))
                        .symbolSize(45)
                        .foregroundStyle(Color.financeAccent)
                }
            }
            .chartXScale(domain: domain)
            .chartXAxis {
                AxisMarks(values: axisDates) { value in
                    AxisValueLabel(anchor: anchor(for: value.index)) {
                        if let date = value.as(Date.self) {
                            Text(date.formatted(.dateTime.month(.abbreviated).year().locale(debtChartLocale)))
                        }
                    }
                }
            }
            .chartYAxis { debtAmountAxis(hidden: hideBalances, currencyCode: currencyCode) }
            .frame(height: 190)

            DebtChartLegend(items: pending.isEmpty ? [("Hasta ahora", .line)] : [
                ("Hasta ahora", .line), ("Si pagas cada cuota", .dashed)
            ])
        }
        .accessibilityHidden(true)
    }

    private var domain: ClosedRange<Date> {
        let dates = (evolution.paid + evolution.pending).map(\.date)
        let first = dates.min() ?? Date()
        return first...max(dates.max() ?? first, first.addingTimeInterval(86_400))
    }

    /// Inicio, mitad y final: se leen siempre, dure meses o décadas.
    private var axisDates: [Date] {
        let middle = domain.lowerBound.addingTimeInterval(domain.upperBound.timeIntervalSince(domain.lowerBound) / 2)
        return [domain.lowerBound, middle, domain.upperBound]
    }

    private func anchor(for index: Int) -> UnitPoint {
        switch index {
        case 0: .topLeading
        case 1: .top
        default: .topTrailing
        }
    }
}

/// Cuánto de cada cuota pendiente baja la deuda y cuánto son intereses, por años o por meses.
struct DebtInstallmentsChart: View {
    @AppStorage(HideBalances.storageKey) private var hideBalances = false

    let schedule: [DebtCalculator.Installment]
    let currencyCode: String

    private struct Bar: Identifiable {
        let id: String
        var principal: Decimal = 0
        var interest: Decimal = 0
    }

    private var bars: [Bar] {
        let style: Date.FormatStyle = schedule.count > 18
            ? .dateTime.year().locale(debtChartLocale)
            : .dateTime.month(.abbreviated).year().locale(debtChartLocale)
        var bars: [Bar] = []
        for installment in schedule {
            let label = installment.date.formatted(style)
            if bars.last?.id != label { bars.append(Bar(id: label)) }
            bars[bars.count - 1].principal += installment.principal
            bars[bars.count - 1].interest += installment.interest
        }
        return bars
    }

    var body: some View {
        let bars = bars
        let labelStep = max(1, Int((Double(bars.count) / 4).rounded(.up)))

        VStack(alignment: .leading, spacing: 10) {
            Chart(bars) { bar in
                BarMark(x: .value("Periodo", bar.id), y: .value("Importe", debtChartValue(bar.principal)))
                    .foregroundStyle(Color.financeAccent)
                BarMark(x: .value("Periodo", bar.id), y: .value("Importe", debtChartValue(bar.interest)))
                    .foregroundStyle(Color.secondary.opacity(0.6))
            }
            .chartXAxis {
                // Con categorías, Charts pinta todas las marcas: las que sobran van sin texto.
                AxisMarks { value in
                    AxisValueLabel {
                        if value.index.isMultiple(of: labelStep), let label = value.as(String.self) {
                            Text(label)
                                .fixedSize()
                        }
                    }
                }
            }
            .chartYAxis { debtAmountAxis(hidden: hideBalances, currencyCode: currencyCode) }
            .frame(height: 170)

            DebtChartLegend(items: [("Baja la deuda", .fill), ("Intereses", .secondaryFill)])
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Piezas comunes

private let debtChartLocale = Locale(identifier: "es_ES")

private func debtChartValue(_ amount: Decimal) -> Double {
    NSDecimalNumber(decimal: amount).doubleValue
}

private func debtAmountAxis(hidden: Bool, currencyCode: String) -> some AxisContent {
    AxisMarks(position: .trailing, values: .automatic(desiredCount: 4)) { value in
        AxisGridLine()
        AxisValueLabel {
            if !hidden, let amount = value.as(Double.self) {
                Text("\(Int(amount).grouped()) \(AppCurrency.symbol(for: currencyCode))")
            }
        }
    }
}

private struct DebtChartLegend: View {
    enum Mark { case line, dashed, fill, secondaryFill }

    let items: [(label: String, mark: Mark)]

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) { content }
            VStack(alignment: .leading, spacing: 4) { content }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    private var content: some View {
        ForEach(items, id: \.label) { item in
            HStack(spacing: 6) {
                symbol(item.mark)
                Text(item.label)
                    .lineLimit(1)
            }
        }
    }

    @ViewBuilder private func symbol(_ mark: Mark) -> some View {
        switch mark {
        case .line: line(Color.financeAccent, StrokeStyle(lineWidth: 2.5, lineCap: .round))
        case .dashed: line(Color.secondary, StrokeStyle(lineWidth: 2, lineCap: .round, dash: [4, 5]))
        case .fill: Circle().fill(Color.financeAccent).frame(width: 8, height: 8)
        case .secondaryFill: Circle().fill(Color.secondary.opacity(0.6)).frame(width: 8, height: 8)
        }
    }

    private func line(_ color: Color, _ style: StrokeStyle) -> some View {
        Path { path in
            path.move(to: CGPoint(x: 1, y: 4))
            path.addLine(to: CGPoint(x: 17, y: 4))
        }
        .stroke(color, style: style)
        .frame(width: 18, height: 8)
    }
}
