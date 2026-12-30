//
//  MonthlyWrappedHistoryView.swift
//  Finance
//
//  Created by OpenCode on 03/03/2026.
//

import SwiftUI
import SwiftData
import Combine

private struct WrappedMovementSnapshotKey: Equatable {
    private let movements: [WrappedMovementValue]

    init(values: [WrappedMovementValue]) {
        self.movements = values
    }
}

private struct WrappedHistoryCache {
    let movementKey: WrappedMovementSnapshotKey
    let currentMonth: WrappedMonth
    let months: [WrappedMonth]
    let summaries: [WrappedMonth: WrappedSummary]
}

private struct WrappedHistoryTaskKey: Equatable {
    let movementKey: WrappedMovementSnapshotKey
    let currentMonth: WrappedMonth
}

struct MonthlyWrappedHistoryView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage(AppCurrency.storageKey) private var appCurrencyCode = AppCurrency.fallbackCode
    @Query(sort: \Movement.occurredAt, order: .reverse) private var movements: [Movement]

    let initialMonth: WrappedMonth?

    @State private var selectedMonthForStories: WrappedMonth?
    @State private var historyCache: WrappedHistoryCache?
    @State private var wrappedNow = Date()
    @State private var activeTaskKey: WrappedHistoryTaskKey?

    var body: some View {
        let movementsSnapshot = movements
        let movementValues = MonthlyWrappedService.movementValues(from: movementsSnapshot)
        let snapshotKey = WrappedMovementSnapshotKey(values: movementValues)
        let currentMonth = WrappedMonth(
            year: Calendar.current.component(.year, from: wrappedNow),
            month: Calendar.current.component(.month, from: wrappedNow)
        )
        let taskKey = WrappedHistoryTaskKey(movementKey: snapshotKey, currentMonth: currentMonth)
        let cachedHistory = historyCache
        let cacheIsCurrent = cachedHistory?.movementKey == snapshotKey && cachedHistory?.currentMonth == currentMonth
        let availableMonths: [WrappedMonth] = cacheIsCurrent ? cachedHistory?.months ?? [] : []
        let summariesByMonth: [WrappedMonth: WrappedSummary] = cacheIsCurrent ? cachedHistory?.summaries ?? [:] : [:]

        NavigationStack {
            List {
                if !cacheIsCurrent {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 32)
                        .financeGlassClearListRow()
                } else if availableMonths.isEmpty {
                    FinanceEmptyStateContent(
                        "Sin resúmenes todavía",
                        systemImage: "calendar",
                        description: Text("El primero aparecerá cuando termine un mes con movimientos.")
                    )
                    .financeGlassCenteredEmptyListRow()
                } else {
                    Section {
                        ForEach(availableMonths) { month in
                            if let summary = summariesByMonth[month] {
                                Button {
                                    selectedMonthForStories = month
                                } label: {
                                    WrappedHistoryRow(
                                        summary: summary,
                                        currencyCode: appCurrencyCode,
                                        isNew: isMonthPending(month, latestMonth: availableMonths.first)
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    } header: {
                        FinanceGlassSectionHeader(title: "Balance de cada mes")
                    }
                    .financeGlassFormSection()
                }
            }
            .financeFormContainer()
            .navigationTitle("Resumen mensual")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    FinanceCloseButton { dismiss() }
                }
            }
        }
        .sheet(item: $selectedMonthForStories) { month in
            MonthlyWrappedStoriesView(month: month, movements: movements)
        }
        .onChange(of: taskKey, initial: true) { _, newValue in
            activeTaskKey = newValue
        }
        .task(id: taskKey) {
            guard let historyValues = await MonthlyWrappedService.cancellableHistoryValues(
                for: currentMonth,
                movements: movementValues
            ) else { return }

            guard !Task.isCancelled else { return }
            let summaries = MonthlyWrappedService.materializeSummaries(historyValues.summaries)
            let liveDate = Date()
            let liveCalendar = Calendar.current
            let liveMonth = WrappedMonth(
                year: liveCalendar.component(.year, from: liveDate),
                month: liveCalendar.component(.month, from: liveDate)
            )
            guard liveMonth == currentMonth, activeTaskKey == taskKey else { return }
            historyCache = WrappedHistoryCache(
                movementKey: snapshotKey,
                currentMonth: currentMonth,
                months: historyValues.months,
                summaries: summaries
            )
        }
        .task(id: currentMonth) {
            wrappedNow = Date()

            while !Task.isCancelled {
                let calendar = Calendar.current
                let now = Date()
                let monthStart = calendar.date(
                    from: calendar.dateComponents([.year, .month], from: now)
                ) ?? now
                guard let nextMonthStart = calendar.date(byAdding: .month, value: 1, to: monthStart) else { return }
                let waitInterval = max(nextMonthStart.timeIntervalSinceNow, 1)
                let nanoseconds = UInt64(waitInterval * 1_000_000_000)

                do {
                    try await Task.sleep(nanoseconds: nanoseconds)
                } catch {
                    return
                }

                guard !Task.isCancelled else { return }
                wrappedNow = Date()
            }
        }
    }

    private func isMonthPending(_ month: WrappedMonth, latestMonth: WrappedMonth?) -> Bool {
        guard let latestMonth else { return false }
        guard month == latestMonth else { return false }
        return !MonthlyWrappedService.hasSeen(month: month)
    }
}

