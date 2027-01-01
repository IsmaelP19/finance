//
//  DebtService.swift
//  Finance
//

import Foundation
import SwiftData

/// Une cada deuda con su pago recurrente y con las cuotas ya confirmadas.
enum DebtService {
    /// Desglose del patrimonio: cuentas, menos deudas, más bienes financiados.
    struct NetWorth: Equatable {
        let accounts: Decimal
        let debts: Decimal
        let assets: Decimal

        var total: Decimal { accounts - debts + assets }
    }

    static func summary(
        of debt: Debt,
        rules: [RecurringMovement],
        movements: [Movement],
        now: Date = Date(),
        calendar: Calendar = RecurringMovementService.recurrenceCalendar
    ) -> DebtCalculator.Summary {
        DebtCalculator.summary(
            terms: terms(of: debt, rules: rules),
            payments: confirmedPayments(of: debt, in: movements),
            now: now,
            calendar: calendar
        )
    }

    static func evolution(
        of debt: Debt,
        summary: DebtCalculator.Summary,
        rules: [RecurringMovement],
        movements: [Movement],
        calendar: Calendar = RecurringMovementService.recurrenceCalendar
    ) -> DebtCalculator.Evolution {
        DebtCalculator.evolution(
            terms: terms(of: debt, rules: rules),
            payments: confirmedPayments(of: debt, in: movements),
            summary: summary,
            calendar: calendar
        )
    }

    private static func terms(of debt: Debt, rules: [RecurringMovement]) -> DebtCalculator.Terms {
        DebtCalculator.Terms(
            outstandingPrincipal: debt.outstandingPrincipal,
            annualRate: debt.annualRate,
            installmentAmount: currentInstallment(of: debt, rules: rules),
            nextPaymentDate: debt.nextPaymentDate,
            finalPaymentDate: debt.finalPaymentDate,
            initialAmount: debt.initialAmount,
            totalInstallments: debt.totalInstallments
        )
    }

    static func confirmedPayments(of debt: Debt, in movements: [Movement]) -> [DebtCalculator.Payment] {
        payments(of: debt, in: movements).map {
            DebtCalculator.Payment(
                scheduledDate: $0.recurringScheduledAt ?? $0.occurredAt,
                amount: $0.amount
            )
        }
    }

    static func netWorth(
        accountsBalance: Decimal,
        debts: [Debt],
        rules: [RecurringMovement],
        movements: [Movement]
    ) -> NetWorth {
        NetWorth(
            accounts: accountsBalance,
            debts: debts.reduce(0) {
                $0 + summary(of: $1, rules: rules, movements: movements).remainingPrincipal
            },
            assets: debts.reduce(0) { $0 + ($1.assetValue ?? 0) }
        )
    }

    /// Regla que seguirá generando cuotas. Las partes ya cerradas de una regla
    /// dividida conservan el enlace, pero no determinan la cuota actual.
    static func activeRule(for debt: Debt, in rules: [RecurringMovement]) -> RecurringMovement? {
        rules
            .filter { $0.debtId == debt.id && $0.isActive && $0.type == .expense }
            .max { $0.startDate < $1.startDate }
    }

    /// Regla enlazada que está en pausa: no genera cuotas, pero volverá a hacerlo al reactivarla.
    static func pausedRule(for debt: Debt, in rules: [RecurringMovement]) -> RecurringMovement? {
        guard activeRule(for: debt, in: rules) == nil else { return nil }
        return rules.first { $0.debtId == debt.id && !$0.isActive && $0.endDate == nil }
    }

    /// El importe del recurrente manda, porque puede cambiarse desde el Calendario.
    static func currentInstallment(of debt: Debt, rules: [RecurringMovement]) -> Decimal {
        activeRule(for: debt, in: rules)?.amount ?? debt.installmentAmount
    }

    static func payments(of debt: Debt, in movements: [Movement]) -> [Movement] {
        movements.filter { $0.debtId == debt.id && $0.type == .expense }
    }

    /// Recurrentes que pueden representar la cuota: gastos mensuales activos sin otra deuda.
    static func linkableRules(for debt: Debt?, in rules: [RecurringMovement]) -> [RecurringMovement] {
        rules.filter {
            $0.isActive && $0.type == .expense && $0.frequency == .monthly
                && $0.account?.isActive == true
                && ($0.debtId == nil || $0.debtId == debt?.id)
        }
        .sorted { $0.concept.localizedCaseInsensitiveCompare($1.concept) == .orderedAscending }
    }

    /// Enlaza la deuda con un recurrente y recoge las cuotas que ya estuvieran confirmadas.
    @MainActor
    static func link(
        _ debt: Debt,
        to rule: RecurringMovement,
        rules: [RecurringMovement],
        movements: [Movement],
        calendar: Calendar = RecurringMovementService.recurrenceCalendar
    ) {
        if rule.debtId != debt.id {
            unlink(debt, rules: rules)
            rule.debtId = debt.id
            rule.updatedAt = Date()
        }
        let start = calendar.startOfDay(for: debt.nextPaymentDate)
        for movement in movements where movement.recurringRuleId == rule.id && movement.debtId == nil {
            let scheduled = calendar.startOfDay(for: movement.recurringScheduledAt ?? movement.occurredAt)
            guard scheduled >= start else { continue }
            movement.debtId = debt.id
            movement.updatedAt = Date()
        }
    }

    /// Deja de sumar cuotas nuevas; las ya confirmadas siguen contando.
    @MainActor
    static func unlink(_ debt: Debt, rules: [RecurringMovement]) {
        for rule in rules where rule.debtId == debt.id {
            rule.debtId = nil
            rule.updatedAt = Date()
        }
    }

    @MainActor
    static func makeRule(
        for debt: Debt,
        account: BankAccount,
        category: MovementCategory?,
        calendar: Calendar = RecurringMovementService.recurrenceCalendar
    ) -> RecurringMovement {
        let rule = RecurringMovement(
            concept: debt.name,
            amount: debt.installmentAmount,
            type: .expense,
            frequency: .monthly,
            dayOfMonth: max(
                calendar.component(.day, from: debt.nextPaymentDate),
                calendar.component(.day, from: debt.finalPaymentDate)
            ),
            startDate: calendar.startOfDay(for: debt.nextPaymentDate),
            endDate: calendar.startOfDay(for: debt.finalPaymentDate),
            account: account,
            category: category
        )
        rule.debtId = debt.id
        return rule
    }

    /// Elimina solo la deuda: el recurrente y los movimientos se conservan.
    @MainActor
    static func delete(_ debt: Debt, in modelContext: ModelContext) throws {
        let debtID = debt.id
        do {
            unlink(debt, rules: try modelContext.fetch(FetchDescriptor<RecurringMovement>()))
            let payments = try modelContext.fetch(
                FetchDescriptor<Movement>(predicate: #Predicate { $0.debtId == debtID })
            )
            for movement in payments {
                movement.debtId = nil
                movement.updatedAt = Date()
            }
            modelContext.delete(debt)
            try modelContext.save()
        } catch {
            modelContext.rollback()
            throw error
        }
    }
}
