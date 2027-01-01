//
//  ChartsView.swift
//  Finance
//
//  Created by Ismael Perez on 11/02/2026.
//

import SwiftUI
import SwiftData

struct TypeBalanceDatum: Identifiable {
    var id: String { type.rawValue }
    let type: AccountType
    let amount: Decimal
    let count: Int

    var amountDouble: Double {
        (amount as NSDecimalNumber).doubleValue
    }
}

struct BankBalanceDatum: Identifiable {
    let id: String
    let name: String
    let color: Color
    let iconName: String
    let amount: Decimal
    let count: Int

    var amountDouble: Double {
        (amount as NSDecimalNumber).doubleValue
    }
}

private struct ChartsDashboardData {
    let netWorth: DebtService.NetWorth
    let typeBalances: [TypeBalanceDatum]
    let bankBalances: [BankBalanceDatum]
    /// Pagos de recurrentes y deudas: lo único del histórico que usan esas secciones.
    let linkedMovements: [Movement]
    let latestWrappedMonth: WrappedMonth?
    let hasPendingWrapped: Bool
    let recoveredReimbursementAmountsByExpenseID: [UUID: Decimal]
    let pendingReimbursementMovements: [Movement]
    let totalPendingReimbursement: Decimal
}

/// Inicio: patrimonio actual, avisos, presupuesto, deudas, suscripciones y reparto del saldo.
struct ChartsView: View {
    let onSelectBudgetCategoryMovements: (UUID, Date) -> Void