private struct WrappedHistoryRow: View {
    let summary: WrappedSummary
    let currencyCode: String
    let isNew: Bool

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(summary.month.longLabel.sentenceCased)
                        .fontWeight(.medium)
                        .lineLimit(1)

                    if isNew {
                        Circle()
                            .fill(Color.financeAccent)
                            .frame(width: 8, height: 8)
                            .accessibilityLabel("Nuevo")
                    }

                    Spacer(minLength: 8)

                    Text(summary.netBalance.asCurrency(code: currencyCode))
                        .fontWeight(.semibold)
                        .monospacedDigit()
                        .foregroundStyle(summary.netBalance.isNegative ? Color.red : Color.primary)
                        .lineLimit(1)
                        .accessibilityLabel("Balance \(summary.netBalance.asCurrency(code: currencyCode))")
                }
                .minimumScaleFactor(0.7)

                Text("Ingresos \(summary.incomeTotal.asCurrency(code: currencyCode)) · Gastos \(summary.expenseTotal.asCurrency(code: currencyCode))")
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }

            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

private enum WrappedStoryPage: Int, CaseIterable {
    case overview
    case categories
    case highlights
    case savingsStreak
    case activeDay
    case savingsCategory
    case dailyAverageExpense
    case bestWeek
    case comparison
    case sharedExpenses
    case slowestReimbursement
    case closing
}

