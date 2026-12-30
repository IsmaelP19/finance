//
//  SettingsAppearancePickers.swift
//  Finance
//

import SwiftUI

/// Icono seleccionable en los formularios de banco y categoría.
struct SettingsIconOption: View {
    let systemName: String
    let label: String
    let tint: Color
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.title3)
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity, minHeight: 46)
                .background(isSelected ? tint.opacity(0.18) : .clear, in: RoundedRectangle(cornerRadius: 12))
                .overlay {
                    if isSelected {
                        RoundedRectangle(cornerRadius: 12)
                            .strokeBorder(Color.primary, lineWidth: 2)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Símbolo: \(label)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Color seleccionable en los formularios de banco y categoría.
struct SettingsColorOption: View {
    let color: Color
    let label: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Circle()
                .fill(color)
                .overlay { Circle().strokeBorder(Color.primary.opacity(0.15)) }
                .frame(width: 34, height: 34)
                .overlay {
                    if isSelected {
                        Image(systemName: "checkmark")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 25, height: 25)
                            .background(Color.black.opacity(0.45), in: Circle())
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 46)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Color \(label)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
