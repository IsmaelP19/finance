//
//  AccountDetailView.swift
//  Finance
//
//  Created by Ismael Pérez on 11/02/2026.
//

import SwiftUI
import SwiftData
import Charts

/// Pantalla de detalle de una cuenta bancaria.
/// Muestra toda la información y permite editar o eliminar la cuenta.
struct AccountDetailView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @AppStorage(AppCurrency.storageKey) private var appCurrencyCode = AppCurrency.fallbackCode
    @AppStorage(HideBalances.storageKey) private var hideBalances = false
    @Query(sort: \InvestmentSnapshot.snapshotDate, order: .forward) private var snapshots: [InvestmentSnapshot]
    @Query(sort: \Movement.occurredAt, order: .reverse) private var movements: [Movement]
    @Query(sort: \RecurringMovement.updatedAt, order: .reverse) private var recurringMovements: [RecurringMovement]

    @Bindable var account: BankAccount

    @State private var showingEditSheet = false
    @State private var showingDeleteConfirmation = false
    @State private var showingDeleteError = false
    @State private var deleteErrorMessage = ""
    @State private var showingInvestedUpdateSheet = false
    @State private var showingMarketValueUpdateSheet = false

    private var accountSnapshots: [InvestmentSnapshot] {
        InvestmentSnapshot.dailySnapshots(
            from: snapshots.filter { $0.account?.id == account.id }
        )
    }

    var body: some View {
        List {
            Group {
                BalanceHeader(
                    title: account.isInvestmentAccount ? "Valor de mercado" : "Saldo",
                    amount: account.isInvestmentAccount ? account.effectiveMarketValue : account.balance,
                    currencyCode: appCurrencyCode,
                    detail: headerDetail
                )

                if account.isArchived {
                    VStack(alignment: .leading, spacing: 4) {
                        Label("Cuenta eliminada", systemImage: "archivebox.fill")
                            .font(.subheadline.weight(.medium))
                        Text("Está oculta de Mis cuentas. Sus movimientos se conservan como histórico y no se pueden modificar.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .financeGlassCard()
                }

                if account.isInvestmentAccount {
                    let accountSnapshots = accountSnapshots

                    FinanceBlock("Evolución") {
                        investmentHistoryContent(for: accountSnapshots)
                    }

                    FinanceBlock("Rentabilidad") {
                        InvestmentPerformanceGrid(
                            invested: account.effectiveInvestedAmount,
                            marketValue: account.effectiveMarketValue,
                            annualizedReturn: InvestmentReturnService.annualizedReturn(from: accountSnapshots),
                            maximumReturn: maximumReturn(in: accountSnapshots),
                            currencyCode: appCurrencyCode
                        )
                    }
                }
            }
            .financeGlassClearListRow(insets: rowInsets)

            AccountBalanceForecastSection(account: account)

            if !account.notes.isEmpty {
                FinanceBlock("Notas") {
                    Text(account.notes)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .financeGlassClearListRow(insets: rowInsets)
            }
        }
        .financeGlassListContainer()
        .navigationTitle(account.name)
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            if account.isInvestmentAccount && !account.isArchived {
                InvestmentUpdateBar(
                    onUpdateInvested: { showingInvestedUpdateSheet = true },
                    onUpdateMarket: { showingMarketValueUpdateSheet = true }
                )
                .padding(.horizontal, 44)
                .padding(.bottom, 10)
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    hideBalances.toggle()
                } label: {
                    Image(systemName: hideBalances ? "eye.slash" : "eye")
                        .financeToolbarIconStyle()
                }
                .accessibilityLabel(hideBalances ? "Mostrar saldos" : "Ocultar saldos")

                if !account.isArchived {
                    Menu {
                        Button {
                            showingEditSheet = true
                        } label: {
                            Label("Editar cuenta", systemImage: "pencil")
                        }

                        Button(role: .destructive) {
                            showingDeleteConfirmation = true
                        } label: {
                            Label {
                                Text("Eliminar cuenta")
                            } icon: {
                                Image(systemName: "trash")
                                    .foregroundStyle(.red)
                            }
                        }
                        .tint(.red)
                    } label: {
                        Image(systemName: "ellipsis")
                            .financeToolbarIconStyle()
                    }
                    .accessibilityLabel("Acciones de cuenta")
                }
            }
        }
        .sheet(isPresented: $showingEditSheet) {
            AddAccountView(existingAccount: account)
        }
        .sheet(isPresented: $showingInvestedUpdateSheet) {
            InvestmentValueUpdateSheet(
                title: "Total invertido",
                footer: "Escribe todo lo que has puesto hasta esa fecha, no solo la última aportación.",
                initialValue: account.effectiveInvestedAmount,
                currencyCode: appCurrencyCode,
                onSave: { value, snapshotDate in
                    upsertInvestmentSnapshot(
                        on: snapshotDate,
                        investedAmount: value,
                        marketValue: nil
                    )

                    if isToday(snapshotDate) {
                        account.investedAmount = value
                        account.updatedAt = Date()
                    }
                }
            )
        }
        .sheet(isPresented: $showingMarketValueUpdateSheet) {
            InvestmentValueUpdateSheet(
                title: "Valor de mercado",
                initialValue: account.effectiveMarketValue,
                currencyCode: appCurrencyCode,
                onSave: { value, snapshotDate in
                    upsertInvestmentSnapshot(
                        on: snapshotDate,
                        investedAmount: nil,
                        marketValue: value
                    )

                    if shouldUpdateCurrentMarketValue(using: snapshotDate) {
                        account.marketValue = value
                        account.marketValueUpdatedAt = snapshotDate
                        account.balance = value
                        account.updatedAt = Date()
                    }
                }
            )
        }
        .confirmationDialog(
            "¿Eliminar cuenta?",
            isPresented: $showingDeleteConfirmation,
            titleVisibility: .visible
        ) {
            Button("Eliminar", role: .destructive) {
                deleteAccount()
            }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("La cuenta se ocultará permanentemente de Mis cuentas y dejará de aparecer en filtros y selectores. Sus movimientos se conservarán como histórico: seguirán visibles por mes y búsqueda, pero no podrás filtrarlos por cuenta ni editarlos o eliminarlos. Si hay reembolsos pendientes, podrás registrarlos en otra cuenta activa distinta. Esta acción es irreversible.")
        }
        .alert("No se pudo eliminar la cuenta", isPresented: $showingDeleteError) {
            Button("Aceptar", role: .cancel) {}
        } message: {
            Text(deleteErrorMessage)
        }
    }

    private var rowInsets: EdgeInsets {
        EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16)
    }

    private var headerDetail: String {
        let origin = "\(account.bankDisplayName) · \(account.accountType.displayName)"
        guard account.isInvestmentAccount, let updatedAt = account.marketValueUpdatedAt else { return origin }
        return "\(origin)\nActualizado el \(updatedAt.asSpanishShortDate())"
    }

    private func maximumReturn(in snapshots: [InvestmentSnapshot]) -> InvestmentPeakMetric? {
        InvestmentSnapshot.maximumReturnSnapshot(from: snapshots).map {
            InvestmentPeakMetric(
                value: $0.percentage,
                date: $0.snapshot.snapshotDate,
                monetaryValue: $0.snapshot.marketValue - $0.snapshot.investedAmount
            )
        }
    }

    @ViewBuilder
    private func investmentHistoryContent(for accountSnapshots: [InvestmentSnapshot]) -> some View {
        if accountSnapshots.isEmpty {
            FinanceEmptyStateContent(
                "Sin histórico",
                systemImage: "chart.line.uptrend.xyaxis",
                description: Text("Actualiza el valor de mercado para empezar a ver la evolución")
            )
            .padding(.vertical, 22)
        } else {
            InvestmentHistoryChartView(
                snapshots: accountSnapshots,
                currencyCode: appCurrencyCode,
                hideBalances: hideBalances
            )
        }
    }

    private func deleteAccount() {
        CrashReportService.shared.recordBreadcrumb("Eliminando cuenta desde su detalle")

        do {
            try AccountDeletionService.delete(account, allMovements: movements, recurringMovements: recurringMovements, in: modelContext)
            showingEditSheet = false
            showingInvestedUpdateSheet = false
            showingMarketValueUpdateSheet = false
            dismiss()
        } catch {
            deleteErrorMessage = error.localizedDescription
            showingDeleteError = true
        }
    }

    private func upsertInvestmentSnapshot(on date: Date, investedAmount: Decimal?, marketValue: Decimal?) {
        let normalizedDate = Calendar.current.startOfDay(for: date)

        if let existing = InvestmentSnapshot.latestSnapshot(
            on: normalizedDate,
            from: snapshots.filter { $0.account?.id == account.id }
        ) {
            if let investedAmount {
                existing.investedAmount = investedAmount
            }
            if let marketValue {
                existing.marketValue = marketValue
            }
            existing.updatedAt = Date()
            return
        }

        let snapshot = InvestmentSnapshot(
            snapshotDate: normalizedDate,
            investedAmount: investedAmount ?? account.effectiveInvestedAmount,
            marketValue: marketValue ?? account.effectiveMarketValue,
            account: account
        )
        modelContext.insert(snapshot)
    }

    private func isToday(_ date: Date) -> Bool {
        Calendar.current.isDateInToday(date)
    }

    private func shouldUpdateCurrentMarketValue(using snapshotDate: Date) -> Bool {
        guard let current = account.marketValueUpdatedAt else { return true }
        let selectedDay = Calendar.current.startOfDay(for: snapshotDate)
        let currentDay = Calendar.current.startOfDay(for: current)
        return selectedDay >= currentDay
    }
}

