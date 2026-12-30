//
//  MovementCategoryPickerSheet.swift
//  Finance
//
//  Created by OpenCode on 23/05/2026.
//

import SwiftUI
import SwiftData

/// Selector de categoría en rejilla, presentado a pantalla completa (estilo flujo dedicado, no menú contextual).
struct MovementCategoryPickerSheet: View {
    /// Ventana para «Tus categorías»: solo movimientos desde hace N días (30 ≈ último mes; 14 ≈ dos semanas).
    private static let frequentCategoryLookbackDays = 30

    @Environment(\.dismiss) private var dismiss

    @Query(sort: [SortDescriptor(\MovementCategory.name)]) private var categories: [MovementCategory]
    @Query private var recentMovements: [Movement]

    @Binding var selection: MovementCategory?

    var onCreateCategory: () -> Void

    @State private var frozenFrequentCategories: [MovementCategory] = []
    @State private var frozenOtherCategories: [MovementCategory] = []
    @State private var hasFrozenLayout = false

    private let gridColumns = Array(repeating: GridItem(.flexible(), spacing: 12), count: 3)

    init(
        selection: Binding<MovementCategory?>,
        onCreateCategory: @escaping () -> Void
    ) {
        _selection = selection
        self.onCreateCategory = onCreateCategory

        let lookbackStart = Calendar.current.date(
            byAdding: .day,
            value: -Self.frequentCategoryLookbackDays,
            to: Date()
        ) ?? .distantPast

        _recentMovements = Query(filter: #Predicate<Movement> { movement in
            movement.occurredAt >= lookbackStart
        })
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: FinanceGlassTokens.Spacing.xLarge) {
                    frequentSection
                    if !frozenOtherCategories.isEmpty {
                        otherSection
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, FinanceGlassTokens.Spacing.small)
                .padding(.bottom, FinanceGlassTokens.Spacing.xLarge)
            }
            .financeGlassPageBackground()
            .navigationTitle("Categoría")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    FinanceCancelButton { dismiss() }
                }

                ToolbarItem(placement: .primaryAction) {
                    Button("Crear categoría", systemImage: "plus") {
                        dismiss()
                        DispatchQueue.main.async {
                            onCreateCategory()
                        }
                    }
                }
            }
        }
        .presentationDetents([.large])
        .onAppear(perform: freezeLayoutIfNeeded)
        .onChange(of: categories.count) { _, _ in
            freezeLayoutIfNeeded()
        }
    }

    /// Calcula y congela el orden de secciones una sola vez por presentación del sheet.
    private func freezeLayoutIfNeeded() {
        guard !hasFrozenLayout, !categories.isEmpty else { return }

        let usageCounts = usageCountByCategoryID(from: recentMovements)
        let initialSelection = selection

        frozenFrequentCategories = buildFrequentCategories(
            initialSelection: initialSelection,
            usageCounts: usageCounts
        )
        let frequentIDs = Set(frozenFrequentCategories.map(\.id))
        frozenOtherCategories = categories.filter { !frequentIDs.contains($0.id) }

        hasFrozenLayout = true
    }

    private func usageCountByCategoryID(from movements: [Movement]) -> [UUID: Int] {
        var counts: [UUID: Int] = [:]
        for movement in movements {
            guard let categoryID = movement.category?.id else { continue }
            counts[categoryID, default: 0] += 1
        }
        return counts
    }

    private func buildFrequentCategories(
        initialSelection: MovementCategory?,
        usageCounts: [UUID: Int]
    ) -> [MovementCategory] {
        var result: [MovementCategory] = []

        if let initialSelection {
            result.append(initialSelection)
        }

        let usedInLookback = categories
            .filter { usageCounts[$0.id, default: 0] > 0 }
            .sorted { lhs, rhs in
                let leftCount = usageCounts[lhs.id, default: 0]
                let rightCount = usageCounts[rhs.id, default: 0]
                if leftCount != rightCount {
                    return leftCount > rightCount
                }
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            }

        for category in usedInLookback where result.count < 8 {
            if !result.contains(where: { $0.id == category.id }) {
                result.append(category)
            }
        }

        return result
    }

    @ViewBuilder
    private var frequentSection: some View {
        if !frozenFrequentCategories.isEmpty {
            FinanceBlock("Las que más usas") {
                grid(frozenFrequentCategories)
            }
        }
    }

    private var otherSection: some View {
        FinanceBlock(frozenFrequentCategories.isEmpty ? "Categorías" : "Las demás") {
            grid(frozenOtherCategories)
        }
    }

    private func grid(_ categories: [MovementCategory]) -> some View {
        LazyVGrid(columns: gridColumns, spacing: 16) {
            ForEach(categories, id: \.id) { category in
                Button {
                    selection = category
                    dismiss()
                } label: {
                    MovementCategoryPickerGridCell(
                        title: category.name,
                        systemImage: category.iconName,
                        iconRaw: category.iconRaw,
                        tint: category.color,
                        isSelected: selection?.id == category.id
                    )
                }
                .buttonStyle(.plain)
                .accessibilityLabel(category.name)
                .accessibilityAddTraits(selection?.id == category.id ? .isSelected : [])
            }
        }
    }
}

private struct MovementCategoryPickerGridCell: View {
    let title: String
    let systemImage: String
    let iconRaw: String?
    let tint: Color
    let isSelected: Bool

    var body: some View {
        VStack(spacing: 8) {
            ZStack(alignment: .bottomTrailing) {
                Group {
                    if let emoji = CategoryIcon.emoji(from: iconRaw) {
                        Text(emoji)
                            .font(.system(size: 29))
                            .accessibilityHidden(true)
                    } else {
                        Image(systemName: systemImage)
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                }
                .frame(width: 52, height: 52)
                .background(tint, in: Circle())

                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                        .background(Circle().fill(Color.financeAccent))
                        .offset(x: 4, y: 4)
                }
            }

            Text(title)
                .font(.caption.weight(.medium))
                .foregroundStyle(.primary)
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
        }
        .padding(.vertical, 4)
    }
}
