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

    static func terms(of debt: Debt, rules: [RecurringMovement]) -> DebtCalculator.Terms {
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
        payments(of: debt, in: movements).compactMap { movement in
            if movement.isEarlyRepayment {
                guard countsInBalance(movement, of: debt) else { return nil }
                return DebtCalculator.Payment(
                    scheduledDate: movement.occurredAt,
                    amount: movement.earlyRepaymentPrincipal,
                    isEarlyRepayment: true
                )
            }
            return DebtCalculator.Payment(
                scheduledDate: movement.recurringScheduledAt ?? movement.occurredAt,
                amount: movement.amount
            )
        }
    }

    /// Una amortización apuntada antes de corregir el saldo con el banco ya está incluida en él.
    private static func countsInBalance(_ repayment: Movement, of debt: Debt) -> Bool {
        debt.principalSetAt.map { repayment.createdAt > $0 } ?? true
    }

    static func earlyRepayments(of debt: Debt, in movements: [Movement]) -> [Movement] {
        payments(of: debt, in: movements)
            .filter(\.isEarlyRepayment)
            .sorted { $0.occurredAt > $1.occurredAt }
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

    // MARK: - Amortizaciones

    /// Apunta el pago, baja la deuda y ajusta el recurrente: termina antes, cobra menos o se cierra.
    /// - Parameter cost: comisión e intereses que se pagan además de `principal`.
    @MainActor
    @discardableResult
    static func repayEarly(
        _ debt: Debt,
        principal: Decimal,
        cost: Decimal,
        lowersInstallment: Bool,
        on date: Date,
        account: BankAccount,
        category: MovementCategory?,
        currencyCode: String,
        in modelContext: ModelContext,
        now: Date = Date(),
        calendar: Calendar = RecurringMovementService.recurrenceCalendar
    ) throws -> Movement {
        do {
            let rules = try modelContext.fetch(FetchDescriptor<RecurringMovement>())
            let movements = try modelContext.fetch(FetchDescriptor<Movement>())
            let terms = terms(of: debt, rules: rules)
            let plan = DebtCalculator.earlyRepayment(
                of: principal, on: date, lowersInstallment: lowersInstallment, terms: terms,
                payments: confirmedPayments(of: debt, in: movements), now: now, calendar: calendar
            )

            account.currency = currencyCode
            account.balance -= principal + cost
            account.updatedAt = Date()
            let movement = Movement(
                concept: "Amortización de \(debt.name)",
                amount: principal + cost,
                type: .expense,
                occurredAt: date,
                account: account,
                category: category,
                resultingBalance: account.balance
            )
            movement.debtId = debt.id
            movement.earlyRepaymentCost = cost
            modelContext.insert(movement)

            let rule = activeRule(for: debt, in: rules)
            if plan.after.isPaidOff {
                if let rule, let next = plan.before.nextInstallment {
                    rule.endDate = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: next.date))
                    rule.isActive = false
                    rule.updatedAt = Date()
                }
            } else {
                if plan.installmentAmount != terms.installmentAmount, let next = plan.before.nextInstallment {
                    movement.installmentBeforeRepayment = terms.installmentAmount
                    debt.installmentAmount = plan.installmentAmount
                    if let rule {
                        // Las cuotas ya pagadas conservan su importe.
                        let future = RecurringMovementService.ruleForFutureChanges(
                            from: rule, boundaryDate: next.date, movements: movements,
                            in: modelContext, calendar: calendar
                        )
                        future.amount = plan.installmentAmount
                        future.updatedAt = Date()
                    }
                }
                updateRuleEnd(
                    for: debt,
                    rules: try modelContext.fetch(FetchDescriptor<RecurringMovement>()),
                    movements: movements + [movement]
                )
            }
            debt.updatedAt = Date()
            _ = try MovementBalanceService.rebuild(in: modelContext)
            try modelContext.save()
            return movement
        } catch {
            modelContext.rollback()
            throw error
        }
    }

    /// Recupera la cuota y el recurrente que había antes de una amortización que se va a borrar.
    /// No borra el movimiento ni guarda el contexto.
    @MainActor
    static func undoEarlyRepayment(
        _ repayment: Movement,
        debts: [Debt],
        rules: [RecurringMovement],
        movements: [Movement]
    ) {
        guard repayment.isEarlyRepayment,
              let debt = debts.first(where: { $0.id == repayment.debtId }),
              countsInBalance(repayment, of: debt) else { return }

        if summary(of: debt, rules: rules, movements: movements).isPaidOff,
           activeRule(for: debt, in: rules) == nil,
           let closed = rules
            .filter({ $0.debtId == debt.id && $0.type == .expense && $0.endDate != nil })
            .max(by: { $0.startDate < $1.startDate }) {
            closed.isActive = true
            closed.updatedAt = Date()
        }

        if let previous = repayment.installmentBeforeRepayment {
            let later = earlyRepayments(of: debt, in: movements)
                .filter { $0.createdAt > repayment.createdAt && $0.installmentBeforeRepayment != nil }
                .min { $0.createdAt < $1.createdAt }
            if let later {
                later.installmentBeforeRepayment = previous
            } else {
                debt.installmentAmount = previous
                if let rule = activeRule(for: debt, in: rules) {
                    rule.amount = previous
                    rule.updatedAt = Date()
                }
            }
        }
        debt.updatedAt = Date()
        updateRuleEnd(for: debt, rules: rules, movements: movements.filter { $0.id != repayment.id })
    }

    /// Lo que toca pagar en una fecha: la última cuota de una deuda salda el resto y suele ser distinta.
    @MainActor
    static func amountDue(
        for rule: RecurringMovement,
        on dueDate: Date,
        in modelContext: ModelContext,
        calendar: Calendar = RecurringMovementService.recurrenceCalendar
    ) -> Decimal {
        guard let debtID = rule.debtId,
              let debt = try? modelContext.fetch(
                FetchDescriptor<Debt>(predicate: #Predicate { $0.id == debtID })
              ).first,
              let movements = try? modelContext.fetch(
                FetchDescriptor<Movement>(predicate: #Predicate { $0.debtId == debtID })
              ),
              let last = summary(of: debt, rules: [rule], movements: movements).lastInstallment,
              calendar.isDate(last.date, equalTo: dueDate, toGranularity: .month) else { return rule.amount }
        return last.amount
    }

    /// El recurrente termina con la última cuota que de verdad queda.
    @MainActor
    static func updateRuleEnd(for debt: Debt, rules: [RecurringMovement], movements: [Movement]) {
        guard let rule = activeRule(for: debt, in: rules), let end = rule.endDate,
              let last = summary(of: debt, rules: rules, movements: movements).lastInstallment?.date,
              end != last else { return }
        rule.endDate = last
        rule.updatedAt = Date()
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
