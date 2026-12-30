//
//  AccountListView.swift
//  Finance
//
//  Created by Ismael Perez on 11/02/2026.
//

import SwiftUI
import SwiftData

/// Saldo total y cuentas agrupadas por tipo.
struct AccountListView: View {
    private static let deletionMessage = "La cuenta se ocultará permanentemente de Mis cuentas y dejará de aparecer en filtros y selectores. Sus movimientos se conservarán como histórico: seguirán visibles por mes y búsqueda, pero no podrás filtrarlos por cuenta ni editarlos o eliminarlos. Si hay reembolsos pendientes, podrás registrarlos en otra cuenta activa distinta. Esta acción es irreversible."

    @Environment(\.modelContext) private var modelContext
    @AppStorage(AppCurrency.storageKey) private var appCurrencyCode = AppCurrency.fallbackCode
    @AppStorage(HideBalances.storageKey) private var hideBalances = false
    @Query(sort: [SortDescriptor(\BankAccount.name)]) private var accounts: [BankAccount]
    @Query(sort: \Movement.occurredAt, order: .reverse) private var movements: [Movement]
    @Query(sort: \RecurringMovement.updatedAt, order: .reverse) private var recurringMovements: [RecurringMovement]

    @Query(sort: \InvestmentSnapshot.snapshotDate, order: .forward) private var investmentSnapshots: [InvestmentSnapshot]

    @Query private var debts: [Debt]

    @State private var showingAddAccount = false
    @State private var editingAccount: BankAccount?
    @State private var accountPendingDeletion: BankAccount?
    @State private var showingDeleteConfirmation = false
    @State private var showingDeleteError = false
    @State private var deleteErrorMessage = ""

    private var activeAccounts: [BankAccount] {
        accounts.filter(\.isActive)
    }

    private var groupedAccounts: [(type: AccountType, accounts: [BankAccount])] {
        let grouped = Dictionary(grouping: activeAccounts) { $0.accountType }
        return AccountType.allCases.compactMap { type in
            grouped[type].map { (type, $0) }
        }
    }

    var body: some View {
        NavigationStack {
            List {
                if activeAccounts.isEmpty {
                    FinanceEmptyStateContent(
                        "Sin cuentas",
                        systemImage: "building.columns",
                        description: Text("Pulsa + para añadir tu primera cuenta")
                    )
                    .financeGlassCenteredEmptyListRow(minHeight: 420)
                } else {
                    // Como cabecera y no como fila: la lista agrupada recorta las esquinas de
                    // sus filas, aunque sean transparentes, y se comía el texto.
                    Section {} header: {
                        BalanceHeader(
                            title: debts.isEmpty ? "Patrimonio" : "Saldo en cuentas",
                            amount: total(of: activeAccounts),
                            currencyCode: appCurrencyCode,
                            detail: debts.isEmpty ? nil : "Sin restar tus deudas"
                        )
                        .textCase(nil)
                        .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                    }

                    ForEach(groupedAccounts, id: \.type) { group in
                        accountSection(group.type, accounts: group.accounts)

                        if group.type == .investment {
                            performanceSection(for: group.accounts)
                        }
                    }
                }
            }
            .financeFormContainer()
            .navigationTitle("Cuentas")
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
                        showingAddAccount = true
                    } label: {
                        Image(systemName: "plus")
                            .financeToolbarIconStyle()
                    }
                    .accessibilityLabel("Añadir cuenta")
                }
            }
            .navigationDestination(for: UUID.self) { accountID in
                if let account = accounts.first(where: { $0.id == accountID }) {
                    AccountDetailView(account: account)
                } else {
                    FinanceEmptyStateContent(
                        "Cuenta no disponible",
                        systemImage: "building.columns",
                        description: Text("La cuenta seleccionada ya no está disponible")
                    )
                    .financeGlassPageBackground()
                }
            }
            .sheet(isPresented: $showingAddAccount) {
                AddAccountView()
            }
            .sheet(item: $editingAccount) { (account: BankAccount) in
                AddAccountView(existingAccount: account)
            }
            .confirmationDialog(
                "Eliminar cuenta",
                isPresented: $showingDeleteConfirmation,
                titleVisibility: .visible,
                presenting: accountPendingDeletion
            ) { account in
                Button("Cancelar", role: .cancel) {}
                Button("Eliminar", role: .destructive) {
                    delete(account)
                }
            } message: { _ in
                Text(Self.deletionMessage)
            }
            .alert("No se pudo eliminar la cuenta", isPresented: $showingDeleteError) {
                Button("Aceptar", role: .cancel) {}
            } message: {
                Text(deleteErrorMessage)
            }
        }
    }

    private func accountSection(_ type: AccountType, accounts: [BankAccount]) -> some View {
        let total = total(of: accounts)

        return Section {
            ForEach(accounts, id: \.id) { account in
                NavigationLink(value: account.id) {
                    AccountRowView(account: account)
                }
                .swipeActions(edge: .leading, allowsFullSwipe: false) {
                    Button {
                        editingAccount = account
                    } label: {
                        Label("Editar", systemImage: "pencil")
                    }
                    .tint(.financeAccent)
                }
                .swipeActions(edge: .trailing) {
                    Button(role: .destructive) {
                        accountPendingDeletion = account
                        showingDeleteConfirmation = true
                    } label: {
                        Label("Eliminar", systemImage: "trash")
                    }
                    .tint(.red)
                }
            }
        } header: {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                FinanceGlassSectionHeader(title: type.displayName)
                Spacer(minLength: 8)
                Text(total.masked(hideBalances, code: appCurrencyCode))
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(total.isNegative ? Color.red : Color.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .accessibilityElement(children: .combine)
        }
        .financeGlassFormSection()
    }

    private func performanceSection(for investments: [BankAccount]) -> some View {
        let snapshots = investmentSnapshots.filter {
            $0.account?.accountType == .investment && $0.account?.isActive == true
        }

        return Section {
            InvestmentPerformanceGrid(
                invested: investments.reduce(0) { $0 + $1.effectiveInvestedAmount },
                marketValue: investments.reduce(0) { $0 + $1.effectiveMarketValue },
                annualizedReturn: InvestmentReturnService.annualizedReturn(from: snapshots),
                maximumReturn: InvestmentDailyTotal.maximumReturnPercent(
                    in: InvestmentSnapshot.aggregatedDailyTotals(from: snapshots)
                ),
                currencyCode: appCurrencyCode
            )
        } header: {
            FinanceGlassSectionHeader(title: "Rentabilidad de tus inversiones")
        }
        .financeGlassFormSection()
    }

    private func total(of accounts: [BankAccount]) -> Decimal {
        accounts.reduce(0) { $0 + $1.balance }
    }

    private func delete(_ account: BankAccount) {
        CrashReportService.shared.recordBreadcrumb("Eliminando cuenta desde el listado")

        do {
            try AccountDeletionService.delete(account, allMovements: movements, recurringMovements: recurringMovements, in: modelContext)
        } catch {
            deleteErrorMessage = error.localizedDescription
            showingDeleteError = true
        }
    }
}

/// Wrapper de UIActivityViewController para compartir archivos desde SwiftUI.
struct ShareSheet: UIViewControllerRepresentable {
    let activityItems: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: activityItems, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
