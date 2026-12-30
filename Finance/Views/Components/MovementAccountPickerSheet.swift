//
//  MovementAccountPickerSheet.swift
//  Finance
//
//  Created by OpenCode on 23/05/2026.
//

import SwiftUI
import SwiftData

/// Sección de banco con cuentas; orden congelado al abrir el sheet.
struct MovementAccountPickerBankSection: Identifiable {
    let id: String
    let bankName: String
    let accounts: [BankAccount]
}

/// Selector de cuenta a pantalla completa, agrupado por banco.
struct MovementAccountPickerSheet: View {
    private static let accountLookbackDays = 30

    @Environment(\.dismiss) private var dismiss

    @Query(sort: [SortDescriptor(\BankAccount.name)]) private var accounts: [BankAccount]
    @Query private var recentMovements: [Movement]

    @Binding var selection: BankAccount?

    var navigationTitle: String
    var excludingAccountID: UUID?
    var allowsAllAccounts: Bool
    var allAccountsTitle: String

    @State private var frozenBankSections: [MovementAccountPickerBankSection] = []
    @State private var hasFrozenLayout = false

    init(
        selection: Binding<BankAccount?>,
        navigationTitle: String = "Cuenta",
        excludingAccountID: UUID? = nil,
        allowsAllAccounts: Bool = false,
        allAccountsTitle: String = "Todas las cuentas"
    ) {
        _selection = selection
        self.navigationTitle = navigationTitle
        self.excludingAccountID = excludingAccountID
        self.allowsAllAccounts = allowsAllAccounts
        self.allAccountsTitle = allAccountsTitle

        let lookbackStart = Calendar.current.date(
            byAdding: .day,
            value: -Self.accountLookbackDays,
            to: Date()
        ) ?? .distantPast

        _recentMovements = Query(filter: #Predicate<Movement> { movement in
            movement.occurredAt >= lookbackStart
        })
    }

    private var activeAccounts: [BankAccount] {
        accounts.filter(\.isActive)
    }

    var body: some View {
        NavigationStack {
            Form {
                if allowsAllAccounts {
                    Section {
                        Button {
                            select(nil)
                        } label: {
                            MovementAccountPickerRow(
                                accountName: allAccountsTitle,
                                accountType: nil,
                                systemImage: "building.2",
                                tint: .financeAccent,
                                isSelected: selection == nil
                            )
                        }
                        .buttonStyle(.plain)
                    }
                    .financeGlassFormSection()
                }

                ForEach(frozenBankSections) { section in
                    Section {
                        ForEach(section.accounts, id: \.id) { account in
                            Button {
                                select(account)
                            } label: {
                                MovementAccountPickerRow(
                                    accountName: account.name,
                                    accountType: account.accountType.displayName,
                                    systemImage: account.accountType.icon,
                                    tint: account.accountType.color,
                                    isSelected: selection?.id == account.id
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    } header: {
                        FinanceGlassSectionHeader(title: section.bankName)
                    }
                    .financeGlassFormSection()
                }
            }
            .financeFormContainer()
            .navigationTitle(navigationTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    FinanceCancelButton { dismiss() }
                }
            }
        }
        .presentationDetents([.large])
        .onAppear(perform: freezeLayoutIfNeeded)
        .onChange(of: accounts.count) { _, _ in
            freezeLayoutIfNeeded()
        }
    }

    private func select(_ account: BankAccount?) {
        selection = account
        dismiss()
    }

    private func freezeLayoutIfNeeded() {
        guard !hasFrozenLayout, !activeAccounts.isEmpty else { return }

        let accountUsage = accountUsageCounts(from: recentMovements)
        frozenBankSections = buildFrozenBankSections(accountUsage: accountUsage)

        hasFrozenLayout = true
    }

    private func accountUsageCounts(from movements: [Movement]) -> [UUID: Int] {
        var counts: [UUID: Int] = [:]
        for movement in movements {
            if let accountID = movement.account?.id {
                counts[accountID, default: 0] += 1
            }
            if let destinationID = movement.destinationAccount?.id {
                counts[destinationID, default: 0] += 1
            }
        }
        return counts
    }

    private func buildFrozenBankSections(accountUsage: [UUID: Int]) -> [MovementAccountPickerBankSection] {
        let eligibleAccounts = activeAccounts.filter { account in
            guard let excludingAccountID else { return true }
            return account.id != excludingAccountID
        }

        let grouped = Dictionary(grouping: eligibleAccounts) { account in
            account.bank?.id.uuidString ?? "no-bank"
        }

        let sections = grouped.compactMap { key, bankAccounts -> (section: MovementAccountPickerBankSection, bankUsage: Int)? in
            guard let first = bankAccounts.first else { return nil }
            let sortedAccounts = bankAccounts.sorted {
                $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }
            let bankUsage = sortedAccounts.reduce(0) { partial, account in
                partial + accountUsage[account.id, default: 0]
            }
            let section = MovementAccountPickerBankSection(
                id: key,
                bankName: first.bankDisplayName,
                accounts: sortedAccounts
            )
            return (section, bankUsage)
        }

        return sections
            .sorted { lhs, rhs in
                if lhs.bankUsage != rhs.bankUsage {
                    return lhs.bankUsage > rhs.bankUsage
                }
                return lhs.section.bankName.localizedCaseInsensitiveCompare(rhs.section.bankName) == .orderedAscending
            }
            .map(\.section)
    }

}

private struct MovementAccountPickerRow: View {
    let accountName: String
    let accountType: String?
    let systemImage: String
    let tint: Color
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: systemImage)
                .foregroundStyle(tint)
                .frame(width: 28)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(accountName)
                    .foregroundStyle(.primary)
                // «Cuenta de ahorro» no necesita repetir debajo «Cuenta de ahorro».
                if let accountType, accountType.localizedCaseInsensitiveCompare(accountName) != .orderedSame {
                    Text(accountType)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer(minLength: 8)

            if isSelected {
                Image(systemName: "checkmark")
                    .fontWeight(.semibold)
                    .foregroundStyle(Color.financeAccent)
                    .accessibilityHidden(true)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}