struct MonthlyWrappedStoriesView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage(AppCurrency.storageKey) private var appCurrencyCode = AppCurrency.fallbackCode

    let month: WrappedMonth
    private let summary: WrappedSummary

    private let storyDuration: Double = 5
    private let storyTick: Double = 0.05
    private let tapAsHoldThreshold: TimeInterval = 0.22
    private let holdActivationDelay: TimeInterval = 0.14
    private let dismissSwipeThreshold: CGFloat = 110

    @State private var currentStoryIndex = 0
    @State private var storyProgressResetToken = 0
    @State private var isHoldingTouch = false
    @State private var touchStartedAt: Date?
    @State private var holdActivationTask: DispatchWorkItem?
    @State private var didActivateHoldDuringTouch = false
    @State private var revealStep = 0
    @State private var revealSequenceID = UUID()

    init(month: WrappedMonth, movements: [Movement]) {
        self.month = month
        self.summary = MonthlyWrappedService.summary(for: month, movements: movements)
    }

    private var availableStories: [WrappedStoryPage] {
        var stories: [WrappedStoryPage] = [.overview]

        if !summary.topExpenseCategories.isEmpty {
            stories.append(.categories)
        }

        if summary.highestExpenseDay != nil || summary.mostExpensiveMovement != nil {
            stories.append(.highlights)
        }

        if summary.savingsStreakMonths > 0 {
            stories.append(.savingsStreak)
        }

        if summary.mostActiveWeekday != nil {
            stories.append(.activeDay)
        }

        if summary.bestSavingsCategory != nil {
            stories.append(.savingsCategory)
        }

        if summary.expenseTotal > 0 {
            stories.append(.dailyAverageExpense)
        }

        if summary.bestWeek != nil {
            stories.append(.bestWeek)
        }

        if summary.comparison != nil {
            stories.append(.comparison)
        }

        if summary.sharedExpenseSummary != nil {
            stories.append(.sharedExpenses)
            stories.append(.slowestReimbursement)
        }

        stories.append(.closing)

        return stories
    }

    private var storyCount: Int {
        availableStories.count
    }

    private var currentStory: WrappedStoryPage {
        guard availableStories.indices.contains(currentStoryIndex) else {
            return availableStories.first ?? .overview
        }
        return availableStories[currentStoryIndex]
    }

    private var storyBackground: LinearGradient {
        switch currentStory {
        case .overview:
            return LinearGradient(
                colors: [Color(red: 0.07, green: 0.10, blue: 0.20), Color(red: 0.12, green: 0.15, blue: 0.30), Color(red: 0.18, green: 0.18, blue: 0.38)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        case .categories:
            return LinearGradient(
                colors: [Color(red: 0.06, green: 0.11, blue: 0.16), Color(red: 0.10, green: 0.16, blue: 0.22), Color(red: 0.15, green: 0.20, blue: 0.28)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        case .highlights:
            return LinearGradient(
                colors: [Color(red: 0.14, green: 0.09, blue: 0.17), Color(red: 0.21, green: 0.12, blue: 0.25), Color(red: 0.30, green: 0.17, blue: 0.31)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        case .savingsStreak:
            return LinearGradient(
                colors: [Color(red: 0.05, green: 0.16, blue: 0.14), Color(red: 0.08, green: 0.24, blue: 0.21), Color(red: 0.13, green: 0.32, blue: 0.28)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        case .activeDay:
            return LinearGradient(
                colors: [Color(red: 0.08, green: 0.12, blue: 0.22), Color(red: 0.12, green: 0.18, blue: 0.33), Color(red: 0.16, green: 0.24, blue: 0.40)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        case .savingsCategory:
            return LinearGradient(
                colors: [Color(red: 0.15, green: 0.10, blue: 0.08), Color(red: 0.22, green: 0.14, blue: 0.12), Color(red: 0.30, green: 0.19, blue: 0.16)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        case .dailyAverageExpense:
            return LinearGradient(
                colors: [Color(red: 0.08, green: 0.10, blue: 0.16), Color(red: 0.11, green: 0.14, blue: 0.23), Color(red: 0.17, green: 0.19, blue: 0.30)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        case .bestWeek:
            return LinearGradient(
                colors: [Color(red: 0.08, green: 0.14, blue: 0.18), Color(red: 0.12, green: 0.20, blue: 0.25), Color(red: 0.17, green: 0.28, blue: 0.32)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        case .comparison:
            return LinearGradient(
                colors: [Color(red: 0.07, green: 0.08, blue: 0.18), Color(red: 0.11, green: 0.12, blue: 0.25), Color(red: 0.16, green: 0.16, blue: 0.32)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        case .sharedExpenses:
            return LinearGradient(
                colors: [Color(red: 0.05, green: 0.14, blue: 0.18), Color(red: 0.08, green: 0.21, blue: 0.28), Color(red: 0.11, green: 0.28, blue: 0.34)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        case .slowestReimbursement:
            return LinearGradient(
                colors: [Color(red: 0.12, green: 0.09, blue: 0.18), Color(red: 0.18, green: 0.13, blue: 0.26), Color(red: 0.26, green: 0.18, blue: 0.32)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        case .closing:
            return LinearGradient(
                colors: [Color(red: 0.08, green: 0.12, blue: 0.18), Color(red: 0.11, green: 0.19, blue: 0.28), Color(red: 0.16, green: 0.27, blue: 0.34)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
    }

    var body: some View {
        GeometryReader { geometry in
            let compactStoryLayout = geometry.size.height < 760

            ZStack {
                storyBackground
                    .ignoresSafeArea()

                currentStoryView(compactLayout: compactStoryLayout)
                    .frame(maxHeight: .infinity)
                    .padding(.top, geometry.safeAreaInsets.top + (compactStoryLayout ? 66 : 76))
                    .padding(.horizontal, 20)
                    .padding(.bottom, compactStoryLayout ? 14 : 24)
            }
            .overlay(alignment: .top) {
                topOverlay(safeTop: geometry.safeAreaInsets.top)
            }
            .overlay {
                tapZonesOverlay(safeTop: geometry.safeAreaInsets.top)
            }
            .simultaneousGesture(dismissGesture)
            .onAppear {
                MonthlyWrappedService.markSeen(month: month)
                restartStories()
                startRevealSequence()
            }
            .onChange(of: currentStoryIndex) { _, _ in
                startRevealSequence()
            }
        }
        .statusBar(hidden: true)
    }

    private func topOverlay(safeTop: CGFloat) -> some View {
        VStack(spacing: 10) {
            WrappedStoryProgressView(
                storyCount: storyCount,
                currentStoryIndex: currentStoryIndex,
                progressResetToken: storyProgressResetToken,
                isHoldingTouch: isHoldingTouch,
                storyDuration: storyDuration,
                storyTick: storyTick,
                onStoryCompleted: goToNextStory
            )

            HStack {
                Text(month.longLabel.sentenceCased)
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .foregroundStyle(.white.opacity(0.95))

                if isHoldingTouch {
                    Image(systemName: "pause.fill")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.96))
                        .accessibilityLabel("En pausa")
                        .transition(.opacity)
                }

                Spacer()

                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(Color.white.opacity(0.20), in: Circle())
                }
                .accessibilityLabel("Cerrar")
            }
        }
        .padding(.top, safeTop + 8)
        .padding(.horizontal, 16)
    }

    private func tapZonesOverlay(safeTop: CGFloat) -> some View {
        HStack(spacing: 0) {
            Color.clear
                .contentShape(Rectangle())
                .gesture(touchGesture(for: .previous))

            Color.clear
                .contentShape(Rectangle())
                .gesture(touchGesture(for: .next))
        }
        .padding(.top, safeTop + 68)
    }

    private func currentStoryView(compactLayout: Bool) -> some View {
        Group {
            switch currentStory {
            case .overview: overviewStory
            case .categories: categoriesStory(compactLayout: compactLayout)
            case .highlights: highlightsStory
            case .savingsStreak: savingsStreakStory
            case .activeDay: activeDayStory
            case .savingsCategory: savingsCategoryStory
            case .dailyAverageExpense: dailyAverageExpenseStory
            case .bestWeek: bestWeekStory
            case .comparison: comparisonStory
            case .sharedExpenses: sharedExpensesStory
            case .slowestReimbursement: slowestReimbursementStory
            case .closing: closingStory
            }
        }
        .transition(.opacity.combined(with: .scale(scale: 0.98)))
    }

    // MARK: - Historias

    private var overviewStory: some View {
        storyPage(
            "Balance del mes",
            headline: amount(summary.netBalance),
            headlineColor: balanceColor(summary.netBalance),
            text: balanceNarrative
        ) {
            storyRow("Ingresos", value: amount(summary.incomeTotal), color: .green)
            storyRow("Gastos", value: amount(summary.expenseTotal))
            if summary.netBalance <= 0, let savingsRate = summary.savingsRate {
                storyRow("Tasa de ahorro", value: FinancePercent.text(savingsRate))
            }
            storyRow("Movimientos", value: "\(summary.movementCount)")
        }
    }

    private var balanceNarrative: String {
        if summary.netBalance > 0 {
            guard let savingsRate = summary.savingsRate else { return "Ingresaste más de lo que gastaste." }
            return "Guardaste el \(FinancePercent.text(savingsRate)) de lo que ingresaste."
        }
        return summary.netBalance < 0
            ? "Gastaste más de lo que ingresaste."
            : "Gastaste lo mismo que ingresaste."
    }

    private func categoriesStory(compactLayout: Bool) -> some View {
        storyPage(
            "En qué gastaste más",
            headline: summary.topExpenseCategories.first?.name,
            text: topCategoryNarrative
        ) {
            ForEach(summary.topExpenseCategories) { category in
                categoryRow(category, compactLayout: compactLayout)
            }
        }
    }

    private var topCategoryNarrative: String? {
        guard let top = summary.topExpenseCategories.first, summary.expenseTotal > 0 else { return nil }
        let fraction = decimalAsDouble(top.amount / summary.expenseTotal)
        return "Se llevó el \(FinancePercent.whole(fraction: fraction)) de tus gastos."
    }

    private var highlightsStory: some View {
        storyPage("Los gastos más altos") {
            if let day = summary.highestExpenseDay {
                highlight(
                    "En un día",
                    value: amount(day.totalExpense),
                    detail: "El \(day.date.asSpanishShortDate()), en \(movementCountText(day.movementCount))"
                )
            }

            if summary.highestExpenseDay != nil, summary.mostExpensiveMovement != nil {
                storyDivider
            }

            if let movement = summary.mostExpensiveMovement {
                highlight(
                    "En un solo movimiento",
                    value: amount(movement.amount),
                    detail: "\(movement.concept), el \(movement.date.asSpanishShortDate())"
                )
            }
        }
    }

    private var savingsStreakStory: some View {
        storyPage(
            "Racha de ahorro",
            headline: summary.savingsStreakMonths == 1 ? "1 mes" : "\(summary.savingsStreakMonths) meses seguidos",
            text: summary.savingsStreakMonths == 1
                ? "Este mes ingresaste más de lo que gastaste."
                : "Contando este, en todos ingresaste más de lo que gastaste."
        )
    }

    @ViewBuilder
    private var activeDayStory: some View {
        if let weekday = summary.mostActiveWeekday {
            storyPage(
                "El día con más movimientos",
                headline: weekday.weekdayName.sentenceCased,
                text: "\(weekday.movementCount) de los \(summary.movementCount) del mes, el \(FinancePercent.text(activitySharePercent(for: weekday)))."
            )
        }
    }

    @ViewBuilder
    private var savingsCategoryStory: some View {
        if let category = summary.bestSavingsCategory {
            let difference = amount(abs(category.savingsDelta))
            let average = "tu media de \(category.comparedMonths == 1 ? "1 mes" : "\(category.comparedMonths) meses")"

            storyPage(
                category.savingsDelta < 0 ? "Categoría más contenida" : "Categoría con más ahorro",
                headline: category.name,
                text: category.savingsDelta == 0
                    ? "Gastaste lo mismo que \(average)."
                    : "Gastaste \(difference) \(category.savingsDelta > 0 ? "menos" : "más") que \(average)."
            ) {
                storyRow("Este mes", value: amount(category.currentExpense))
                storyRow("Tu media", value: amount(category.historicalAverageExpense))
            }
        }
    }

    private var dailyAverageExpenseStory: some View {
        storyPage(
            "Gasto medio al día",
            headline: amount(summary.averageDailyExpense.averageExpense),
            text: "Repartiendo \(amount(summary.expenseTotal)) entre los \(summary.averageDailyExpense.dayCount) días del mes."
        )
    }

    @ViewBuilder
    private var bestWeekStory: some View {
        if let week = summary.bestWeek {
            storyPage(
                "La semana que menos gastaste",
                headline: amount(week.expenseTotal),
                text: "Semana \(week.weekOfMonth), \(weekRangeLabel(for: week))."
            ) {
                storyRow("Ingresos", value: amount(week.incomeTotal), color: .green)
                storyRow("Balance", value: amount(week.netBalance), color: balanceColor(week.netBalance))
                storyRow("Movimientos", value: "\(week.movementCount)")
            }
        }
    }

    @ViewBuilder
    private var comparisonStory: some View {
        if let comparison = summary.comparison {
            storyPage(
                "Comparado con \(comparison.previousMonth.longLabel)",
                headline: signedAmount(comparison.netDelta),
                headlineColor: comparison.netDelta > 0 ? .green : .white,
                text: "Tu balance pasó de \(amount(comparison.previousNetBalance)) a \(amount(summary.netBalance))."
            ) {
                storyRow(
                    "Ingresos",
                    value: signedAmount(comparison.incomeDelta),
                    detail: "\(amount(comparison.previousIncomeTotal)) → \(amount(summary.incomeTotal))",
                    color: comparison.incomeDelta > 0 ? .green : .white
                )
                storyRow(
                    "Gastos",
                    value: signedAmount(comparison.expenseDelta),
                    detail: "\(amount(comparison.previousExpenseTotal)) → \(amount(summary.expenseTotal))"
                )
                if let savingsRateDelta = comparison.savingsRateDelta {
                    storyRow(
                        "Tasa de ahorro",
                        value: FinancePercent.points(savingsRateDelta),
                        detail: savingsRateChange(comparison),
                        color: savingsRateDelta > 0 ? .green : .white
                    )
                }
            }
        }
    }

    private func savingsRateChange(_ comparison: WrappedComparison) -> String? {
        guard let previous = comparison.previousSavingsRate, let current = summary.savingsRate else { return nil }
        return "\(FinancePercent.text(previous)) → \(FinancePercent.text(current))"
    }

    @ViewBuilder
    private var sharedExpensesStory: some View {
        if let shared = summary.sharedExpenseSummary {
            storyPage(
                "Te tenían que devolver",
                headline: amount(shared.totalExpected),
                text: sharedExpensesNarrative(shared)
            ) {
                storyRow("Devuelto", value: amount(shared.totalRecovered), color: .green)
                storyRow("Pendiente", value: amount(shared.totalPending), color: shared.totalPending > 0 ? .orange : .white)
                storyRow(
                    "El más alto",
                    value: amount(shared.topSharedExpense.expectedReimbursement),
                    detail: shared.topSharedExpense.concept
                )
            }
        }
    }

    private func sharedExpensesNarrative(_ shared: WrappedSharedExpenseSummary) -> String {
        let count = shared.movementCount == 1 ? "Por 1 gasto compartido." : "Por \(shared.movementCount) gastos compartidos."
        guard let rate = shared.recoveryRate else { return count }
        return "\(count) Al cierre del mes habías recuperado el \(FinancePercent.text(rate))."
    }

    @ViewBuilder
    private var slowestReimbursementStory: some View {
        if let slowest = summary.slowestReimbursementCompletion {
            storyPage(
                "El reembolso que más tardó",
                headline: slowest.daysToComplete == 1 ? "1 día" : "\(slowest.daysToComplete) días",
                text: slowest.concept
            ) {
                storyRow("Importe", value: amount(slowest.expectedReimbursement))
                storyRow("Lo pagaste", value: slowest.expenseDate.asSpanishShortDate())
                storyRow("Te lo devolvieron", value: slowest.completionDate.asSpanishShortDate())
            }
        } else {
            storyPage(
                "Reembolsos completados",
                headline: "Ninguno",
                text: "Este mes no terminaron de devolverte ningún gasto."
            )
        }
    }

    private var closingStory: some View {
        VStack(alignment: .leading, spacing: 24) {
            storyPage(
                "Fin del resumen",
                headline: movementCountText(summary.movementCount),
                text: "Para volver a verlo, abre el resumen mensual desde Inicio."
            )

            Button {
                dismiss()
            } label: {
                Text("Cerrar")
                    .font(.headline)
                    .foregroundStyle(Color(red: 0.08, green: 0.16, blue: 0.24))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            }
            .buttonStyle(.plain)
            .wrappedReveal(step: 4, current: revealStep)
        }
    }

    // MARK: - Piezas

    private func storyPage(
        _ title: String,
        headline: String? = nil,
        headlineColor: Color = .white,
        text: String? = nil
    ) -> some View {
        storyPage(title, headline: headline, headlineColor: headlineColor, text: text) { EmptyView() }
    }

    private func storyPage<Rows: View>(
        _ title: String,
        headline: String? = nil,
        headlineColor: Color = .white,
        text: String? = nil,
        @ViewBuilder rows: () -> Rows
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.title3.weight(.semibold))
                .foregroundStyle(.white.opacity(0.85))
                .accessibilityAddTraits(.isHeader)
                .wrappedReveal(step: 1, current: revealStep)

            if let headline {
                Text(headline)
                    .font(.system(size: 52, weight: .black, design: .rounded))
                    .foregroundStyle(headlineColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .wrappedReveal(step: 2, current: revealStep)
            }

            if let text {
                Text(text)
                    .font(.title3)
                    .foregroundStyle(.white.opacity(0.9))
                    .wrappedReveal(step: 3, current: revealStep)
            }

            if Rows.self != EmptyView.self {
                VStack(alignment: .leading, spacing: 14) {
                    rows()
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .padding(.top, 12)
                .wrappedReveal(step: 4, current: revealStep)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func storyRow(
        _ title: String,
        value: String,
        detail: String? = nil,
        color: Color = .white
    ) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(title)
                    .foregroundStyle(.white.opacity(0.8))
                Spacer(minLength: 8)
                Text(value)
                    .fontWeight(.semibold)
                    .monospacedDigit()
                    .foregroundStyle(color)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }

            if let detail {
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.75))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func highlight(_ title: String, value: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white.opacity(0.8))
            Text(value)
                .font(.system(size: 38, weight: .black, design: .rounded))
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(detail)
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.85))
                .lineLimit(2)
        }
        .accessibilityElement(children: .combine)
    }

    private var storyDivider: some View {
        Rectangle()
            .fill(.white.opacity(0.18))
            .frame(height: 1)
    }

    private func categoryRow(_ category: WrappedCategoryStat, compactLayout: Bool) -> some View {
        let color = category.color.categoryForegroundColor(in: .dark)

        return VStack(alignment: .leading, spacing: compactLayout ? 4 : 6) {
            HStack(spacing: 10) {
                Group {
                    if let emoji = CategoryIcon.emoji(from: category.iconName) {
                        Text(emoji)
                    } else {
                        Image(systemName: category.iconName)
                            .foregroundStyle(color)
                    }
                }
                .frame(width: 24)
                .accessibilityHidden(true)

                Text(category.name)
                    .lineLimit(1)

                Spacer(minLength: 8)

                Text(amount(category.amount))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .layoutPriority(1)
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.white)

            GeometryReader { geometry in
                Capsule()
                    .fill(color.opacity(0.26))
                    .overlay(alignment: .leading) {
                        Capsule()
                            .fill(color)
                            .frame(width: max(8, geometry.size.width * categoryRatio(for: category)))
                    }
            }
            .frame(height: 6)
            .accessibilityHidden(true)

            Text(movementCountText(category.movementCount))
                .font(.caption)
                .foregroundStyle(.white.opacity(0.75))
        }
        .accessibilityElement(children: .combine)
    }

    private func movementCountText(_ count: Int) -> String {
        count == 1 ? "1 movimiento" : "\(count) movimientos"
    }

    private func amount(_ value: Decimal) -> String {
        value.asCurrency(code: appCurrencyCode)
    }

    private func signedAmount(_ value: Decimal) -> String {
        value > 0 ? "+\(amount(value))" : amount(value)
    }

    private func balanceColor(_ value: Decimal) -> Color {
        if value == 0 { return .white }
        return value > 0 ? .green : Color(red: 1, green: 0.5, blue: 0.47)
    }

    private func categoryRatio(for category: WrappedCategoryStat) -> CGFloat {
        let maxValue = summary.topExpenseCategories.map(\.amount).max() ?? 0
        guard maxValue > 0 else { return 0 }

        let ratio = decimalAsDouble(category.amount / maxValue)
        return CGFloat(max(0, min(ratio, 1)))
    }

    private func decimalAsDouble(_ value: Decimal) -> Double {
        (value as NSDecimalNumber).doubleValue
    }

    private func activitySharePercent(for weekday: WrappedWeekdayStat) -> Decimal {
        guard summary.movementCount > 0 else { return 0 }
        return (Decimal(weekday.movementCount) / Decimal(summary.movementCount)) * 100
    }

    private func weekRangeLabel(for week: WrappedWeekBalanceStat) -> String {
        let calendar = Calendar.current
        let endDate = calendar.date(byAdding: .day, value: -1, to: week.endDate) ?? week.endDate
        return "del \(week.startDate.asSpanishShortDate()) al \(endDate.asSpanishShortDate())"
    }

    private func goToNextStory() {
        if currentStoryIndex < storyCount - 1 {
            withAnimation(.easeInOut(duration: 0.24)) {
                currentStoryIndex += 1
            }
        } else {
            dismiss()
        }
    }

    private func goToPreviousStory() {
        guard currentStoryIndex > 0 else {
            storyProgressResetToken += 1
            return
        }

        withAnimation(.easeInOut(duration: 0.24)) {
            currentStoryIndex -= 1
        }
    }

    private func restartStories() {
        currentStoryIndex = 0
    }

    private func startRevealSequence() {
        let sequenceID = UUID()
        revealSequenceID = sequenceID
        revealStep = 0

        queueRevealStep(1, after: 0.02, sequenceID: sequenceID)
        queueRevealStep(2, after: 0.14, sequenceID: sequenceID)
        queueRevealStep(3, after: 0.28, sequenceID: sequenceID)
        queueRevealStep(4, after: 0.42, sequenceID: sequenceID)
    }

    private func queueRevealStep(_ step: Int, after delay: Double, sequenceID: UUID) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            guard revealSequenceID == sequenceID else { return }
            withAnimation(.spring(response: 0.45, dampingFraction: 0.86)) {
                revealStep = step
            }
        }
    }

    private enum TouchAction {
        case previous
        case next
    }

    private func touchGesture(for action: TouchAction) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { _ in
                if touchStartedAt == nil {
                    touchStartedAt = Date()
                    scheduleHoldActivation()
                }
            }
            .onEnded { _ in
                let duration = Date().timeIntervalSince(touchStartedAt ?? Date())
                let didHold = didActivateHoldDuringTouch

                cancelHoldActivation()
                isHoldingTouch = false
                touchStartedAt = nil
                didActivateHoldDuringTouch = false

                guard !didHold, duration <= tapAsHoldThreshold else { return }

                switch action {
                case .previous:
                    goToPreviousStory()
                case .next:
                    goToNextStory()
                }
            }
    }

    private var dismissGesture: some Gesture {
        DragGesture(minimumDistance: 18)
            .onEnded { value in
                guard value.translation.height > dismissSwipeThreshold else { return }
                guard abs(value.translation.width) < value.translation.height else { return }

                cancelHoldActivation()
                isHoldingTouch = false
                touchStartedAt = nil
                didActivateHoldDuringTouch = false
                dismiss()
            }
    }

    private func scheduleHoldActivation() {
        cancelHoldActivation()

        let task = DispatchWorkItem {
            guard touchStartedAt != nil else { return }
            isHoldingTouch = true
            didActivateHoldDuringTouch = true
        }

        holdActivationTask = task
        DispatchQueue.main.asyncAfter(deadline: .now() + holdActivationDelay, execute: task)
    }

    private func cancelHoldActivation() {
        holdActivationTask?.cancel()
        holdActivationTask = nil
    }
}

private struct WrappedStoryProgressView: View {
    let storyCount: Int
    let currentStoryIndex: Int
    let progressResetToken: Int
    let isHoldingTouch: Bool
    let storyDuration: Double
    let storyTick: Double
    let onStoryCompleted: () -> Void

    private let storyTimer = Timer.publish(every: 0.05, on: .main, in: .common).autoconnect()

    @State private var currentStoryProgress: Double = 0
    @State private var didCompleteCurrentStory = false

    var body: some View {
        HStack(spacing: 8) {
            ForEach(0..<storyCount, id: \.self) { index in
                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.white.opacity(0.22))

                        Capsule()
                            .fill(
                                LinearGradient(
                                    colors: [Color.white.opacity(0.98), Color.white.opacity(0.88)],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                            .frame(width: geometry.size.width * progressValue(for: index))
                    }
                }
                .frame(height: 3.5)
            }
        }
        .padding(.horizontal, 12)
        .onReceive(storyTimer) { _ in
            handleStoryTick()
        }
        .onAppear {
            currentStoryProgress = 0
            didCompleteCurrentStory = false
        }
        .onChange(of: currentStoryIndex) { _, _ in
            currentStoryProgress = 0
            didCompleteCurrentStory = false
        }
        .onChange(of: progressResetToken) { _, _ in
            currentStoryProgress = 0
            didCompleteCurrentStory = false
        }
    }

    private func progressValue(for index: Int) -> CGFloat {
        if index < currentStoryIndex {
            return 1
        }
        if index == currentStoryIndex {
            return CGFloat(max(0, min(currentStoryProgress, 1)))
        }
        return 0
    }

    private func handleStoryTick() {
        guard !isHoldingTouch, !didCompleteCurrentStory else { return }

        currentStoryProgress += storyTick / storyDuration

        if currentStoryProgress >= 1 {
            didCompleteCurrentStory = true
            onStoryCompleted()
        }
    }
}

private extension View {
    func wrappedReveal(step: Int, current: Int, offset: CGFloat = 18) -> some View {
        self
            .opacity(current >= step ? 1 : 0)
            .offset(y: current >= step ? 0 : offset)
    }
}
