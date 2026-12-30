//
//  InvestmentReturnTests.swift
//  FinanceTests
//

import Foundation
import Testing
@testable import Finance

/// Datos inventados.
@MainActor
struct InvestmentReturnTests {
    private let fund = BankAccount(name: "Fondo", accountType: .investment)
    private let gold = BankAccount(name: "Oro", accountType: .investment)

    @Test func aYearWithoutContributionsIsThePlainReturn() throws {
        let result = try #require(annualized([
            snapshot(fund, 0, invested: 900, market: 1000), snapshot(fund, 365, invested: 900, market: 1100)
        ]))
        // Cuenta desde el valor inicial, no desde lo invertido antes de medir.
        #expect(percent(result) == 10)
        #expect(result.profit == 100)
        #expect(!result.isEstimate && result.days == 365)
    }

    @Test func lateContributionsDoNotDiluteTheReturn() throws {
        // 1.000 € crecen un 10 % y se aportan otros 1.000 € el último día.
        let result = try #require(annualized([
            snapshot(fund, 0, invested: 1000, market: 1000),
            snapshot(fund, 364, invested: 1000, market: 1100),
            snapshot(fund, 365, invested: 2000, market: 2100)
        ]))
        #expect(percent(result) == 10)
        #expect(result.profit == 100)
    }

    @Test func shortPeriodsAreEstimatesOrHidden() throws {
        let half = try #require(annualized([
            snapshot(fund, 0, invested: 1000, market: 1000), snapshot(fund, 180, invested: 1000, market: 1050)
        ]))
        #expect(half.isEstimate)
        #expect(percent(half) > 10 && percent(half) < 10.5)
        #expect(annualized([
            snapshot(fund, 0, invested: 1000, market: 1000), snapshot(fund, 89, invested: 1000, market: 1050)
        ]) == nil)
        #expect(annualized([]) == nil)
        #expect(annualized([snapshot(fund, 0, invested: 1000, market: 1000)]) == nil)
    }

    @Test func losses() throws {
        let result = try #require(annualized([
            snapshot(fund, 0, invested: 1000, market: 1000), snapshot(fund, 365, invested: 1000, market: 800)
        ]))
        #expect(percent(result) == -20)
        #expect(result.profit == -200)
    }

    @Test func accountsStartingLaterDoNotAddFakeProfit() throws {
        let result = try #require(annualized([
            snapshot(fund, 0, invested: 1000, market: 1000), snapshot(fund, 365, invested: 1000, market: 1100),
            // Empieza a medirse con 400 € ya ganados y no se mueve.
            snapshot(gold, 100, invested: 100, market: 500), snapshot(gold, 365, invested: 100, market: 500)
        ]))
        #expect(result.profit == 100)
        #expect(percent(result) > 7 && percent(result) < 8)
    }

    @Test func withdrawals() throws {
        let partial = try #require(annualized([
            snapshot(fund, 0, invested: 1000, market: 1000),
            snapshot(fund, 364, invested: 1000, market: 1100),
            snapshot(fund, 365, invested: 500, market: 600)
        ]))
        #expect(percent(partial) == 10)
        // Al retirarlo todo, lo invertido solo baja 1.000 € aunque salgan 1.100 €.
        let total = try #require(annualized([
            snapshot(fund, 0, invested: 1000, market: 1000),
            snapshot(fund, 364, invested: 1000, market: 1100),
            snapshot(fund, 365, invested: 0, market: 0)
        ]))
        #expect(percent(total) == 10)
        #expect(total.profit == 100)
    }

    // MARK: - Ayudas

    private func annualized(_ snapshots: [InvestmentSnapshot]) -> InvestmentAnnualizedReturn? {
        InvestmentReturnService.annualizedReturn(from: snapshots)
    }

    private func percent(_ result: InvestmentAnnualizedReturn) -> Double {
        (NSDecimalNumber(decimal: result.percent).doubleValue * 100).rounded() / 100
    }

    private func snapshot(_ account: BankAccount, _ day: Int, invested: Decimal, market: Decimal) -> InvestmentSnapshot {
        let start = Calendar.current.date(from: DateComponents(year: 2025, month: 1, day: 10, hour: 12))!
        return InvestmentSnapshot(
            snapshotDate: Calendar.current.date(byAdding: .day, value: day, to: start)!,
            investedAmount: invested, marketValue: market, account: account
        )
    }
}
