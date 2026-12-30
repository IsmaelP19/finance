//
//  RecurringOccurrenceConfirmationSheet.swift
//  Finance
//

import SwiftUI

/// Editor específico para cambiar el importe de una ocurrencia pendiente.
struct RecurringOccurrenceAmountEditor: View {
    @Environment(\.dismiss) private var dismiss
    @FocusState private var isAmountFocused: Bool

    let concept: String
    let scheduledDate: Date
    let suggestedAmount: Decimal
    let currencyCode: String
    let onSave: (Decimal, Bool) throws -> Void

    @State private var amountText: String
    @State private var amountExpression = ""
    @State private var applyToFuture = false
    @State private var errorMessage: String?

    init(
        concept: String,
        scheduledDate: Date,
        suggestedAmount: Decimal,
        currencyCode: String,
        onSave: @escaping (Decimal, Bool) throws -> Void
    ) {
        self.concept = concept
        self.scheduledDate = scheduledDate
        self.suggestedAmount = suggestedAmount
        self.currencyCode = currencyCode
        self.onSave = onSave
        _amountText = State(initialValue: suggestedAmount.asEditableAmount())
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Importe") {
                        HStack(spacing: 4) {
                            AmountCalculatorInlineAmountField(
                                displayAmount: $amountText,
                                expression: $amountExpression,
                                errorMessage: $errorMessage,
                                placeholder: "0,00",
                                font: .title3.weight(.bold),
                                tint: .financeAccent,
                                focus: $isAmountFocused,
                                focusesOnAppear: true,
                                onDone: { isAmountFocused = false }
                            )

                            CurrencySymbolLabel(code: currencyCode, companion: .inline)
                        }
                    }

                    FinanceValueRow("Fecha prevista", value: scheduledDate.asSpanishShortDate())

                    Toggle("Cambiar también los siguientes", isOn: $applyToFuture)
                } header: {
                    FinanceGlassSectionHeader(title: concept)
                } footer: {
                    Text("Al guardar, queda confirmado con este importe.")
                }
                .financeGlassFormSection()
            }
            .financeFormContainer()
            .navigationTitle("Editar importe")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    FinanceCancelButton { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    FinanceConfirmButton("Confirmar con este importe") { save() }
                }
            }
            .onChange(of: amountText) { _, _ in errorMessage = nil }
            .onChange(of: amountExpression) { _, _ in errorMessage = nil }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
    }

    private func save() {
        let amount: Decimal?
        if AmountExpressionEvaluator.containsExpression(amountExpression) {
            amount = try? AmountExpressionEvaluator.evaluate(amountExpression).get()
        } else {
            amount = EditableAmount.parse(amountText)
        }

        guard let amount, amount > 0 else {
            errorMessage = "Introduce un importe válido mayor que cero."
            isAmountFocused = true
            return
        }

        do {
            try onSave(amount, applyToFuture)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription.isEmpty
                ? "No se pudo guardar el importe. Inténtalo de nuevo."
                : error.localizedDescription
        }
    }
}
