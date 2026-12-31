//
//  MovementTypePickerSheet.swift
//  Finance
//
//  Created by OpenCode on 26/05/2026.
//

import SwiftUI

/// Selector dedicado para evitar `Menu` nativo en el tipo de movimiento.
struct MovementTypePickerSheet: View {
    @Environment(\.dismiss) private var dismiss

    @Binding var selection: MovementType

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(MovementType.allCases) { option in
                        Button {
                            selection = option
                            dismiss()
                        } label: {
                            HStack(spacing: 14) {
                                Image(systemName: option.icon)
                                    .font(.title3)
                                    .foregroundStyle(option.color)
                                    .frame(width: 30)
                                    .accessibilityHidden(true)

                                Text(option.displayName)
                                    .foregroundStyle(.primary)

                                Spacer(minLength: 8)

                                if selection == option {
                                    Image(systemName: "checkmark")
                                        .fontWeight(.semibold)
                                        .foregroundStyle(Color.financeAccent)
                                        .accessibilityHidden(true)
                                }
                            }
                            .padding(.vertical, 6)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityElement(children: .combine)
                        .accessibilityAddTraits(selection == option ? [.isButton, .isSelected] : .isButton)
                    }
                }
                .financeGlassFormSection()
            }
            .financeFormContainer()
            .navigationTitle("Tipo de movimiento")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    FinanceCancelButton { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
