//
//  Debt.swift
//  Finance
//

import Foundation
import SwiftData

/// Préstamo a tipo fijo con cuotas mensuales.
///
/// `outstandingPrincipal` es el dato del banco en un momento concreto e incluye
/// todas las cuotas anteriores a `nextPaymentDate`. El capital actual no se
/// persiste: se calcula con los movimientos confirmados desde esa fecha, de modo
/// que editar o borrar una cuota nunca deja la deuda descuadrada.
@Model
final class Debt {
    var id: UUID
    var name: String
    var outstandingPrincipal: Decimal
    var nextPaymentDate: Date
    var finalPaymentDate: Date
    /// TIN anual en porcentaje: 6,5 significa 6,5 %.
    var annualRate: Decimal
    var installmentAmount: Decimal
    var initialAmount: Decimal?
    var totalInstallments: Int?
    /// TAE informativa; no interviene en los cálculos.
    var annualEquivalentRate: Decimal?
    /// Comisión por amortización anticipada, en porcentaje.
    var earlyRepaymentFeeRate: Decimal?
    /// Valor estimado del bien financiado, actualizado a mano.
    var assetValue: Decimal?
    var notes: String
    /// Cuándo se corrigió `outstandingPrincipal` con el dato del banco. Las amortizaciones
    /// apuntadas antes ya están incluidas en él.
    var principalSetAt: Date?
    var createdAt: Date
    var updatedAt: Date

    init(
        name: String,
        outstandingPrincipal: Decimal,
        nextPaymentDate: Date,
        finalPaymentDate: Date,
        annualRate: Decimal,
        installmentAmount: Decimal,
        initialAmount: Decimal? = nil,
        totalInstallments: Int? = nil,
        annualEquivalentRate: Decimal? = nil,
        earlyRepaymentFeeRate: Decimal? = nil,
        assetValue: Decimal? = nil,
        notes: String = ""
    ) {
        self.id = UUID()
        self.name = name
        self.outstandingPrincipal = outstandingPrincipal
        self.nextPaymentDate = nextPaymentDate
        self.finalPaymentDate = finalPaymentDate
        self.annualRate = annualRate
        self.installmentAmount = installmentAmount
        self.initialAmount = initialAmount
        self.totalInstallments = totalInstallments
        self.annualEquivalentRate = annualEquivalentRate
        self.earlyRepaymentFeeRate = earlyRepaymentFeeRate
        self.assetValue = assetValue
        self.notes = notes
        self.createdAt = Date()
        self.updatedAt = Date()
    }
}

// MARK: - Codable DTO para Export/Import JSON

nonisolated struct DebtDTO: Codable, Sendable, Hashable {
    let id: UUID
    let name: String
    let outstandingPrincipal: Decimal
    let nextPaymentDate: Date
    let finalPaymentDate: Date
    let annualRate: Decimal
    let installmentAmount: Decimal
    let initialAmount: Decimal?
    let totalInstallments: Int?
    let annualEquivalentRate: Decimal?
    let earlyRepaymentFeeRate: Decimal?
    let assetValue: Decimal?
    let notes: String
    let principalSetAt: Date?
    let createdAt: Date
    let updatedAt: Date

    @MainActor
    init(from debt: Debt) {
        id = debt.id
        name = debt.name
        outstandingPrincipal = debt.outstandingPrincipal
        nextPaymentDate = debt.nextPaymentDate
        finalPaymentDate = debt.finalPaymentDate
        annualRate = debt.annualRate
        installmentAmount = debt.installmentAmount
        initialAmount = debt.initialAmount
        totalInstallments = debt.totalInstallments
        annualEquivalentRate = debt.annualEquivalentRate
        earlyRepaymentFeeRate = debt.earlyRepaymentFeeRate
        assetValue = debt.assetValue
        notes = debt.notes
        principalSetAt = debt.principalSetAt
        createdAt = debt.createdAt
        updatedAt = debt.updatedAt
    }

    @MainActor
    func toModel() -> Debt {
        let debt = Debt(
            name: name,
            outstandingPrincipal: outstandingPrincipal,
            nextPaymentDate: nextPaymentDate,
            finalPaymentDate: finalPaymentDate,
            annualRate: annualRate,
            installmentAmount: installmentAmount,
            initialAmount: initialAmount,
            totalInstallments: totalInstallments,
            annualEquivalentRate: annualEquivalentRate,
            earlyRepaymentFeeRate: earlyRepaymentFeeRate,
            assetValue: assetValue,
            notes: notes
        )
        debt.id = id
        debt.principalSetAt = principalSetAt
        debt.createdAt = createdAt
        debt.updatedAt = updatedAt
        return debt
    }
}
