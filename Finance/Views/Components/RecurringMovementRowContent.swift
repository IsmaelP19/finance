import SwiftUI

/// Fila de un pago recurrente: icono de la categoría, concepto e importe; debajo,
/// cuenta, estado y fecha.
struct RecurringMovementRowContent: View {
    let rule: RecurringMovement
    let amountText: String
    var status: (title: String, color: Color)?
    var dateText: String?

    private var amountColor: Color {
        switch rule.type {
        case .expense: return .primary
        case .income: return .green
        case .transfer: return .secondary
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            icon

            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(rule.concept)
                        .font(.body)
                        .foregroundStyle(.primary)
                        .lineLimit(2)

                    Spacer(minLength: 8)

                    Text(amountText)
                        .font(.body.weight(.medium))
                        .monospacedDigit()
                        .foregroundStyle(amountColor)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .layoutPriority(1)
                }

                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(rule.accountsText)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    Spacer(minLength: 8)

                    if let status {
                        Text(status.title)
                            .fontWeight(.medium)
                            .foregroundStyle(status.color)
                            .fixedSize()
                    }
                    if let dateText {
                        Text(dateText)
                            .foregroundStyle(.secondary)
                            .fixedSize()
                    }
                }
                .font(.footnote)
            }
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var icon: some View {
        if let category = rule.category {
            CategoryIconView(iconRaw: category.iconRaw, color: category.color, size: 36)
        } else {
            Image(systemName: rule.type.icon)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
                .frame(width: 36, height: 36)
                .background(Color.secondary.opacity(0.15), in: RoundedRectangle(cornerRadius: 9))
                .accessibilityHidden(true)
        }
    }
}