private struct InvestmentValueUpdateSheet: View {
    @Environment(\.dismiss) private var dismiss

    let title: String
    var footer: String?
    let initialValue: Decimal
    let currencyCode: String
    let onSave: (Decimal, Date) -> Void

    @State private var valueText = ""
    @FocusState private var isAmountFocused: Bool
    @State private var snapshotDate = Date()
    @State private var showingAlert = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Importe") {
                        HStack(spacing: 4) {
                            TextField("0,00", text: $valueText)
                                .keyboardType(.decimalPad)
                                .multilineTextAlignment(.trailing)
                                .focused($isAmountFocused)
                                .accessibilityLabel(title)
                            Text(AppCurrency.symbol(for: currencyCode)).foregroundStyle(.secondary)
                        }
                    }
                    DatePicker("Fecha", selection: $snapshotDate, displayedComponents: .date)
                } footer: {
                    if let footer {
                        Text(footer)
                    }
                }
                .financeGlassFormSection()
            }
            .environment(\.locale, Locale(identifier: "es_ES"))
            .financeFormContainer()
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    FinanceCancelButton { dismiss() }
                }

                ToolbarItem(placement: .confirmationAction) {
                    FinanceConfirmButton { save() }
                }
            }
            .onAppear {
                valueText = initialValue.asEditableAmount()
                isAmountFocused = true
            }
            .onChange(of: valueText) { _, newValue in
                let sanitized = EditableAmount.sanitizeInput(newValue)
                if sanitized != newValue {
                    valueText = sanitized
                }
            }
            .alert("Importe inválido", isPresented: $showingAlert) {
                Button("Aceptar", role: .cancel) {}
            } message: {
                Text("Introduce un importe válido mayor o igual que cero.")
            }
        }
    }

    private func save() {
        guard let parsed = EditableAmount.parse(valueText), parsed >= 0 else {
            showingAlert = true
            return
        }

        onSave(parsed, snapshotDate)
        dismiss()
    }
}

