//
//  MovementStatsView.swift
//  Finance
//
//  Created by OpenCode on 12/02/2026.
//

import SwiftUI
import SwiftData
import Charts

private enum StatsDomain: String, CaseIterable, Identifiable {
    case movements
    case investments

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .movements:
            return "Movimientos"
        case .investments:
            return "Inversiones"
        }
    }
}

private typealias InvestmentSeriesPoint = InvestmentDailyTotal

private struct InvestmentAccountPerformance: Identifiable {
    let id: UUID
    let accountName: String
    let bankName: String
    let invested: Decimal
    let market: Decimal

    var profit: Decimal {
        market - invested
    }

    var returnPercent: Decimal? {
        guard invested > 0 else { return nil }
        return (profit / invested) * 100
    }
}

private struct MovementPeriodTotals {
    var income: Decimal = 0
    var expense: Decimal = 0
    var movementCount: Int = 0

    var net: Decimal {
        income - expense
    }

    var savingsRate: Decimal? {
        guard income > 0 else { return nil }
        return (net / income) * 100
    }
}

private struct MonthlyBalancePoint: Identifiable {
    let monthStart: Date
    let income: Decimal
    let expense: Decimal

    var id: Date { monthStart }

    var net: Decimal {
        income - expense
    }
}

private struct MovementStatsDerivedData {
    let currentTotals: MovementPeriodTotals
    let comparisonInterval: DateInterval?
    let comparisonTotals: MovementPeriodTotals
    /// Meses que abarcan los gráficos cuando no coinciden con el periodo elegido.
    let chartWindowLabel: String?
    let monthlyBalancePoints: [MonthlyBalancePoint]
    let patrimonyEvolutionPoints: [PatrimonySeriesPoint]
    let expenseByCategory: [CategoryAmountDatum]
    let incomeByCategory: [CategoryAmountDatum]

    var savingsRateDelta: Decimal? {
        guard let current = currentTotals.savingsRate,
              let previous = comparisonTotals.savingsRate else {
            return nil
        }
        return current - previous
    }
}

private struct PatrimonyMovementImpact {
    let date: Date
    let accountID: UUID
    let amount: Decimal
}

private struct PatrimonySnapshotValue {
    let date: Date
    let marketValue: Decimal
}

private struct PatrimonySeriesPoint: Identifiable {
    let date: Date
    let total: Decimal

    var id: Date { date }
}

private extension Decimal {
    var chartValue: Double {
        (self as NSDecimalNumber).doubleValue
    }

    func signedCurrency(code: String) -> String {
        self > 0 ? "+\(asCurrency(code: code))" : asCurrency(code: code)
    }
}

private enum StatsChart {
    static let spanish = Locale(identifier: "es_ES")

    static func axisAmount(_ value: Double, currencyCode: String) -> String {
        if UserDefaults.standard.bool(forKey: HideBalances.storageKey) { return "•••" }

        let symbol = AppCurrency.symbol(for: currencyCode)
        let decimals = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0...2)).locale(spanish)
        if abs(value) >= 1_000_000 {
            return "\((value / 1_000_000).formatted(decimals)) M\(symbol)"
        }
        let number = value == value.rounded() ? Int(value).grouped() : value.formatted(decimals)
        return "\(number) \(symbol)"
    }

    /// Ajusta la escala a los datos para que se aprecien los cambios.
    static func yDomain(for values: [Double]) -> ClosedRange<Double> {
        guard let minimum = values.min(), let maximum = values.max() else { return 0...1 }
        let padding = max((maximum - minimum) * 0.15, abs(maximum) * 0.005, 1)
        return (minimum - padding)...(maximum + padding)
    }
}

private enum MovementDateFilter: String, CaseIterable, Identifiable {
    case all
    case currentMonth
    case previousMonth
    case last3Months
    case currentYear
    case previousYear
    case specificMonth
    case specificYear

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .all:
            return "Todo"
        case .currentMonth:
            return "Mes actual"
        case .previousMonth:
            return "Mes anterior"
        case .last3Months:
            return "Últimos 3 meses"
        case .currentYear:
            return "Año actual"
        case .previousYear:
            return "Año anterior"
        case .specificMonth:
            return "Mes concreto"
        case .specificYear:
            return "Año concreto"
        }
    }
}