    @AppStorage(AppCurrency.storageKey) private var appCurrencyCode = AppCurrency.fallbackCode
    @AppStorage(HideBalances.storageKey) private var hideBalances = false
    @Query(sort: [SortDescriptor(\BankAccount.name)]) private var accounts: [BankAccount]
    @Query(sort: \Movement.occurredAt, order: .reverse) private var movements: [Movement]
    @Query(filter: UncategorizedExpenseAttention.predicate, sort: \Movement.occurredAt, order: .reverse)
    private var uncategorizedExpenses: [Movement]
    @Query(filter: #Predicate<Movement> { $0.typeRaw == "income" && $0.reimbursementForId != nil })
    private var reimbursementIncomes: [Movement]
    @Query(sort: \Budget.createdAt) private var budgets: [Budget]
    @Query(sort: \Debt.createdAt) private var debts: [Debt]
    @Query(sort: \RecurringMovement.updatedAt, order: .reverse) private var recurringMovements: [RecurringMovement]
    @State private var showingDetailedStats = false
    @State private var showingPendingReimbursements = false
    @State private var showingWrappedHistory = false

    private var dashboardData: ChartsDashboardData? {
        let activeAccounts = accounts.filter(\.isActive)
        guard !activeAccounts.isEmpty else { return nil }

        let totalBalance = activeAccounts.reduce(Decimal(0)) { $0 + $1.balance }

        let groupedByType = Dictionary(grouping: activeAccounts) { $0.accountType }
        let typeBalances = AccountType.allCases.compactMap { type -> TypeBalanceDatum? in
            guard let typeAccounts = groupedByType[type], !typeAccounts.isEmpty else { return nil }
            let total = typeAccounts.reduce(Decimal(0)) { $0 + $1.balance }
            return TypeBalanceDatum(type: type, amount: total, count: typeAccounts.count)
        }

        let groupedByBank = Dictionary(grouping: activeAccounts) {
            $0.bank?.id.uuidString ?? "no-bank"
        }
        let bankBalances = groupedByBank.compactMap { key, groupedAccounts -> BankBalanceDatum? in
            guard let first = groupedAccounts.first else { return nil }
            let total = groupedAccounts.reduce(Decimal(0)) { $0 + $1.balance }
            return BankBalanceDatum(
                id: key,
                name: first.bank?.name ?? "Sin banco",
                color: first.bank?.color ?? .gray,
                iconName: first.bank?.iconName ?? "building.columns",
                amount: total,
                count: groupedAccounts.count
            )
        }
        .sorted { $0.amount > $1.amount }

        let recovered = reimbursementIncomes.reduce(into: [UUID: Decimal]()) { result, reimbursement in
            guard let expenseID = reimbursement.reimbursementForId else { return }
            result[expenseID, default: 0] += reimbursement.amount
        }

        var pendingWithAmount: [(movement: Movement, amount: Decimal)] = []
        var linkedMovements: [Movement] = []
        for movement in movements {
            if movement.recurringRuleId != nil || movement.debtId != nil {
                linkedMovements.append(movement)
            }
            guard movement.personalAmount != nil, movement.type == .expense, movement.isSharedExpense else { continue }
            let amount = movement.pendingReimbursementAmount(recoveredAmount: recovered[movement.id] ?? 0)
            guard amount > 0 else { continue }
            pendingWithAmount.append((movement, amount))
        }
        pendingWithAmount.sort { lhs, rhs in
            lhs.amount == rhs.amount
                ? lhs.movement.occurredAt > rhs.movement.occurredAt
                : lhs.amount > rhs.amount
        }

        let latestWrappedMonth = MonthlyWrappedService.latestClosedMonth(from: movements)
        return ChartsDashboardData(
            netWorth: DebtService.netWorth(
                accountsBalance: totalBalance,
                debts: debts,
                rules: recurringMovements,
                movements: linkedMovements
            ),
            typeBalances: typeBalances,
            bankBalances: bankBalances,
            linkedMovements: linkedMovements,
            latestWrappedMonth: latestWrappedMonth,
            hasPendingWrapped: latestWrappedMonth.map { !MonthlyWrappedService.hasSeen(month: $0) } ?? false,
            recoveredReimbursementAmountsByExpenseID: recovered,
            pendingReimbursementMovements: pendingWithAmount.map { $0.movement },
            totalPendingReimbursement: pendingWithAmount.reduce(Decimal(0)) { $0 + $1.amount }
        )
    }

    var body: some View {
        let data = dashboardData

        return NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    if let data {
                        netWorthCard(data.netWorth)

                        FinanceNoticeGroup {
                            BalanceShortfallBanner()
                            if !uncategorizedExpenses.isEmpty {
                                UncategorizedExpensesAttentionBanner(count: uncategorizedExpenses.count)
                            }
                            pendingReimbursementsNotice(data: data)
                            wrappedNotice(data: data)
                        }

                        BudgetsSection(
                            budgets: budgets,
                            movements: movements,
                            currencyCode: appCurrencyCode,
                            onSelectCategoryMovements: onSelectBudgetCategoryMovements
                        )

                        DebtsSection(
                            debts: debts,
                            rules: recurringMovements,
                            movements: data.linkedMovements,
                            currencyCode: appCurrencyCode
                        )

                        SubscriptionsSection(
                            rules: recurringMovements,
                            movements: data.linkedMovements,
                            currencyCode: appCurrencyCode
                        )

                        PatrimonyByTypeSection(
                            data: data.typeBalances, currencyCode: appCurrencyCode, hideBalances: hideBalances
                        )

                        BalanceByBankSection(
                            data: data.bankBalances, currencyCode: appCurrencyCode, hideBalances: hideBalances
                        )
                    } else {
                        FinanceNoticeGroup {
                            if !uncategorizedExpenses.isEmpty {
                                UncategorizedExpensesAttentionBanner(count: uncategorizedExpenses.count)
                            }
                        }
                        FinanceEmptyStateContent(
                            "Aún no hay cuentas",
                            systemImage: "building.columns",
                            description: Text("Añade la primera en la pestaña Cuentas para ver aquí tu patrimonio.")
                        )
                        .padding(.top, 80)
                    }
                }
                .financePageMargins()
                .padding(.top, 8)
                .padding(.bottom, 28)
            }
            .financeGlassPageBackground()
            .navigationTitle("Finance")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        hideBalances.toggle()
                    } label: {
                        Image(systemName: hideBalances ? "eye.slash" : "eye")
                            .financeToolbarIconStyle()
                    }
                    .accessibilityLabel(hideBalances ? "Mostrar saldos" : "Ocultar saldos")
                }

                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showingWrappedHistory = true
                    } label: {
                        Label("Resumen", systemImage: "calendar.badge.clock")
                            .labelStyle(.iconOnly)
                            .financeToolbarIconStyle()
                    }
                    .accessibilityLabel("Abrir resumen mensual")
                }

                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showingDetailedStats = true
                    } label: {
                        Label("Estadísticas", systemImage: "chart.bar.xaxis")
                            .labelStyle(.iconOnly)
                            .financeToolbarIconStyle()
                    }
                    .accessibilityLabel("Abrir estadísticas detalladas")
                }
            }
            .sheet(isPresented: $showingDetailedStats) {
                MovementStatsView()
            }
            .sheet(isPresented: $showingPendingReimbursements) {
                if let data {
                    PendingReimbursementsListView(
                        movements: data.pendingReimbursementMovements,
                        recoveredReimbursementAmountsByExpenseID: data.recoveredReimbursementAmountsByExpenseID,
                        currencyCode: appCurrencyCode
                    )
                }
            }
            .sheet(isPresented: $showingWrappedHistory) {
                MonthlyWrappedHistoryView(initialMonth: data?.latestWrappedMonth)
            }
        }
    }

    @ViewBuilder
    private func pendingReimbursementsNotice(data: ChartsDashboardData) -> some View {
        let count = data.pendingReimbursementMovements.count
        if count > 0 {
            FinanceNoticeRow(
                text: "Te deben \(data.totalPendingReimbursement.masked(hideBalances, code: appCurrencyCode))",
                detail: count == 1 ? "1 gasto compartido" : "\(count) gastos compartidos",
                systemImage: "person.2.fill"
            ) {
                showingPendingReimbursements = true
            }
        }
    }

    @ViewBuilder
    private func wrappedNotice(data: ChartsDashboardData) -> some View {
        if data.hasPendingWrapped, let latestWrappedMonth = data.latestWrappedMonth {
            FinanceNoticeRow(
                text: "Tu resumen de \(latestWrappedMonth.longLabel) está listo",
                systemImage: "calendar.badge.clock"
            ) {
                showingWrappedHistory = true
            }
        }
    }

    private func netWorthCard(_ netWorth: DebtService.NetWorth) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Patrimonio")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Text(netWorth.total.masked(hideBalances, code: appCurrencyCode))
                    .font(.system(size: 42, weight: .semibold, design: .rounded))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            .accessibilityElement(children: .combine)

            // Sin deudas ni bienes el patrimonio es la suma de las cuentas: no se repite.
            if netWorth.debts > 0 || netWorth.assets > 0 {
                VStack(spacing: 8) {
                    FinanceValueRow("En tus cuentas", value: netWorth.accounts.masked(hideBalances, code: appCurrencyCode))
                    if netWorth.assets > 0 {
                        FinanceValueRow("Lo que has comprado a plazos", value: netWorth.assets.masked(hideBalances, code: appCurrencyCode))
                    }
                    FinanceValueRow(
                        "Lo que debes",
                        value: "\(hideBalances ? "" : "−")\(netWorth.debts.masked(hideBalances, code: appCurrencyCode))"
                    )
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .financeGlassCard()
    }
}