private enum InvestmentChartRange: String, CaseIterable, Identifiable {
    case oneMonth
    case threeMonths
    case sixMonths
    case oneYear
    case all

    var id: String { rawValue }

    var title: String {
        switch self {
        case .oneMonth:
            return "1M"
        case .threeMonths:
            return "3M"
        case .sixMonths:
            return "6M"
        case .oneYear:
            return "1A"
        case .all:
            return "Todo"
        }
    }

    func startDate(relativeTo reference: Date, calendar: Calendar = .current) -> Date? {
        switch self {
        case .oneMonth:
            return calendar.date(byAdding: .month, value: -1, to: reference)
        case .threeMonths:
            return calendar.date(byAdding: .month, value: -3, to: reference)
        case .sixMonths:
            return calendar.date(byAdding: .month, value: -6, to: reference)
        case .oneYear:
            return calendar.date(byAdding: .year, value: -1, to: reference)
        case .all:
            return nil
        }
    }
}

private struct InvestmentHistoryChartView: View {
    let snapshots: [InvestmentSnapshot]
    let currencyCode: String
    let hideBalances: Bool

    @State private var chosenRange: InvestmentChartRange?

    private var availableRanges: [InvestmentChartRange] {
        InvestmentChartRange.allCases.filter(isRangeAvailable)
    }

