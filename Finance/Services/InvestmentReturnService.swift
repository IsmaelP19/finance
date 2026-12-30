//
//  InvestmentReturnService.swift
//  Finance
//

import Foundation

/// Lo que ha rendido una inversión al año, según cuándo entró y salió cada euro (TIR).
struct InvestmentAnnualizedReturn: Equatable {
    /// En tanto por ciento.
    let percent: Decimal
    /// Ganancia del periodo medido, sin contar las aportaciones.
    let profit: Decimal
    let startDate: Date
    let days: Int

    /// Con menos de un año se está proyectando lo ocurrido en ese tiempo.
    var isEstimate: Bool { days < 365 }
}

enum InvestmentReturnService {
    /// Con menos tiempo, anualizar convierte cualquier vaivén en una cifra engañosa.
    static let minimumDays = 90

    private struct CashFlow {
        let day: Date
        /// Negativo si el dinero entra en la inversión; positivo si sale.
        let amount: Decimal
    }

    /// Las aportaciones salen de los cambios del importe invertido, que también recoge las
    /// que no tienen movimiento. Cada cuenta se calcula por separado antes de juntarlas: así
    /// el saldo inicial de una cuenta que empieza más tarde no cuenta como ganancia.
    static func annualizedReturn(
        from snapshots: [InvestmentSnapshot],
        calendar: Calendar = .current
    ) -> InvestmentAnnualizedReturn? {
        let flows = Dictionary(grouping: snapshots, by: { $0.account?.id })
            .values
            .flatMap { cashFlows(from: $0, calendar: calendar) }

        guard let start = flows.map(\.day).min(),
              let end = flows.map(\.day).max(),
              let days = calendar.dateComponents([.day], from: start, to: end).day,
              days >= minimumDays else { return nil }

        let points = flows.map { flow in
            (
                years: Double(calendar.dateComponents([.day], from: start, to: flow.day).day ?? 0) / 365,
                amount: NSDecimalNumber(decimal: flow.amount).doubleValue
            )
        }
        guard let rate = rate(for: points) else { return nil }
        return InvestmentAnnualizedReturn(
            percent: Decimal(rate * 100),
            profit: flows.reduce(Decimal(0)) { $0 + $1.amount },
            startDate: start,
            days: days
        )
    }

    /// Valor inicial como entrada, cambios de lo invertido y valor final como salida.
    private static func cashFlows(from snapshots: [InvestmentSnapshot], calendar: Calendar) -> [CashFlow] {
        let measurements = InvestmentSnapshot.dailySnapshots(from: snapshots, calendar: calendar)
            .drop { $0.marketValue <= 0 }
        guard let first = measurements.first, let last = measurements.last, measurements.count > 1 else { return [] }

        var flows = [CashFlow(day: calendar.startOfDay(for: first.snapshotDate), amount: -first.marketValue)]
        for (previous, current) in zip(measurements, measurements.dropFirst()) {
            var withdrawn = previous.investedAmount - current.investedAmount
            // Lo invertido no baja de cero: al retirar también las ganancias, lo que
            // ha salido de verdad es lo que ha bajado el valor.
            if withdrawn > 0, current.investedAmount <= 0 {
                withdrawn = max(withdrawn, previous.marketValue - current.marketValue)
            }
            if withdrawn != 0 {
                flows.append(CashFlow(day: calendar.startOfDay(for: current.snapshotDate), amount: withdrawn))
            }
        }
        flows.append(CashFlow(day: calendar.startOfDay(for: last.snapshotDate), amount: last.marketValue))
        return flows
    }

    /// Tasa anual que iguala entradas y salidas, por bisección.
    private static func rate(for points: [(years: Double, amount: Double)]) -> Double? {
        func netValue(_ rate: Double) -> Double {
            points.reduce(0) { $0 + $1.amount / pow(1 + rate, $1.years) }
        }
        var low = -0.99
        var high = 10.0
        let lowValue = netValue(low)
        guard lowValue.isFinite, lowValue * netValue(high) < 0 else { return nil }
        for _ in 0..<100 {
            let middle = (low + high) / 2
            if netValue(middle) * lowValue > 0 { low = middle } else { high = middle }
        }
        return (low + high) / 2
    }
}

extension InvestmentAnnualizedReturn {
    func profitText(currencyCode: String, hidden: Bool = false) -> String {
        let amount = abs(profit).masked(hidden, code: currencyCode)
        return "\(profit < 0 ? "Pérdida" : "Ganancia") de \(amount) desde el \(startDate.asSpanishShortDate())"
    }

    var noteText: String {
        isEstimate ? "Estimación: menos de un año de datos" : "Según la fecha de cada aportación"
    }
}
