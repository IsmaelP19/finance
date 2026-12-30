import SwiftUI

/// Filas con lo recurrente del mes visible, para una sección de lista.
struct RecurringMonthlySummaryCard: View {
    let expenseTotal: Decimal
    let incomeTotal: Decimal
    let expenseCount: Int
    let currencyCode: String
    let hideBalances: Bool

    var body: some View {
        if expenseCount > 0 {
            FinanceValueRow(
                "Gastos recurrentes",
                value: expenseTotal.masked(hideBalances, code: currencyCode),
                detail: expenseCount == 1 ? "1 pago" : "\(expenseCount) pagos"
            )
        }
        if incomeTotal > 0 {
            FinanceValueRow(
                "Ingresos recurrentes",
                value: incomeTotal.masked(hideBalances, code: currencyCode)
            )
        }
    }
}