    private var selectedRange: InvestmentChartRange {
        let preferredOrder = [chosenRange, .sixMonths, .threeMonths, .oneMonth].compactMap { $0 }
        return preferredOrder.first(where: isRangeAvailable) ?? .all
    }

    private var displayedSnapshots: [InvestmentSnapshot] {
        guard let latestDate = snapshots.last?.snapshotDate,
              let startDate = selectedRange.startDate(relativeTo: latestDate) else { return snapshots }
        return snapshots.filter { $0.snapshotDate >= startDate }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if availableRanges.count > 1 {
                Picker("Periodo", selection: Binding(get: { selectedRange }, set: { chosenRange = $0 })) {
                    ForEach(availableRanges) { range in
                        Text(range.title).tag(range)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }

            InvestmentHistoryChartPlotView(
                snapshots: displayedSnapshots,
                currencyCode: currencyCode,
                hideBalances: hideBalances,
                selectionResetID: "\(selectedRange.rawValue)-\(hideBalances)"
            )
        }
    }

    private func isRangeAvailable(_ range: InvestmentChartRange) -> Bool {
        guard range != .all else { return true }
        guard let latestDate = snapshots.last?.snapshotDate,
              let firstDate = snapshots.first?.snapshotDate,
              let startDate = range.startDate(relativeTo: latestDate) else { return false }
        return firstDate <= startDate
    }
}

private struct InvestmentHistoryChartPlotView: View {
    let snapshots: [InvestmentSnapshot]
    let currencyCode: String
    let hideBalances: Bool
    let selectionResetID: String

    @State private var selectedDate: Date?

    private let investedColor = Color.secondary
    private let marketColor = Color.financeAccent
    private let xDomain: ClosedRange<Date>
    private let yDomain: ClosedRange<Double>
    private let renderSnapshots: [InvestmentSnapshot]

    init(
        snapshots: [InvestmentSnapshot],
        currencyCode: String,
        hideBalances: Bool,
        selectionResetID: String
    ) {
        self.snapshots = snapshots
        self.currencyCode = currencyCode
        self.hideBalances = hideBalances
        self.selectionResetID = selectionResetID
        self.xDomain = Self.chartXDomain(for: snapshots)
        self.yDomain = Self.chartYDomain(for: snapshots)
        self.renderSnapshots = Self.visualSnapshots(for: snapshots)
    }

