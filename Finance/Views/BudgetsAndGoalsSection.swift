//
//  BudgetsAndGoalsSection.swift
//  Finance
//
//  Created by OpenCode on 04/03/2026.
//

import Charts
import SwiftUI
import SwiftData

// MARK: - Inicio

/// Sección del presupuesto mensual único para la pantalla de inicio.
struct BudgetsSection: View {
    @Environment(\.modelContext) private var modelContext

    let budgets: [Budget]
    let movements: [Movement]
    let currencyCode: String
    let onSelectCategoryMovements: (UUID, Date) -> Void

    @State private var showingAddBudget = false
    @State private var detailMonths: BudgetMonths?
    @State private var deletesOnDismiss = false

    private var budget: Budget? { BudgetHistory.current(in: budgets) }

    var body: some View {
        FinanceBlock("Presupuesto") {
            if let budget {
                Button {
                    detailMonths = BudgetMonths(movements: movements, budgets: budgets)
                } label: {
                    BudgetSummary(
                        forecast: BudgetService.forecast(for: budget, movements: movements),
                        pace: BudgetService.pace(for: budget, movements: movements),
                        currencyCode: currencyCode,
                        showsChevron: true
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Abre el detalle del presupuesto")
            } else {
                FinanceNoticeRow(
                    text: "Crea tu presupuesto mensual",
                    detail: "Decide cuánto quieres gastar en cada categoría.",
                    systemImage: "plus"
                ) {
                    showingAddBudget = true
                }
            }
        }
        .sheet(isPresented: $showingAddBudget) {
            AddBudgetView()
        }
        // Se elimina al cerrar la hoja para que el detalle no lea un modelo borrado.
        .sheet(item: $detailMonths, onDismiss: deleteBudgetIfNeeded) { months in
            if let budget {
                BudgetDetailView(
                    budget: budget,
                    budgets: budgets,
                    months: months,
                    currencyCode: currencyCode,
                    onSelectCategoryMovements: { categoryID, month in
                        detailMonths = nil
                        onSelectCategoryMovements(categoryID, month)
                    },
                    onDelete: {
                        deletesOnDismiss = true
                        detailMonths = nil
                    }
                )
            }
        }
    }

    private func deleteBudgetIfNeeded() {
        guard deletesOnDismiss else { return }
        deletesOnDismiss = false
        for version in budgets {
            BudgetService.cancelAllNotifications(for: version)
            modelContext.delete(version)
        }
        // Sin guardar ya, Inicio lo seguiría mostrando hasta el guardado automático.
        do {
            try modelContext.save()
        } catch {
            modelContext.rollback()
        }
    }
}

// MARK: - Detalle

/// El presupuesto mes a mes: se abre en el actual y se desliza hacia los anteriores.
struct BudgetDetailView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage(HideBalances.storageKey) private var hideBalances = false

    /// La versión vigente, la única que se edita.
    let budget: Budget
    let budgets: [Budget]
    let months: BudgetMonths
    let currencyCode: String
    let onSelectCategoryMovements: (UUID, Date) -> Void
    let onDelete: () -> Void

    @State private var visibleMonth: Date?
    @State private var showingEditor = false
    @State private var showingDeleteConfirm = false

    init(
        budget: Budget,
        budgets: [Budget],
        months: BudgetMonths,
        currencyCode: String,
        onSelectCategoryMovements: @escaping (UUID, Date) -> Void,
        onDelete: @escaping () -> Void
    ) {
        self.budget = budget
        self.budgets = budgets
        self.months = months
        self.currencyCode = currencyCode
        self.onSelectCategoryMovements = onSelectCategoryMovements
        self.onDelete = onDelete
        _visibleMonth = State(initialValue: months.currentMonth)
    }

    private var month: Date { visibleMonth ?? months.currentMonth }
    private var showsCurrentMonth: Bool { month == months.currentMonth }

    var body: some View {
        NavigationStack {
            pages
                .financeGlassPageBackground()
                .navigationTitle("Presupuesto")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        FinanceCloseButton { dismiss() }
                    }
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        Button {
                            hideBalances.toggle()
                        } label: {
                            Image(systemName: hideBalances ? "eye.slash" : "eye")
                        }
                        .accessibilityLabel(hideBalances ? "Mostrar saldos" : "Ocultar saldos")

                        // Los meses cerrados no se editan.
                        if showsCurrentMonth {
                            Menu {
                                Button("Editar", systemImage: "pencil") {
                                    showingEditor = true
                                }
                                Button("Eliminar", systemImage: "trash", role: .destructive) {
                                    showingDeleteConfirm = true
                                }
                            } label: {
                                Image(systemName: "ellipsis")
                            }
                            .accessibilityLabel("Opciones del presupuesto")
                        }
                    }
                }
                .sheet(isPresented: $showingEditor) {
                    AddBudgetView(budgetToEdit: budget)
                }
                .alert("¿Eliminar el presupuesto?", isPresented: $showingDeleteConfirm) {
                    Button("Eliminar", role: .destructive, action: onDelete)
                    Button("Cancelar", role: .cancel) {}
                } message: {
                    Text("Se borra también el de los meses anteriores. Esta acción no se puede deshacer.")
                }
        }
    }

    private func monthHeader(_ month: Date) -> some View {
        HStack(spacing: 0) {
            Text(budgetMonthName(month, includesYear: true))
                .font(.headline)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            monthButton("Mes anterior", systemImage: "chevron.left", from: month, offset: -1)
            monthButton("Mes siguiente", systemImage: "chevron.right", from: month, offset: 1)
        }
        .financePageMargins()
    }

    private func monthButton(_ label: String, systemImage: String, from month: Date, offset: Int) -> some View {
        let index = (months.months.firstIndex(of: month) ?? 0) + offset
        let isAvailable = months.months.indices.contains(index)

        return Button {
            withAnimation { visibleMonth = months.months[index] }
        } label: {
            Image(systemName: systemImage)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(isAvailable ? Color.financeAccent : Color.secondary.opacity(0.4))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .disabled(!isAvailable)
        .accessibilityLabel(label)
    }

    private var pages: some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 0) {
                ForEach(months.months, id: \.self) { month in
                    BudgetMonthPage(
                        budget: BudgetHistory.version(for: month, in: budgets) ?? budget,
                        movements: months.movements(for: month),
                        month: month,
                        referenceDate: months.referenceDate(for: month),
                        isClosed: month < months.currentMonth,
                        currencyCode: currencyCode,
                        onSelectCategoryMovements: { onSelectCategoryMovements($0, month) }
                    )
                    .safeAreaBar(edge: .top, spacing: 0) {
                        if months.months.count > 1 {
                            monthHeader(month)
                        }
                    }
                    .scrollEdgeEffectHidden(false, for: .top)
                    .containerRelativeFrame(.horizontal)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        // Sin esto, pasar de mes deja la barra de arriba con fondo aunque no se haya bajado.
        .scrollEdgeEffectHidden(true, for: .top)
        .scrollIndicators(.hidden)
        .scrollPosition(id: $visibleMonth)
        .defaultScrollAnchor(.trailing)
    }
}