struct MovementStatsView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage(AppCurrency.storageKey) private var appCurrencyCode = AppCurrency.fallbackCode
    @Query(sort: \Movement.occurredAt, order: .reverse) private var movements: [Movement]
    @Query(sort: [SortDescriptor(\BankAccount.name)]) private var accounts: [BankAccount]
    @Query(sort: \InvestmentSnapshot.snapshotDate, order: .forward) private var snapshots: [InvestmentSnapshot]

    @State private var selectedDomain: StatsDomain = .movements
    @State private var selectedDateFilter: MovementDateFilter = .currentMonth
    @State private var selectedMonth: Int = Calendar.current.component(.month, from: Date())
    @State private var selectedYear: Int = Calendar.current.component(.year, from: Date())
    @State private var showingPeriodPicker = false
    @State private var showingWrappedHistory = false

    private var calendar: Calendar { .current }

    private var activeAccounts: [BankAccount] {
        accounts.filter(\.isActive)
    }

    private var availableYears: [Int] {
        let movementYears = Set(movements.map { calendar.component(.year, from: $0.occurredAt) })
        let snapshotYears = Set(snapshots.map { calendar.component(.year, from: $0.snapshotDate) })
        let currentYear = calendar.component(.year, from: Date())
        return (movementYears.union(snapshotYears).union([currentYear])).sorted(by: >)
    }

    private var monthOptions: [(Int, String)] {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "es_ES")
        let symbols = formatter.monthSymbols ?? []
        return symbols.enumerated().map { index, symbol in
            (index + 1, symbol.sentenceCased)
        }
    }

    private var activeInterval: DateInterval? {
        let now = Date()
        switch selectedDateFilter {
        case .all:
            return nil
        case .currentMonth:
            return monthInterval(for: now)
        case .previousMonth:
            guard let previous = calendar.date(byAdding: .month, value: -1, to: now) else { return nil }
            return monthInterval(for: previous)
        case .last3Months:
            guard let start = calendar.date(byAdding: .month, value: -3, to: now) else { return nil }
            return DateInterval(start: start, end: now)
        case .currentYear:
            return yearInterval(for: calendar.component(.year, from: now))
        case .previousYear:
            return yearInterval(for: calendar.component(.year, from: now) - 1)
        case .specificMonth:
            return monthInterval(month: selectedMonth, year: selectedYear)
        case .specificYear:
            return yearInterval(for: selectedYear)
        }
    }

    private var investmentAccounts: [BankAccount] {
        activeAccounts.filter { $0.accountType == .investment }
    }

    private var filteredInvestmentSnapshots: [InvestmentSnapshot] {
        let investmentSnapshots = snapshots.filter { $0.account?.accountType == .investment && $0.account?.isActive == true }
        guard let activeInterval else { return investmentSnapshots }
        return investmentSnapshots.filter { activeInterval.contains($0.snapshotDate) }
    }

    private var investmentSeries: [InvestmentSeriesPoint] {
        let investmentSnapshots = snapshots.filter {
            $0.account?.accountType == .investment && $0.account?.isActive == true
        }
        let allDailyTotals = InvestmentSnapshot.aggregatedDailyTotals(
            from: investmentSnapshots,
            calendar: calendar
        )
        let periodTotals = activeInterval.map { interval in
            allDailyTotals.filter { interval.contains($0.date) }
        } ?? allDailyTotals

        guard !periodTotals.isEmpty else {
            guard selectedDateFilter == .all && !investmentAccounts.isEmpty else { return [] }
            let today = calendar.startOfDay(for: Date())
            let invested = investmentAccounts.reduce(Decimal.zero) { $0 + $1.effectiveInvestedAmount }
            let market = investmentAccounts.reduce(Decimal.zero) { $0 + $1.effectiveMarketValue }
            return [InvestmentSeriesPoint(id: today, date: today, invested: invested, market: market)]
        }

        return periodTotals
    }

    private var investmentBreakdownByAccount: [InvestmentAccountPerformance] {
        let grouped = Dictionary(grouping: filteredInvestmentSnapshots.compactMap { snapshot -> (UUID, InvestmentSnapshot)? in
            guard let accountId = snapshot.account?.id else { return nil }
            return (accountId, snapshot)
        }) { pair in
            pair.0
        }

        let rowsFromSnapshots = grouped.values.compactMap { snapshots -> InvestmentAccountPerformance? in
            guard let latest = InvestmentSnapshot.dailySnapshots(
                from: snapshots.map { $0.1 },
                calendar: calendar
            ).last,
                  let account = latest.account else {
                return nil
            }

            return InvestmentAccountPerformance(
                id: account.id,
                accountName: account.name,
                bankName: account.bankDisplayName,
                invested: latest.investedAmount,
                market: latest.marketValue
            )
        }

        if !rowsFromSnapshots.isEmpty {
            return rowsFromSnapshots.sorted { $0.profit > $1.profit }
        }

        if selectedDateFilter == .all {
            return investmentAccounts.map { account in
                InvestmentAccountPerformance(
                    id: account.id,
                    accountName: account.name,
                    bankName: account.bankDisplayName,
                    invested: account.effectiveInvestedAmount,
                    market: account.effectiveMarketValue
                )
            }
            .sorted { $0.profit > $1.profit }
        }

        return []
    }

    private func comparisonTitle(for interval: DateInterval) -> String {
        switch selectedDateFilter {
        case .last3Months, .all:
            return "Comparado con los 3 meses previos"
        case .currentMonth, .previousMonth, .specificMonth:
            return "Comparado con \(monthYear(interval.start))"
        case .currentYear, .previousYear, .specificYear:
            return "Comparado con \(calendar.component(.year, from: interval.start))"
        }
    }

    private func monthYear(_ date: Date) -> String {
        date.formatted(.dateTime.month(.wide).year().locale(StatsChart.spanish))
    }

    /// Con menos de seis meses elegidos, los gráficos enseñan los seis que terminan en el periodo.
    private func chartWindow(at now: Date, activeInterval: DateInterval?) -> (interval: DateInterval, label: String?) {
        let currentMonth = startOfMonth(for: now)

        guard let activeInterval else {
            let start = calendar.date(byAdding: .month, value: -11, to: currentMonth) ?? currentMonth
            return (DateInterval(start: start, end: now), "Últimos 12 meses")
        }

        let end = activeInterval.start < now ? min(activeInterval.end, now) : activeInterval.end
        let interval = DateInterval(start: activeInterval.start, end: end)
        let months = monthStarts(in: interval)
        guard months.count < 6,
              let lastMonth = months.last,
              let start = calendar.date(byAdding: .month, value: -5, to: lastMonth) else {
            return (interval, nil)
        }

        let label = lastMonth == currentMonth
            ? "Últimos 6 meses"
            : "6 meses hasta \(lastMonth.formatted(.dateTime.month(.abbreviated).year().locale(StatsChart.spanish)))"
        return (DateInterval(start: start, end: end), label)
    }

    private var latestWrappedMonth: WrappedMonth? {
        MonthlyWrappedService.latestClosedMonth(from: movements)
    }

    private func monthlyBalancePoints(in interval: DateInterval) -> [MonthlyBalancePoint] {
        let movementsInWindow = movements.filter { interval.contains($0.occurredAt) }

        var groupedTotals: [Date: (income: Decimal, expense: Decimal)] = [:]

        for movement in movementsInWindow {
            let monthStart = startOfMonth(for: movement.occurredAt)
            var bucket = groupedTotals[monthStart] ?? (0, 0)

            switch movement.type {
            case .expense:
                bucket.expense += movement.statsExpenseAmount
            case .income:
                bucket.income += movement.statsIncomeAmount
            case .transfer:
                continue
            }

            groupedTotals[monthStart] = bucket
        }

        return monthStarts(in: interval).map { monthStart in
            let bucket = groupedTotals[monthStart] ?? (0, 0)
            return MonthlyBalancePoint(
                monthStart: monthStart,
                income: bucket.income,
                expense: bucket.expense
            )
        }
    }

    private func patrimonyEvolutionPoints(in interval: DateInterval, now: Date) -> [PatrimonySeriesPoint] {
        guard !accounts.isEmpty else { return [] }

        let intervalEnd = min(interval.end, now)
        var pointDates = monthStarts(in: interval).filter { $0 <= intervalEnd }

        if pointDates.isEmpty {
            pointDates = [intervalEnd]
        } else if !calendar.isDate(pointDates.last ?? intervalEnd, inSameDayAs: intervalEnd) {
            pointDates.append(intervalEnd)
        }

        return makePatrimonySeries(pointDates: pointDates)
    }

    private func makeMovementStatsDerivedData() -> MovementStatsDerivedData {
        let now = Date()
        let selectedInterval = activeInterval
        let selectedMovements = selectedInterval.map { interval in
            movements.filter { interval.contains($0.occurredAt) }
        } ?? movements
        let currentTotals = movementTotals(for: selectedMovements)
        let currentComparisonInterval = makeComparisonInterval(for: selectedInterval)
        let comparisonMovements = currentComparisonInterval.map { interval in
            movements.filter { interval.contains($0.occurredAt) }
        } ?? []
        let window = chartWindow(at: now, activeInterval: selectedInterval)

        return MovementStatsDerivedData(
            currentTotals: currentTotals,
            comparisonInterval: currentComparisonInterval,
            comparisonTotals: movementTotals(for: comparisonMovements),
            chartWindowLabel: window.label,
            monthlyBalancePoints: monthlyBalancePoints(in: window.interval),
            patrimonyEvolutionPoints: patrimonyEvolutionPoints(in: window.interval, now: now),
            expenseByCategory: categoryData(for: .expense, movements: selectedMovements),
            incomeByCategory: categoryData(for: .income, movements: selectedMovements)
        )
    }

    private func makeComparisonInterval(for interval: DateInterval?) -> DateInterval? {
        guard let interval else { return nil }

        switch selectedDateFilter {
        case .all:
            return nil
        case .currentMonth, .previousMonth, .specificMonth:
            guard let previousMonthDate = calendar.date(byAdding: .month, value: -1, to: interval.start) else { return nil }
            return monthInterval(for: previousMonthDate)
        case .last3Months:
            guard let start = calendar.date(byAdding: .month, value: -3, to: interval.start) else { return nil }
            return DateInterval(start: start, end: interval.start)
        case .currentYear, .previousYear, .specificYear:
            let comparisonYear = calendar.component(.year, from: interval.start) - 1
            return yearInterval(for: comparisonYear)
        }
    }

    private func makePatrimonySeries(pointDates: [Date]) -> [PatrimonySeriesPoint] {
        guard !pointDates.isEmpty else { return [] }

        var impacts: [PatrimonyMovementImpact] = []
        impacts.reserveCapacity(movements.count * 2)
        for movement in movements {
            switch movement.type {
            case .expense:
                if let accountID = movement.account?.id {
                    impacts.append(PatrimonyMovementImpact(date: movement.occurredAt, accountID: accountID, amount: -movement.amount))
                }
            case .income:
                if let accountID = movement.account?.id {
                    impacts.append(PatrimonyMovementImpact(date: movement.occurredAt, accountID: accountID, amount: movement.amount))
                }
            case .transfer:
                if let accountID = movement.account?.id {
                    impacts.append(PatrimonyMovementImpact(date: movement.occurredAt, accountID: accountID, amount: -movement.amount))
                }
                if let accountID = movement.destinationAccount?.id {
                    impacts.append(PatrimonyMovementImpact(date: movement.occurredAt, accountID: accountID, amount: movement.amount))
                }
            }
        }
        impacts.sort { $0.date > $1.date }

        var balances = Dictionary(uniqueKeysWithValues: accounts.map { ($0.id, $0.balance) })

        var snapshotsByAccount: [UUID: [PatrimonySnapshotValue]] = [:]
        for snapshot in snapshots {
            guard let accountID = snapshot.account?.id else { continue }
            snapshotsByAccount[accountID, default: []].append(
                PatrimonySnapshotValue(date: snapshot.snapshotDate, marketValue: snapshot.marketValue)
            )
        }
        for accountID in snapshotsByAccount.keys {
            snapshotsByAccount[accountID]?.sort { $0.date > $1.date }
        }
        var snapshotIndices = Dictionary(uniqueKeysWithValues: snapshotsByAccount.keys.map { ($0, 0) })

        var result: [PatrimonySeriesPoint] = []
        result.reserveCapacity(pointDates.count)
        var impactIndex = 0

        for date in pointDates.reversed() {
            // `historicalBalance` used a strict `>` comparison. Keep that boundary
            // so a movement recorded exactly at a chart point remains included there.
            while impactIndex < impacts.count, impacts[impactIndex].date > date {
                let impact = impacts[impactIndex]
                balances[impact.accountID, default: 0] -= impact.amount
                impactIndex += 1
            }

            var total = Decimal.zero
            for account in accounts where account.isVisibleInPatrimony(at: date) {
                if account.isInvestmentAccount,
                   let accountSnapshots = snapshotsByAccount[account.id],
                   !accountSnapshots.isEmpty {
                    var index = snapshotIndices[account.id] ?? 0
                    while index < accountSnapshots.count, accountSnapshots[index].date > date {
                        index += 1
                    }
                    snapshotIndices[account.id] = index

                    if index < accountSnapshots.count {
                        total += accountSnapshots[index].marketValue
                    } else {
                        // Conservative fallback: preserve the original earliest-snapshot
                        // behavior when no snapshot is old enough for this date.
                        total += accountSnapshots[accountSnapshots.count - 1].marketValue
                    }
                } else {
                    total += balances[account.id, default: account.balance]
                }
            }
            result.append(PatrimonySeriesPoint(date: date, total: total))
        }

        return Array(result.reversed())
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    VStack(spacing: 12) {
                        domainPicker
                        periodRow
                    }

                    if selectedDomain == .movements {
                        movementsContent
                    } else {
                        investmentsContent
                    }
                }
                .padding(.top, 16)
                .padding(.bottom, 40)
                .financePageMargins()
                .containerRelativeFrame(.horizontal)
            }
            .financeGlassPageBackground()
            .navigationTitle("Estadísticas")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    FinanceCloseButton { dismiss() }
                }

                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showingWrappedHistory = true
                    } label: {
                        Image(systemName: "calendar.badge.clock")
                    }
                    .disabled(latestWrappedMonth == nil)
                    .accessibilityLabel("Abrir resumen mensual")
                }
            }
            .onAppear {
                if !availableYears.contains(selectedYear), let first = availableYears.first {
                    selectedYear = first
                }
            }
            .sheet(isPresented: $showingPeriodPicker) {
                PeriodPickerSheet(
                    filter: $selectedDateFilter,
                    month: $selectedMonth,
                    year: $selectedYear,
                    monthOptions: monthOptions,
                    availableYears: availableYears
                )
            }
            .sheet(isPresented: $showingWrappedHistory) {
                MonthlyWrappedHistoryView(initialMonth: latestWrappedMonth)
            }
        }
    }

    private var domainPicker: some View {
        Picker("Ámbito", selection: $selectedDomain) {
            ForEach(StatsDomain.allCases) { domain in
                Text(domain.displayName).tag(domain)
            }
        }
        .pickerStyle(.segmented)
    }

    private var periodRow: some View {
        FinanceSelectionRow("Periodo", value: periodTitle, detail: periodDetail) {
            showingPeriodPicker = true
        }
        .financeGlassCard()
    }

    private var periodTitle: String {
        switch selectedDateFilter {
        case .specificMonth:
            return activeInterval.map { monthYear($0.start).sentenceCased } ?? selectedDateFilter.displayName
        case .specificYear:
            return "Año \(selectedYear)"
        default:
            return selectedDateFilter.displayName
        }
    }

    private var periodDetail: String? {
        guard let activeInterval else { return nil }

        switch selectedDateFilter {
        case .currentMonth, .previousMonth:
            return monthYear(activeInterval.start).sentenceCased
        case .last3Months:
            return "Desde el \(activeInterval.start.asSpanishShortDate())"
        case .currentYear, .previousYear:
            return String(calendar.component(.year, from: activeInterval.start))
        case .all, .specificMonth, .specificYear:
            return nil
        }
    }

    private var chartSelectionResetID: String {
        "\(selectedDateFilter.rawValue)-\(selectedMonth)-\(selectedYear)"
    }

    // MARK: - Movimientos

    @ViewBuilder
    private var movementsContent: some View {
        if movements.isEmpty {
            FinanceEmptyStateContent(
                "Sin movimientos",
                systemImage: "arrow.left.arrow.right.circle",
                description: Text("Registra movimientos en la pestaña Movimientos para ver estadísticas")
            )
            .frame(maxWidth: .infinity)
            .padding(.top, 36)
        } else {
            let data = makeMovementStatsDerivedData()

            totalsBlock(data.currentTotals)

            CategoryPieChart(
                title: "Gastos por categoría",
                emptyText: "No hay gastos en este periodo.",
                data: data.expenseByCategory,
                currencyCode: appCurrencyCode
            )

            CategoryPieChart(
                title: "Ingresos por categoría",
                emptyText: "No hay ingresos en este periodo.",
                data: data.incomeByCategory,
                currencyCode: appCurrencyCode
            )

            monthlyBalanceBlock(points: data.monthlyBalancePoints, windowLabel: data.chartWindowLabel)

            FinanceBlock("Patrimonio") {
                PatrimonyChartContentView(
                    points: data.patrimonyEvolutionPoints,
                    currencyCode: appCurrencyCode,
                    selectionResetID: chartSelectionResetID
                )
            } accessory: {
                windowText(data.chartWindowLabel)
            }

            comparisonBlock(data: data)
        }
    }

    private func totalsBlock(_ totals: MovementPeriodTotals) -> some View {
        FinanceBlock("Totales") {
            FinanceValueRow("Ingresos", value: totals.income.asCurrency(code: appCurrencyCode), valueColor: .green)
            FinanceValueRow("Gastos", value: totals.expense.asCurrency(code: appCurrencyCode))
            FinanceValueRow(
                "Balance",
                value: totals.net.asCurrency(code: appCurrencyCode),
                valueColor: totals.net.isNegative ? .red : .primary
            )
            if let savingsRate = totals.savingsRate {
                FinanceValueRow("Tasa de ahorro", value: FinancePercent.text(savingsRate))
            }
            FinanceValueRow("Movimientos", value: totals.movementCount.grouped())
        }
    }

    @ViewBuilder
    private func windowText(_ label: String?) -> some View {
        if let label {
            Text(label)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
    }

    private func monthlyBalanceBlock(points: [MonthlyBalancePoint], windowLabel: String?) -> some View {
        FinanceBlock("Balance por meses") {
            if points.allSatisfy({ $0.income == 0 && $0.expense == 0 }) {
                Text("No hay ingresos ni gastos en estos meses.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                Chart(points) { point in
                    BarMark(
                        x: .value("Mes", point.monthStart, unit: .month),
                        y: .value("Importe", point.income.chartValue)
                    )
                    .position(by: .value("Serie", "Ingresos"))
                    .foregroundStyle(by: .value("Serie", "Ingresos"))
                    .cornerRadius(3)

                    BarMark(
                        x: .value("Mes", point.monthStart, unit: .month),
                        y: .value("Importe", point.expense.chartValue)
                    )
                    .position(by: .value("Serie", "Gastos"))
                    .foregroundStyle(by: .value("Serie", "Gastos"))
                    .cornerRadius(3)

                    LineMark(
                        x: .value("Mes", point.monthStart, unit: .month),
                        y: .value("Importe", point.net.chartValue)
                    )
                    .foregroundStyle(by: .value("Serie", "Balance"))
                    .symbol(.circle)
                    .symbolSize(28)
                    .lineStyle(StrokeStyle(lineWidth: 2))
                }
                .frame(height: 220)
                .chartForegroundStyleScale([
                    "Ingresos": Color.green,
                    "Gastos": Color.secondary.opacity(0.5),
                    "Balance": Color.financeAccent
                ])
                .chartLegend(position: .bottom, alignment: .leading)
                .chartXAxis {
                    AxisMarks(values: .stride(by: .month)) { _ in
                        AxisValueLabel(
                            format: .dateTime.month(.abbreviated).locale(StatsChart.spanish),
                            centered: true,
                            collisionResolution: .greedy
                        )
                    }
                }
                .statsAmountAxis(currencyCode: appCurrencyCode)
            }
        } accessory: {
            windowText(windowLabel)
        }
    }

    @ViewBuilder
    private func comparisonBlock(data: MovementStatsDerivedData) -> some View {
        if let interval = data.comparisonInterval {
            let current = data.currentTotals
            let previous = data.comparisonTotals

            FinanceBlock(comparisonTitle(for: interval)) {
                comparisonRow("Ingresos", current: current.income, previous: previous.income, highlightsIncrease: true)
                comparisonRow("Gastos", current: current.expense, previous: previous.expense)
                comparisonRow("Balance", current: current.net, previous: previous.net, highlightsIncrease: true)

                if current.savingsRate != nil || previous.savingsRate != nil {
                    FinanceValueRow(
                        "Tasa de ahorro",
                        value: data.savingsRateDelta.map { FinancePercent.points($0) } ?? "—",
                        detail: "Antes \(previous.savingsRate.map { FinancePercent.text($0) } ?? "sin ingresos")",
                        valueColor: (data.savingsRateDelta ?? 0) > 0 ? .green : .primary
                    )
                }
            }
        }
    }

    private func comparisonRow(
        _ title: String,
        current: Decimal,
        previous: Decimal,
        highlightsIncrease: Bool = false
    ) -> some View {
        let delta = current - previous
        return FinanceValueRow(
            title,
            value: delta == 0 ? "Igual" : delta.signedCurrency(code: appCurrencyCode),
            detail: "Antes \(previous.asCurrency(code: appCurrencyCode))",
            valueColor: highlightsIncrease && delta > 0 ? .green : .primary
        )
    }

    // MARK: - Inversiones

    @ViewBuilder
    private var investmentsContent: some View {
        if investmentAccounts.isEmpty {
            FinanceEmptyStateContent(
                "Sin cuentas de inversión",
                systemImage: "chart.line.uptrend.xyaxis",
                description: Text("Crea una cuenta de tipo Inversión para ver su evolución y rentabilidad")
            )
            .frame(maxWidth: .infinity)
            .padding(.top, 36)
        } else {
            let series = investmentSeries

            if series.isEmpty {
                VStack(spacing: 16) {
                    FinanceEmptyStateContent(
                        "Sin datos para este periodo",
                        systemImage: "calendar.badge.exclamationmark",
                        description: Text("Elige otro periodo o registra el valor de tus inversiones en esas fechas")
                    )

                    if selectedDateFilter != .all {
                        Button("Ver todo") {
                            selectedDateFilter = .all
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 36)
            } else {
                investmentReturnBlock(for: series)

                FinanceBlock("Evolución") {
                    InvestmentChartContentView(
                        series: series,
                        currencyCode: appCurrencyCode,
                        selectionResetID: chartSelectionResetID
                    )
                }

                investmentBreakdownBlock(rows: investmentBreakdownByAccount)
            }
        }
    }

    private func investmentReturnBlock(for series: [InvestmentSeriesPoint]) -> some View {
        let invested = series.last?.invested ?? 0
        let profit = (series.last?.market ?? 0) - invested
        let returnPercent: Decimal? = invested > 0 ? (profit / invested) * 100 : nil

        return FinanceBlock("Rentabilidad") {
            FinanceValueRow(
                profit.isNegative ? "Pérdida" : "Ganancia",
                value: profit.signedCurrency(code: appCurrencyCode),
                detail: returnPercent.map { FinancePercent.text($0, signed: true) },
                valueColor: returnColor(profit)
            )

            if let annualized = InvestmentReturnService.annualizedReturn(from: filteredInvestmentSnapshots) {
                FinanceValueRow(
                    "Al año",
                    value: FinancePercent.text(annualized.percent, signed: true),
                    detail: "\(annualized.profitText(currencyCode: appCurrencyCode))\n\(annualized.noteText)",
                    valueColor: returnColor(annualized.percent)
                )
            }

            if let maximum = InvestmentDailyTotal.maximumReturnPercent(in: series) {
                FinanceValueRow(
                    "Máxima",
                    value: FinancePercent.text(maximum.value, signed: true),
                    detail: [
                        maximum.monetaryValue?.signedCurrency(code: appCurrencyCode),
                        "el \(maximum.date.asSpanishShortDate())"
                    ].compactMap { $0 }.joined(separator: " "),
                    valueColor: returnColor(maximum.value)
                )
            }
        }
    }

    private func investmentBreakdownBlock(rows: [InvestmentAccountPerformance]) -> some View {
        FinanceBlock("Rentabilidad por cuenta") {
            ForEach(rows) { row in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.accountName)
                        Text(row.bankName)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Spacer(minLength: 8)

                    VStack(alignment: .trailing, spacing: 2) {
                        Text(row.profit.signedCurrency(code: appCurrencyCode))
                            .fontWeight(.medium)
                            .foregroundStyle(returnColor(row.profit))
                        if let returnPercent = row.returnPercent {
                            Text(FinancePercent.text(returnPercent, signed: true))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                }
                .font(.subheadline)
                .accessibilityElement(children: .combine)

                if row.id != rows.last?.id {
                    Divider()
                }
            }
        }
    }

    private func returnColor(_ value: Decimal) -> Color {
        value == 0 ? .primary : (value.isNegative ? .red : .green)
    }

    private func movementTotals(for movements: [Movement]) -> MovementPeriodTotals {
        var totals = MovementPeriodTotals()

        for movement in movements {
            switch movement.type {
            case .expense:
                totals.expense += movement.statsExpenseAmount
                totals.movementCount += 1
            case .income:
                totals.income += movement.statsIncomeAmount
                totals.movementCount += 1
            case .transfer:
                totals.movementCount += 1
            }
        }

        return totals
    }

    private func startOfMonth(for date: Date) -> Date {
        calendar.date(from: calendar.dateComponents([.year, .month], from: date)) ?? calendar.startOfDay(for: date)
    }

    private func monthStarts(in interval: DateInterval) -> [Date] {
        var months: [Date] = []
        var cursor = startOfMonth(for: interval.start)

        while cursor < interval.end {
            months.append(cursor)
            guard let next = calendar.date(byAdding: .month, value: 1, to: cursor) else {
                break
            }
            cursor = next
        }

        return months
    }

    private func monthInterval(for date: Date) -> DateInterval? {
        let start = calendar.date(from: calendar.dateComponents([.year, .month], from: date))
        guard let start else { return nil }
        guard let end = calendar.date(byAdding: .month, value: 1, to: start) else { return nil }
        return DateInterval(start: start, end: end)
    }

    private func monthInterval(month: Int, year: Int) -> DateInterval? {
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = 1

        guard let start = calendar.date(from: components) else { return nil }
        guard let end = calendar.date(byAdding: .month, value: 1, to: start) else { return nil }
        return DateInterval(start: start, end: end)
    }

    private func yearInterval(for year: Int) -> DateInterval? {
        var components = DateComponents()
        components.year = year
        components.month = 1
        components.day = 1

        guard let start = calendar.date(from: components) else { return nil }
        guard let end = calendar.date(byAdding: .year, value: 1, to: start) else { return nil }
        return DateInterval(start: start, end: end)
    }

    private func categoryData(for type: MovementType, movements: [Movement]) -> [CategoryAmountDatum] {
        let selectedMovements = movements.filter { movement in
            movement.type == type && (type != .income || !movement.isReimbursementIncome)
        }
        let grouped = Dictionary(grouping: selectedMovements) { movement in
            movement.category?.id.uuidString ?? "no-category"
        }

        return grouped.compactMap { key, groupedMovements in
            guard let first = groupedMovements.first else { return nil }
            let total = groupedMovements.reduce(Decimal(0)) { partial, movement in
                switch type {
                case .expense:
                    return partial + movement.statsExpenseAmount
                case .income:
                    return partial + movement.statsIncomeAmount
                case .transfer:
                    return partial
                }
            }
            return CategoryAmountDatum(
                id: key,
                name: first.category?.name ?? "Sin categoría",
                iconName: first.category?.iconName ?? "tag",
                iconRaw: first.category?.iconRaw,
                color: first.category?.color ?? .gray,
                amount: total,
                movementCount: groupedMovements.count
            )
        }
        .sorted { $0.amount > $1.amount }
    }
}

private struct PatrimonyChartContentView: View {
    let points: [PatrimonySeriesPoint]
    let currencyCode: String
    let selectionResetID: String

    @State private var selectedDate: Date?

    private let xDomain: ClosedRange<Date>
    private let yDomain: ClosedRange<Double>
    private let labelledMonths: [Date]

    init(points: [PatrimonySeriesPoint], currencyCode: String, selectionResetID: String) {
        self.points = points
        self.currencyCode = currencyCode
        self.selectionResetID = selectionResetID
        self.xDomain = StatsChart.xDomain(for: points.map(\.date))
        self.yDomain = StatsChart.yDomain(for: points.map(\.total.chartValue))
        // El último punto es «hoy» o el cierre del periodo, no el comienzo de un mes nuevo.
        self.labelledMonths = points.count > 1 ? points.dropLast().map(\.date) : points.map(\.date)
    }

    var body: some View {
        Group {
            if let highlighted = points.first(where: { $0.date == selectedDate }) ?? points.last {
                chart(highlighting: highlighted)

                FinanceValueRow(
                    highlighted.date.asSpanishShortDate(),
                    value: highlighted.total.asCurrency(code: currencyCode),
                    valueColor: highlighted.total.isNegative ? .red : .primary
                )

                if points.count > 1, let first = points.first, let last = points.last {
                    let change = last.total - first.total
                    FinanceValueRow(
                        "Cambio desde el \(first.date.asSpanishShortDate())",
                        value: change.signedCurrency(code: currencyCode),
                        valueColor: change > 0 ? .green : .primary
                    )
                }

                Text("Suma tus cuentas, sin restar las deudas.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text("Crea al menos una cuenta para ver cómo cambia tu patrimonio.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .onChange(of: selectionResetID) { _, _ in
            selectedDate = nil
        }
    }

    private func chart(highlighting highlighted: PatrimonySeriesPoint) -> some View {
        Chart {
            ForEach(points) { point in
                LineMark(
                    x: .value("Fecha", point.date),
                    y: .value("Patrimonio", point.total.chartValue)
                )
                .foregroundStyle(Color.financeAccent)
                .interpolationMethod(.monotone)
                .lineStyle(StrokeStyle(lineWidth: 2.4))
            }

            if selectedDate != nil {
                RuleMark(x: .value("Selección", highlighted.date))
                    .foregroundStyle(.secondary.opacity(0.35))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
            }

            PointMark(
                x: .value("Fecha", highlighted.date),
                y: .value("Patrimonio", highlighted.total.chartValue)
            )
            .symbolSize(60)
            .foregroundStyle(Color.financeAccent)
        }
        .frame(height: 220)
        .chartXScale(domain: xDomain)
        .chartYScale(domain: yDomain)
        .chartXAxis {
            AxisMarks(values: labelledMonths) { _ in
                AxisGridLine()
                AxisValueLabel(
                    format: .dateTime.month(.abbreviated).locale(StatsChart.spanish),
                    collisionResolution: .greedy
                )
            }
        }
        .statsAmountAxis(currencyCode: currencyCode)
        .statsScrubbing(dates: points.map(\.date), selection: $selectedDate)
    }
}

private struct InvestmentChartContentView: View {
    let series: [InvestmentSeriesPoint]
    let currencyCode: String
    let selectionResetID: String

    @State private var selectedDate: Date?

    private let investedColor = Color.secondary
    private let marketColor = Color.financeAccent
    private let xDomain: ClosedRange<Date>
    private let yDomain: ClosedRange<Double>
    private let renderSeries: [InvestmentSeriesPoint]

    init(
        series: [InvestmentSeriesPoint],
        currencyCode: String,
        selectionResetID: String
    ) {
        self.series = series
        self.currencyCode = currencyCode
        self.selectionResetID = selectionResetID
        self.xDomain = StatsChart.xDomain(for: series.map(\.date))
        self.yDomain = StatsChart.yDomain(
            for: series.flatMap { [$0.invested.chartValue, $0.market.chartValue] }
        )
        self.renderSeries = Self.visualSeries(for: series)
    }

    var body: some View {
        Group {
            if let highlighted = series.first(where: { $0.date == selectedDate }) ?? series.last {
                chart(highlighting: highlighted)

                Text(highlighted.date.asSpanishShortDate())
                    .font(.caption)
                    .foregroundStyle(.secondary)
                valueRow("Valor", color: marketColor, amount: highlighted.market)
                valueRow("Aportado", color: investedColor, amount: highlighted.invested)

                if series.count == 1 {
                    Text("Solo hay un registro. Con más días verás la tendencia.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .onChange(of: selectionResetID) { _, _ in
            selectedDate = nil
        }
    }

    private func chart(highlighting highlighted: InvestmentSeriesPoint) -> some View {
        Chart {
            ForEach(renderSeries) { point in
                LineMark(
                    x: .value("Fecha", point.date),
                    y: .value("Aportado", point.invested.chartValue),
                    series: .value("Serie", "Aportado")
                )
                .foregroundStyle(investedColor)
                .interpolationMethod(.stepEnd)
                .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [5, 3]))

                LineMark(
                    x: .value("Fecha", point.date),
                    y: .value("Valor", point.market.chartValue),
                    series: .value("Serie", "Valor")
                )
                .foregroundStyle(marketColor)
                .interpolationMethod(.monotone)
                .lineStyle(StrokeStyle(lineWidth: 2.4))
            }

            if selectedDate != nil {
                RuleMark(x: .value("Selección", highlighted.date))
                    .foregroundStyle(.secondary.opacity(0.35))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
            }

            PointMark(
                x: .value("Fecha", highlighted.date),
                y: .value("Valor", highlighted.market.chartValue)
            )
            .symbolSize(60)
            .foregroundStyle(marketColor)
        }
        .frame(height: 220)
        .chartXScale(domain: xDomain)
        .chartYScale(domain: yDomain)
        .chartXAxis {
            AxisMarks(values: StatsChart.spacedDays(in: xDomain)) { _ in
                AxisGridLine()
                AxisValueLabel(format: dateFormat, collisionResolution: .greedy)
            }
        }
        .statsAmountAxis(currencyCode: currencyCode)
        .statsScrubbing(dates: series.map(\.date), selection: $selectedDate)
    }

    private var dateFormat: Date.FormatStyle {
        let isLongerThanAYear = xDomain.upperBound.timeIntervalSince(xDomain.lowerBound) > 366 * 86_400
        let format = Date.FormatStyle.dateTime.month(.abbreviated).locale(StatsChart.spanish)
        return isLongerThanAYear ? format.year(.twoDigits) : format.day()
    }

    private func valueRow(_ title: String, color: Color, amount: Decimal) -> some View {
        HStack(spacing: 8) {
            Circle()
                .fill(color)
                .frame(width: 10, height: 10)
                .accessibilityHidden(true)
            FinanceValueRow(title, value: amount.asCurrency(code: currencyCode))
        }
    }

    private static func visualSeries(for series: [InvestmentSeriesPoint]) -> [InvestmentSeriesPoint] {
        let maximumPointCount = 512
        guard series.count > maximumPointCount else { return series }

        // Keep the first/last samples and each bucket's extrema. This bounds the
        // number of marks while retaining sharp movements in either plotted line.
        let bucketCount = max(maximumPointCount / 4, 1)
        let bucketSize = Int(ceil(Double(series.count) / Double(bucketCount)))
        var selectedIndices = Set<Int>()

        for bucket in 0..<bucketCount {
            let start = bucket * bucketSize
            guard start < series.count else { break }
            let end = min(start + bucketSize, series.count)
            let indices = start..<end
            selectedIndices.insert(start)
            selectedIndices.insert(end - 1)
            selectedIndices.insert(indices.min { series[$0].invested.chartValue < series[$1].invested.chartValue } ?? start)
            selectedIndices.insert(indices.max { series[$0].invested.chartValue < series[$1].invested.chartValue } ?? start)
            selectedIndices.insert(indices.min { series[$0].market.chartValue < series[$1].market.chartValue } ?? start)
            selectedIndices.insert(indices.max { series[$0].market.chartValue < series[$1].market.chartValue } ?? start)
        }

        return selectedIndices.sorted().map { series[$0] }
    }
}

private extension StatsChart {
    static func xDomain(for dates: [Date]) -> ClosedRange<Date> {
        guard let first = dates.first, let last = dates.last else {
            let now = Date()
            return now...now
        }
        guard first == last else { return first...last }

        let calendar = Calendar.current
        let start = calendar.date(byAdding: .day, value: -3, to: first) ?? first
        let end = calendar.date(byAdding: .day, value: 3, to: first) ?? first
        return start...end
    }

    /// Hasta cuatro días distintos repartidos por el eje, para no repetir etiquetas.
    static func spacedDays(in domain: ClosedRange<Date>) -> [Date] {
        let span = domain.upperBound.timeIntervalSince(domain.lowerBound)
        let days = (0..<4).map { index in
            Calendar.current.startOfDay(for: domain.lowerBound.addingTimeInterval(span * Double(index) / 4))
        }
        return Set(days).sorted()
    }

    static func nearestDate(to date: Date, in dates: [Date]) -> Date? {
        guard !dates.isEmpty else { return nil }

        var low = 0
        var high = dates.count
        while low < high {
            let middle = (low + high) / 2
            if dates[middle] < date {
                low = middle + 1
            } else {
                high = middle
            }
        }

        if low == 0 { return dates[0] }
        if low == dates.count { return dates[dates.count - 1] }

        let previous = dates[low - 1]
        let next = dates[low]
        return date.timeIntervalSince(previous) <= next.timeIntervalSince(date) ? previous : next
    }
}

private extension View {
    func statsAmountAxis(currencyCode: String) -> some View {
        chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                AxisGridLine()
                AxisValueLabel {
                    if let amount = value.as(Double.self) {
                        Text(StatsChart.axisAmount(amount, currencyCode: currencyCode))
                    }
                }
            }
        }
    }

    /// Arrastrar el dedo por el gráfico selecciona la fecha más cercana.
    func statsScrubbing(dates: [Date], selection: Binding<Date?>) -> some View {
        chartOverlay { proxy in
            GeometryReader { geometry in
                Rectangle()
                    .fill(.clear)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                let date = scrubbedDate(at: value.location, dates: dates, proxy: proxy, geometry: geometry)
                                if selection.wrappedValue != date { selection.wrappedValue = date }
                            }
                            .onEnded { _ in selection.wrappedValue = nil }
                    )
            }
        }
    }

    private func scrubbedDate(at location: CGPoint, dates: [Date], proxy: ChartProxy, geometry: GeometryProxy) -> Date? {
        guard let plotFrameAnchor = proxy.plotFrame else { return nil }
        let plotFrame = geometry[plotFrameAnchor]
        let relativeX = location.x - plotFrame.origin.x
        guard relativeX >= 0, relativeX <= plotFrame.size.width,
              let date: Date = proxy.value(atX: relativeX) else { return nil }
        return StatsChart.nearestDate(to: date, in: dates)
    }
}

private struct PeriodPickerSheet: View {
    @Environment(\.dismiss) private var dismiss

    @Binding var filter: MovementDateFilter
    @Binding var month: Int
    @Binding var year: Int
    let monthOptions: [(Int, String)]
    let availableYears: [Int]

    private let quickFilters: [MovementDateFilter] = [
        .currentMonth, .previousMonth, .last3Months, .currentYear, .previousYear, .all
    ]

    private var customValue: String? {
        switch filter {
        case .specificMonth:
            let name = monthOptions.first { $0.0 == month }?.1 ?? "Mes"
            return "\(name) de \(year)"
        case .specificYear:
            return String(year)
        default:
            return nil
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(quickFilters) { option in
                        Button {
                            filter = option
                            dismiss()
                        } label: {
                            HStack {
                                Text(option.displayName)
                                    .foregroundStyle(.primary)
                                Spacer(minLength: 8)
                                if filter == option {
                                    Image(systemName: "checkmark")
                                        .fontWeight(.semibold)
                                        .foregroundStyle(Color.financeAccent)
                                        .accessibilityHidden(true)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(filter == option ? .isSelected : [])
                    }
                }
                .financeGlassFormSection()

                Section {
                    NavigationLink {
                        CustomPeriodForm(
                            isYear: filter == .specificYear,
                            month: month,
                            year: year,
                            monthOptions: monthOptions,
                            availableYears: availableYears
                        ) { isYear, newMonth, newYear in
                            month = newMonth
                            year = newYear
                            filter = isYear ? .specificYear : .specificMonth
                            dismiss()
                        }
                    } label: {
                        LabeledContent("Otro mes o año", value: customValue ?? "")
                    }
                }
                .financeGlassFormSection()
            }
            .financeFormContainer()
            .navigationTitle("Periodo")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    FinanceCancelButton { dismiss() }
                }
            }
        }
    }
}

private struct CustomPeriodForm: View {
    @State var isYear: Bool
    @State var month: Int
    @State var year: Int
    let monthOptions: [(Int, String)]
    let availableYears: [Int]
    let onApply: (_ isYear: Bool, _ month: Int, _ year: Int) -> Void

    var body: some View {
        Form {
            Section {
                Picker("Tipo", selection: $isYear) {
                    Text("Mes").tag(false)
                    Text("Año completo").tag(true)
                }
                .pickerStyle(.segmented)

                if !isYear {
                    Picker("Mes", selection: $month) {
                        ForEach(monthOptions, id: \.0) { month, name in
                            Text(name).tag(month)
                        }
                    }
                    .pickerStyle(.navigationLink)
                }

                Picker("Año", selection: $year) {
                    ForEach(availableYears, id: \.self) { year in
                        Text(verbatim: String(year)).tag(year)
                    }
                }
                .pickerStyle(.navigationLink)
            }
            .financeGlassFormSection()
        }
        .financeFormContainer()
        .navigationTitle("Otro mes o año")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                FinanceConfirmButton("Aplicar periodo") {
                    onApply(isYear, month, year)
                }
            }
        }
    }
}