    var body: some View {
        let highlightedSnapshot = highlightedSnapshot(in: snapshots)
        let areaBaseline = yDomain.lowerBound

        VStack(alignment: .leading, spacing: 12) {
            Chart {
                ForEach(renderSnapshots) { snapshot in
                    AreaMark(
                        x: .value("Fecha", snapshot.snapshotDate),
                        yStart: .value("Base", areaBaseline),
                        yEnd: .value("Invertido", snapshot.investedAmount.asDouble)
                    )
                    .foregroundStyle(
                        LinearGradient(
                            colors: [investedColor.opacity(0.35), investedColor.opacity(0.12)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )

                    LineMark(
                        x: .value("Fecha", snapshot.snapshotDate),
                        y: .value("Valor de mercado", snapshot.marketValue.asDouble)
                    )
                    .foregroundStyle(marketColor)
                    .interpolationMethod(.catmullRom)
                    .lineStyle(StrokeStyle(lineWidth: 2.5))
                }

                if let highlightedSnapshot {
                    RuleMark(x: .value("Selección", highlightedSnapshot.snapshotDate))
                        .foregroundStyle(Color.secondary.opacity(0.35))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))

                    PointMark(
                        x: .value("Fecha", highlightedSnapshot.snapshotDate),
                        y: .value("Mercado", highlightedSnapshot.marketValue.asDouble)
                    )
                    .symbolSize(70)
                    .foregroundStyle(marketColor)
                }
            }
            .id(hideBalances)
            .frame(height: 250)
            // Deja sitio para que el último punto no se corte en el borde.
            .chartXScale(domain: xDomain, range: .plotDimension(endPadding: 6))
            .chartYScale(domain: yDomain)
            .chartPlotStyle { plot in
                plot
                    .clipped()
            }
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.8, dash: [3, 3]))
                        .foregroundStyle(Color.secondary.opacity(0.25))
                    // `Color`: dentro de un gráfico, `.secondary` toma el color de acento.
                    AxisValueLabel(format: .dateTime.day().month(.abbreviated))
                        .foregroundStyle(Color.secondary)
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                    AxisGridLine()
                        .foregroundStyle(Color.secondary.opacity(0.2))
                    AxisValueLabel {
                        if let doubleValue = value.as(Double.self) {
                            Text(Decimal(doubleValue).asCurrency(code: currencyCode))
                                .font(.caption2)
                        }
                    }
                }
            }
            .chartOverlay { proxy in
                GeometryReader { geometry in
                    Rectangle()
                        .fill(.clear)
                        .contentShape(Rectangle())
                        .gesture(
                            DragGesture(minimumDistance: 0)
                                .onChanged { value in
                                    updateSelection(
                                        at: value.location,
                                        proxy: proxy,
                                        geometry: geometry,
                                        snapshots: snapshots
                                    )
                                }
                                .onEnded { _ in
                                    setSelectedDate(nil)
                                }
                        )
                }
            }

            if let highlightedSnapshot {
                selectionLegend(for: highlightedSnapshot)
            }

            if snapshots.count <= 1, let onlySnapshot = snapshots.first {
                Label(
                    "Solo hay un registro (\(onlySnapshot.snapshotDate.asSpanishShortDate())). Añade más días para ver la tendencia.",
                    systemImage: "info.circle"
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .onChange(of: selectionResetID) { _, _ in
            setSelectedDate(nil)
        }
    }

    private func selectionLegend(for snapshot: InvestmentSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Datos del \(snapshot.snapshotDate.asSpanishShortDate())")
                .font(.caption)
                .foregroundStyle(.secondary)
            legendItem(color: marketColor, text: "Valor de mercado", value: snapshot.marketValue)
            legendItem(color: investedColor, text: "Invertido", value: snapshot.investedAmount)
        }
    }

    private func legendItem(color: Color, text: String, value: Decimal) -> some View {
        HStack(spacing: 8) {
            Circle()
                .fill(color)
                .frame(width: 10, height: 10)
                .accessibilityHidden(true)
            FinanceValueRow(text, value: value.masked(hideBalances, code: currencyCode))
        }
    }

    private static func chartXDomain(for snapshots: [InvestmentSnapshot]) -> ClosedRange<Date> {
        guard let first = snapshots.first?.snapshotDate,
              let last = snapshots.last?.snapshotDate else {
            let now = Date()
            return now...now
        }

        if first == last {
            let calendar = Calendar.current
            let start = calendar.date(byAdding: .day, value: -3, to: first) ?? first
            let end = calendar.date(byAdding: .day, value: 3, to: first) ?? first
            return start...end
        }

        return first...last
    }

    private static func chartYDomain(for snapshots: [InvestmentSnapshot]) -> ClosedRange<Double> {
        guard let firstSnapshot = snapshots.first else { return 0...1 }

        var minValue = min(firstSnapshot.investedAmount.asDouble, firstSnapshot.marketValue.asDouble)
        var maxValue = max(firstSnapshot.investedAmount.asDouble, firstSnapshot.marketValue.asDouble)

        for snapshot in snapshots.dropFirst() {
            minValue = min(minValue, snapshot.investedAmount.asDouble, snapshot.marketValue.asDouble)
            maxValue = max(maxValue, snapshot.investedAmount.asDouble, snapshot.marketValue.asDouble)
        }

        let span = maxValue - minValue
        let minPadding = max(abs(maxValue) * 0.05, 1)
        let padding = max(span * 0.12, minPadding)
        let lower = max(0, minValue - padding)
        let upper = maxValue + padding

        if lower == upper {
            return max(0, lower - 1)...(upper + 1)
        }

        return lower...upper
    }

    private static func visualSnapshots(for snapshots: [InvestmentSnapshot]) -> [InvestmentSnapshot] {
        let maximumPointCount = 512
        guard snapshots.count > maximumPointCount else { return snapshots }

        let bucketCount = max(maximumPointCount / 4, 1)
        let bucketSize = Int(ceil(Double(snapshots.count) / Double(bucketCount)))
        var selectedIndices = Set<Int>()

        for bucket in 0..<bucketCount {
            let start = bucket * bucketSize
            guard start < snapshots.count else { break }
            let end = min(start + bucketSize, snapshots.count)
            let indices = start..<end
            selectedIndices.insert(start)
            selectedIndices.insert(end - 1)
            selectedIndices.insert(indices.min { Self.investedValue($0, snapshots) < Self.investedValue($1, snapshots) } ?? start)
            selectedIndices.insert(indices.max { Self.investedValue($0, snapshots) < Self.investedValue($1, snapshots) } ?? start)
            selectedIndices.insert(indices.min { Self.marketValue($0, snapshots) < Self.marketValue($1, snapshots) } ?? start)
            selectedIndices.insert(indices.max { Self.marketValue($0, snapshots) < Self.marketValue($1, snapshots) } ?? start)
        }

        return selectedIndices.sorted().map { snapshots[$0] }
    }

    private static func investedValue(_ index: Int, _ snapshots: [InvestmentSnapshot]) -> Double {
        (snapshots[index].investedAmount as NSDecimalNumber).doubleValue
    }

    private static func marketValue(_ index: Int, _ snapshots: [InvestmentSnapshot]) -> Double {
        (snapshots[index].marketValue as NSDecimalNumber).doubleValue
    }

    private func highlightedSnapshot(in snapshots: [InvestmentSnapshot]) -> InvestmentSnapshot? {
        guard let selectedDate else { return snapshots.last }
        return nearestSnapshot(to: selectedDate, in: snapshots) ?? snapshots.last
    }

    private func nearestSnapshot(to date: Date, in snapshots: [InvestmentSnapshot]) -> InvestmentSnapshot? {
        guard !snapshots.isEmpty else { return nil }

        var low = 0
        var high = snapshots.count

        while low < high {
            let middle = (low + high) / 2
            if snapshots[middle].snapshotDate < date {
                low = middle + 1
            } else {
                high = middle
            }
        }

        if low == 0 {
            return snapshots[0]
        }

        if low == snapshots.count {
            return snapshots[snapshots.count - 1]
        }

        let previous = snapshots[low - 1]
        let next = snapshots[low]
        let previousDistance = date.timeIntervalSince(previous.snapshotDate)
        let nextDistance = next.snapshotDate.timeIntervalSince(date)
        return previousDistance <= nextDistance ? previous : next
    }

    private func updateSelection(
        at location: CGPoint,
        proxy: ChartProxy,
        geometry: GeometryProxy,
        snapshots: [InvestmentSnapshot]
    ) {
        guard let plotFrame = proxy.plotFrame else {
            setSelectedDate(nil)
            return
        }

        let frame = geometry[plotFrame]
        let relativeX = location.x - frame.origin.x

        guard relativeX >= 0, relativeX <= frame.size.width else {
            setSelectedDate(nil)
            return
        }

        guard let date: Date = proxy.value(atX: relativeX),
              let nearestSnapshot = nearestSnapshot(to: date, in: snapshots) else {
            setSelectedDate(nil)
            return
        }

        setSelectedDate(nearestSnapshot.snapshotDate)
    }

    private func setSelectedDate(_ date: Date?) {
        guard selectedDate != date else { return }
        selectedDate = date
    }
}

private extension Decimal {
    var asDouble: Double {
        (self as NSDecimalNumber).doubleValue
    }
}