/// Resumen de un mes y desglose por categoría.
private struct BudgetMonthPage: View {
    @AppStorage(HideBalances.storageKey) private var hideBalances = false

    let budget: Budget
    let movements: [Movement]
    let month: Date
    let referenceDate: Date
    let isClosed: Bool
    let currencyCode: String
    let onSelectCategoryMovements: (UUID) -> Void

    private struct CategorySpending: Identifiable {
        let id: UUID
        let category: MovementCategory
        let spent: Decimal
        let allocated: Decimal

        var progress: Double { budgetProgress(spent: spent, total: allocated) }
    }

    /// De mayor a menor porcentaje: las superadas quedan siempre primero.
    private var categories: [CategorySpending] {
        let spending = currentCategorySpending(
            movements: movements,
            categoryIDs: Set(budget.items.compactMap { $0.category?.id }),
            asOf: referenceDate
        )
        let rows: [CategorySpending] = budget.items.compactMap { item in
            guard let category = item.category else { return nil }
            return CategorySpending(
                id: item.id,
                category: category,
                spent: spending[category.id, default: 0],
                allocated: item.allocatedAmount
            )
        }
        return rows.sorted { lhs, rhs in
            guard lhs.progress == rhs.progress else { return lhs.progress > rhs.progress }
            return lhs.category.name.localizedStandardCompare(rhs.category.name) == .orderedAscending
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                summaryCard
                categoriesBlock
            }
            .padding(.vertical, 16)
            .financePageMargins()
        }
    }

    private var summaryCard: some View {
        let forecast = BudgetService.forecast(for: budget, movements: movements, asOf: referenceDate)
        let daily = forecast.recommendedDailySpend ?? 0

        return VStack(alignment: .leading, spacing: 12) {
            BudgetSummary(
                forecast: forecast,
                pace: BudgetService.pace(for: budget, movements: movements, asOf: referenceDate),
                currencyCode: currencyCode,
                closedMonth: isClosed ? month : nil,
                chartHeight: 190,
                showsScale: true
            )

            if !BudgetHistory.isLimitKnown(budget, for: month) {
                Text("Ese mes tu presupuesto pudo ser otro: antes no se guardaban los cambios.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if !isClosed, daily > 0, forecast.daysRemaining > 0 {
                Divider()
                FinanceValueRow(
                    "Puedes gastar al día",
                    value: daily.masked(hideBalances, code: currencyCode)
                )
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .financeGlassCard()
    }

    private var categoriesBlock: some View {
        FinanceBlock("Por categoría") {
            let categories = categories
            if categories.isEmpty {
                Text("Este presupuesto no tiene categorías.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(categories) { item in
                    if item.id != categories.first?.id {
                        Divider()
                    }
                    Button {
                        onSelectCategoryMovements(item.category.id)
                    } label: {
                        categoryRow(item)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Muestra los gastos de esta categoría en ese mes")
                }
            }
        }
    }

    private func categoryRow(_ item: CategorySpending) -> some View {
        HStack(spacing: 12) {
            CategoryIconView(iconRaw: item.category.iconRaw, color: item.category.color, size: 36)

            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(item.category.name)
                        .font(.body)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    Text("\(item.spent.masked(hideBalances, code: currencyCode)) de \(item.allocated.masked(hideBalances, code: currencyCode))")
                        .font(.subheadline)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .layoutPriority(1)
                }

                BudgetProgressBar(progress: item.progress, height: 6)

                BudgetProgressLabels(
                    progress: item.progress,
                    remaining: item.allocated - item.spent,
                    currencyCode: currencyCode,
                    isClosed: isClosed
                )
                .font(.footnote)
            }

            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Piezas comunes

/// Gastado de total, gráfica del mes, porcentaje, lo que queda, comparación y previsión.
private struct BudgetSummary: View {
    @AppStorage(HideBalances.storageKey) private var hideBalances = false

    let forecast: SpendingForecast
    let pace: BudgetPace
    let currencyCode: String
    /// Un mes ya terminado: cambia los textos a pasado.
    var closedMonth: Date?
    var chartHeight: CGFloat = 110
    var showsScale = false
    var showsChevron = false

    private var progress: Double {
        budgetProgress(spent: forecast.spentSoFar, total: forecast.monthlyBudget)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(forecast.spentSoFar.masked(hideBalances, code: currencyCode))
                    .font(.title.weight(.semibold))
                    .layoutPriority(1)
                Text("de \(forecast.monthlyBudget.masked(hideBalances, code: currencyCode))")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                if showsChevron {
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
            }
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.6)

            BudgetPaceChart(
                pace: pace,
                budget: forecast.monthlyBudget,
                tint: budgetTint(progress),
                currencyCode: currencyCode,
                showsScale: showsScale && !hideBalances
            )
            .frame(height: chartHeight)

            BudgetPaceLegend(
                pace: pace,
                tint: budgetTint(progress),
                monthName: closedMonth.map { budgetMonthName($0) } ?? "Este mes"
            )

            BudgetProgressLabels(
                progress: progress,
                remaining: forecast.remainingBudget,
                currencyCode: currencyCode,
                isClosed: closedMonth != nil
            )
            .font(.subheadline)

            if let paceText {
                Text(paceText)
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let forecastText {
                Text(forecastText)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .multilineTextAlignment(.leading)
        .accessibilityElement(children: .combine)
    }

    private var paceText: String? {
        guard let difference = pace.difference else { return nil }
        let amount = abs(difference)
        let direction = difference > 0 ? "más" : "menos"
        if closedMonth != nil {
            guard amount >= 1 else { return "Gastaste lo mismo que los meses anteriores." }
            guard !hideBalances else { return "Gastaste \(direction) que los meses anteriores." }
            return "Gastaste \(amount.asCurrency(code: currencyCode)) \(direction) que los meses anteriores."
        }
        guard amount >= 1 else { return "Llevas lo mismo que otros meses a estas alturas." }
        guard !hideBalances else { return "Llevas gastado \(direction) que otros meses a estas alturas." }
        return "Llevas \(amount.asCurrency(code: currencyCode)) \(direction) que otros meses a estas alturas."
    }

    private var forecastText: String? {
        guard forecast.daysRemaining > 0,
              forecast.projectedMonthEndSpend > forecast.spentSoFar else { return nil }

        let basis: String
        if forecast.basis == .historicalAverage {
            basis = "Según tus últimos meses"
        } else if forecast.reliability == .low {
            basis = "Es pronto para saberlo, pero a este ritmo"
        } else {
            basis = "A este ritmo"
        }

        let projected = forecast.projectedMonthEndSpend.masked(hideBalances, code: currencyCode)
        guard forecast.status == .risk, let depletionDate = forecast.estimatedDepletionDate else {
            return "\(basis), acabarás el mes en \(projected)."
        }
        let day = Calendar.current.component(.day, from: depletionDate)
        return "\(basis), se te acabará hacia el día \(day) y terminarás el mes en \(projected)."
    }
}

/// «80 %» a la izquierda y lo que queda o lo que te has pasado a la derecha.
private struct BudgetProgressLabels: View {
    @AppStorage(HideBalances.storageKey) private var hideBalances = false

    let progress: Double
    let remaining: Decimal
    let currencyCode: String
    let isClosed: Bool

    private var remainingText: String {
        if isClosed {
            if remaining > 0 { return "Te sobraron \(remaining.masked(hideBalances, code: currencyCode))" }
            if remaining < 0 { return "Te pasaste \((-remaining).masked(hideBalances, code: currencyCode))" }
            return "Lo gastaste entero"
        }
        if remaining > 0 { return "Te quedan \(remaining.masked(hideBalances, code: currencyCode))" }
        if remaining < 0 { return "Te has pasado \((-remaining).masked(hideBalances, code: currencyCode))" }
        return "Lo has gastado entero"
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(FinancePercent.whole(fraction: progress))
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text(remainingText)
                .foregroundStyle(remaining < 0 ? .red : .secondary)
                .minimumScaleFactor(0.8)
        }
        .monospacedDigit()
        .lineLimit(1)
    }
}

/// Gasto acumulado del mes frente al habitual, con el presupuesto como tope.
private struct BudgetPaceChart: View {
    let pace: BudgetPace
    let budget: Decimal
    let tint: Color
    let currencyCode: String
    let showsScale: Bool

    private struct Point: Identifiable {
        let id: Int
        let amount: Double
    }

    private func points(_ amounts: [Decimal]) -> [Point] {
        amounts.enumerated().map { Point(id: $0.offset + 1, amount: NSDecimalNumber(decimal: $0.element).doubleValue) }
    }

    var body: some View {
        let current = points(pace.current)

        Chart {
            RuleMark(y: .value("Presupuesto", NSDecimalNumber(decimal: budget).doubleValue))
                .lineStyle(StrokeStyle(lineWidth: 1))
                .foregroundStyle(Color.primary.opacity(0.35))

            ForEach(points(pace.usual)) { point in
                LineMark(
                    x: .value("Día", point.id),
                    y: .value("Gasto", point.amount),
                    series: .value("Serie", "Otros meses")
                )
                .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, dash: [4, 5]))
                .foregroundStyle(Color.secondary)
            }

            ForEach(current) { point in
                LineMark(
                    x: .value("Día", point.id),
                    y: .value("Gasto", point.amount),
                    series: .value("Serie", "Este mes")
                )
                .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                .foregroundStyle(tint)
            }

            if let today = current.last {
                PointMark(x: .value("Día", today.id), y: .value("Gasto", today.amount))
                    .symbolSize(45)
                    .foregroundStyle(tint)
            }
        }
        .chartXScale(domain: 1...pace.daysInMonth)
        .chartXAxis {
            AxisMarks(values: [1, 10, 20, pace.daysInMonth]) { value in
                AxisValueLabel(anchor: anchor(for: value.as(Int.self))) {
                    if let day = value.as(Int.self) {
                        Text("\(day)")
                    }
                }
            }
        }
        .chartYAxis {
            if showsScale {
                AxisMarks(position: .trailing, values: .automatic(desiredCount: 4)) { value in
                    AxisValueLabel {
                        if let amount = value.as(Double.self) {
                            Text(Decimal(amount).asCurrency(code: currencyCode))
                        }
                    }
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Los extremos se pegan al borde para que no se corten.
    private func anchor(for day: Int?) -> UnitPoint {
        switch day {
        case 1: .topLeading
        case pace.daysInMonth: .topTrailing
        default: .top
        }
    }
}

private struct BudgetPaceLegend: View {
    let pace: BudgetPace
    let tint: Color
    let monthName: String

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) { items }
            VStack(alignment: .leading, spacing: 4) { items }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .accessibilityHidden(true)
    }

    @ViewBuilder private var items: some View {
        item(monthName, color: tint, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
        if pace.monthsUsed > 0 {
            item(
                "Media de \(pace.monthsUsed) meses",
                color: .secondary,
                style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [4, 5])
            )
        }
        item("Presupuesto", color: .primary.opacity(0.35), style: StrokeStyle(lineWidth: 1))
    }

    private func item(_ label: String, color: Color, style: StrokeStyle) -> some View {
        HStack(spacing: 6) {
            Path { path in
                path.move(to: CGPoint(x: 1, y: 4))
                path.addLine(to: CGPoint(x: 17, y: 4))
            }
            .stroke(color, style: style)
            .frame(width: 18, height: 8)
            Text(label)
                .lineLimit(1)
        }
    }
}

/// «Diciembre» o «Diciembre de 2026».
private func budgetMonthName(_ month: Date, includesYear: Bool = false) -> String {
    let style = Date.FormatStyle.dateTime.month(.wide).locale(Locale(identifier: "es_ES"))
    return month.formatted(includesYear ? style.year() : style).sentenceCased
}

private func budgetTint(_ progress: Double) -> Color {
    if progress > 1 { return .red }
    return progress >= 0.8 ? .orange : .financeAccent
}

private struct BudgetProgressBar: View {
    let progress: Double
    let height: CGFloat

    private var tint: Color { budgetTint(progress) }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.secondary.opacity(0.15))
                Capsule()
                    .fill(tint)
                    .frame(width: geo.size.width * min(max(progress, 0), 1))
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

private func budgetProgress(spent: Decimal, total: Decimal) -> Double {
    guard total > 0 else { return 0 }
    return NSDecimalNumber(decimal: spent / total).doubleValue
}

private func currentCategorySpending(
    movements: [Movement],
    categoryIDs: Set<UUID>,
    asOf date: Date = Date(),
    calendar: Calendar = .current
) -> [UUID: Decimal] {
    guard !categoryIDs.isEmpty else { return [:] }

    let monthStart = calendar.dateInterval(of: .month, for: date)?.start ?? date
    var totals: [UUID: Decimal] = [:]
    for movement in movements {
        let occurredAt = movement.occurredAt
        guard occurredAt >= monthStart, occurredAt <= date,
              movement.type == .expense,
              let categoryID = movement.category?.id,
              categoryIDs.contains(categoryID) else {
            continue
        }
        totals[categoryID, default: 0] += movement.statsExpenseAmount
    }
    return totals
}
