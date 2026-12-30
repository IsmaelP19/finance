//
//  FinanceComponents.swift
//  Finance
//

import SwiftUI

/// Bloque de una pantalla de lectura: título fuera y una sola tarjeta dentro.
struct FinanceBlock<Accessory: View, Content: View>: View {
    let title: String
    @ViewBuilder let accessory: Accessory
    @ViewBuilder let content: Content

    init(
        _ title: String,
        @ViewBuilder content: () -> Content,
        @ViewBuilder accessory: () -> Accessory
    ) {
        self.title = title
        self.accessory = accessory()
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .font(.title3.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 12)
                accessory
            }

            VStack(alignment: .leading, spacing: 12) {
                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .financeGlassCard()
        }
    }
}

extension FinanceBlock where Accessory == EmptyView {
    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.init(title, content: content) { EmptyView() }
    }
}

/// Fila de formulario que abre una vista de selección. Sustituye al `Menu` nativo,
/// cuya etiqueta se queda desincronizada al hacer scroll después de elegir.
struct FinanceSelectionRow<Icon: View>: View {
    let title: String
    let value: String?
    var detail: String?
    var placeholder = "Elegir"
    let action: () -> Void
    @ViewBuilder let icon: Icon

    init(
        _ title: String,
        value: String?,
        detail: String? = nil,
        placeholder: String = "Elegir",
        action: @escaping () -> Void,
        @ViewBuilder icon: () -> Icon
    ) {
        self.title = title
        self.value = value
        self.detail = detail
        self.placeholder = placeholder
        self.action = action
        self.icon = icon()
    }

    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text(title)
                    .foregroundStyle(.primary)

                Spacer(minLength: 12)

                if value != nil { icon }

                VStack(alignment: .trailing, spacing: 1) {
                    Text(value ?? placeholder)
                        .foregroundStyle(value == nil ? Color.financeAccent : Color.secondary)
                        .lineLimit(1)
                    if let detail, !detail.isEmpty {
                        Text(detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                if isEnabled {
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue([value ?? "Sin elegir", detail].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(.isButton)
    }
}

extension FinanceSelectionRow where Icon == EmptyView {
    init(
        _ title: String,
        value: String?,
        detail: String? = nil,
        placeholder: String = "Elegir",
        action: @escaping () -> Void
    ) {
        self.init(title, value: value, detail: detail, placeholder: placeholder, action: action) { EmptyView() }
    }
}

/// Fila «etiqueta … valor» para tarjetas de lectura.
struct FinanceValueRow: View {
    let title: String
    let value: String
    var detail: String?
    var valueColor: Color = .primary

    init(_ title: String, value: String, detail: String? = nil, valueColor: Color = .primary) {
        self.title = title
        self.value = value
        self.detail = detail
        self.valueColor = valueColor
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(title)
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 2) {
                Text(value)
                    .fontWeight(.medium)
                    .monospacedDigit()
                    .foregroundStyle(valueColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                if let detail {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.trailing)
                }
            }
        }
        .font(.subheadline)
        .accessibilityElement(children: .combine)
    }
}

/// Aviso en una sola fila: qué pasa y a dónde lleva.
struct FinanceNoticeRow: View {
    let text: String
    var detail: String?
    let systemImage: String
    var tint: Color = .financeAccent
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: systemImage)
                    .font(.body.weight(.medium))
                    .foregroundStyle(tint)
                    .frame(minWidth: 28)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text(text)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                    if let detail {
                        Text(detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .multilineTextAlignment(.leading)

                Spacer(minLength: 8)

                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}

/// Agrupa avisos en una sola tarjeta. Si no hay ninguno, no ocupa sitio.
struct FinanceNoticeGroup<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        Group(subviews: content) { notices in
            if !notices.isEmpty {
                VStack(spacing: 8) {
                    ForEach(notices) { notice in
                        if notice.id != notices.first?.id {
                            Divider()
                                .padding(.leading, 40)
                        }
                        notice
                    }
                }
                .financeGlassCard()
            }
        }
    }
}

/// ✕ para descartar un formulario o cerrar una selección.
struct FinanceCancelButton: View {
    let action: () -> Void

    init(_ action: @escaping () -> Void) { self.action = action }

    var body: some View {
        Button(role: .cancel, action: action)
            .accessibilityLabel("Cancelar")
    }
}

/// ✕ para cerrar una pantalla de consulta.
struct FinanceCloseButton: View {
    let action: () -> Void

    init(_ action: @escaping () -> Void) { self.action = action }

    var body: some View {
        Button(role: .close, action: action)
            .accessibilityLabel("Cerrar")
    }
}

/// ✓ para guardar. `label` dice qué se guarda a quien usa VoiceOver.
struct FinanceConfirmButton: View {
    var label = "Guardar"
    let action: () -> Void

    init(_ label: String = "Guardar", action: @escaping () -> Void) {
        self.label = label
        self.action = action
    }

    var body: some View {
        Button(role: .confirm, action: action)
            .accessibilityLabel(label)
    }
}
