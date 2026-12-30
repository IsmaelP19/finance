//
//  CategoryManagementView.swift
//  Finance
//
//  Created by OpenCode on 12/02/2026.
//

import SwiftUI
import SwiftData

/// Pantalla para gestionar categorías de movimientos.
struct CategoryManagementView: View {
    let onSelectCategoryMovements: (UUID) -> Void

    @Environment(\.modelContext) private var modelContext

    @Query(sort: [SortDescriptor(\MovementCategory.name)]) private var categories: [MovementCategory]

    @State private var editingCategory: MovementCategory?
    @State private var categoryPendingDeletion: MovementCategory?
    @State private var showingDeleteError = false
    @State private var deleteErrorMessage = ""
    @State private var showingCreateCategory = false

    var body: some View {
        Group {
            if categories.isEmpty {
                FinanceCenteredEmptyState(
                    "Sin categorías",
                    systemImage: "tag",
                    description: Text("Pulsa + para crear tu primera categoría")
                )
            } else {
                List {
                    Section {
                        ForEach(categories, id: \.id) { category in
                            categoryRow(category)
                        }
                    }
                    .financeGlassFormSection()
                }
                .financeFormContainer()
            }
        }
        .navigationTitle("Categorías")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Crear categoría", systemImage: "plus") {
                    showingCreateCategory = true
                }
            }
        }
        .sheet(item: $editingCategory) { (category: MovementCategory) in
            CategoryEditorSheet(category: category)
        }
        .sheet(isPresented: $showingCreateCategory) {
            CategoryEditorSheet()
        }
        .alert("No se pudo eliminar la categoría", isPresented: $showingDeleteError) {
            Button("Aceptar", role: .cancel) {}
        } message: {
            Text(deleteErrorMessage)
        }
    }

    private func categoryRow(_ category: MovementCategory) -> some View {
        Button {
            onSelectCategoryMovements(category.id)
        } label: {
            HStack(spacing: 12) {
                CategoryIconView(iconRaw: category.iconRaw, color: category.color, size: 38)

                VStack(alignment: .leading, spacing: 2) {
                    Text(category.name)
                        .foregroundStyle(.primary)
                    Text(movementCountText(for: category))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 8)

                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Abre sus movimientos")
        .swipeActions(edge: .leading, allowsFullSwipe: false) {
            editButton(category)
                .tint(.financeAccent)
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            deleteButton(category)
        }
        .contextMenu {
            editButton(category)
            deleteButton(category)
        }
        .confirmationDialog(
            "¿Eliminar «\(category.name)»?",
            isPresented: Binding(
                get: { categoryPendingDeletion?.id == category.id },
                set: { if !$0 { categoryPendingDeletion = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Eliminar", role: .destructive) {
                deleteCategory(category)
            }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text(deletionMessage(for: category))
        }
    }

    private func editButton(_ category: MovementCategory) -> some View {
        Button("Editar", systemImage: "pencil") {
            editingCategory = category
        }
    }

    private func deleteButton(_ category: MovementCategory) -> some View {
        // Sin rol destructivo: al deslizar, iOS quitaría la fila antes de confirmar.
        Button("Eliminar", systemImage: "trash") {
            categoryPendingDeletion = category
        }
        .tint(.red)
    }

    private func deletionMessage(for category: MovementCategory) -> String {
        let count = (category.movements ?? []).count
        guard count > 0 else { return "No tiene movimientos." }
        return count == 1
            ? "Su movimiento se conserva, pero se queda sin categoría y deja de contar en el presupuesto."
            : "Sus \(count) movimientos se conservan, pero se quedan sin categoría y dejan de contar en el presupuesto."
    }

    private func deleteCategory(_ category: MovementCategory) {
        do {
            try withAnimation {
                try CategoryDeletionService.delete(category, in: modelContext)
            }
        } catch {
            deleteErrorMessage = error.localizedDescription
            showingDeleteError = true
        }
    }

    private func movementCountText(for category: MovementCategory) -> String {
        let count = (category.movements ?? []).count
        return "\(count) \(count == 1 ? "movimiento" : "movimientos")"
    }
}

/// Formulario para crear o editar una categoría.
struct CategoryEditorSheet: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    @Query(sort: [SortDescriptor(\MovementCategory.name)]) private var categories: [MovementCategory]

    var category: MovementCategory?
    var onSaved: ((MovementCategory) -> Void)?

    init(category: MovementCategory? = nil, onSaved: ((MovementCategory) -> Void)? = nil) {
        self.category = category
        self.onSaved = onSaved
    }

    @State private var categoryName: String = ""
    @State private var selectedIcon: CategoryIcon = .tag
    @State private var selectedEmoji = ""
    @State private var usesEmoji = false
    @State private var selectedColor: CategoryColor = .blue
    @State private var showingValidationAlert = false
    @State private var validationMessage = ""
    @FocusState private var focusedField: FocusedField?

    private enum FocusedField: Hashable {
        case name
        case emoji
    }

    private var isEditing: Bool { category != nil }
    private var trimmedEmoji: String { selectedEmoji.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var previewIconRaw: String {
        usesEmoji && CategoryIcon.isValidEmoji(trimmedEmoji)
            ? CategoryIcon.emojiPrefix + trimmedEmoji
            : selectedIcon.rawValue
    }

    private let columns = [GridItem(.adaptive(minimum: 46, maximum: 56), spacing: 8)]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 12) {
                        if usesEmoji && !CategoryIcon.isValidEmoji(trimmedEmoji) {
                            Image(systemName: "questionmark")
                                .foregroundStyle(.secondary)
                                .frame(width: 38, height: 38)
                                .background(.quaternary, in: RoundedRectangle(cornerRadius: 9))
                                .accessibilityHidden(true)
                        } else {
                            CategoryIconView(iconRaw: previewIconRaw, color: selectedColor.color, size: 38)
                        }

                        TextField("Nombre de la categoría", text: $categoryName)
                            .textInputAutocapitalization(.words)
                            .focused($focusedField, equals: .name)
                            .submitLabel(.done)
                            .onSubmit { focusedField = nil }
                    }
                }
                .financeGlassFormSection()

                Section {
                    Picker("Tipo de icono", selection: $usesEmoji) {
                        Text("Símbolos").tag(false)
                        Text("Emoji").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .padding(.vertical, 4)

                    if usesEmoji {
                        HStack(spacing: 12) {
                            TextField("Un emoji, por ejemplo 🍜", text: $selectedEmoji)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .focused($focusedField, equals: .emoji)
                                .submitLabel(.done)
                                .onSubmit { focusedField = nil }
                                .accessibilityLabel("Emoji de la categoría")

                            if !selectedEmoji.isEmpty {
                                Button {
                                    selectedEmoji = ""
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Borrar emoji")
                            }
                        }

                        if !trimmedEmoji.isEmpty && !CategoryIcon.isValidEmoji(trimmedEmoji) {
                            Text("Escribe un solo emoji.")
                                .font(.caption)
                                .foregroundStyle(.red)
                        }
                    } else {
                        LazyVGrid(columns: columns, spacing: 8) {
                            ForEach(CategoryIcon.allCases) { icon in
                                SettingsIconOption(
                                    systemName: icon.systemName,
                                    label: icon.accessibilityName,
                                    tint: selectedColor.color,
                                    isSelected: selectedIcon == icon
                                ) {
                                    selectedIcon = icon
                                }
                            }
                        }
                    }
                } header: {
                    FinanceGlassSectionHeader(title: "Icono")
                }
                .financeGlassFormSection()

                Section {
                    LazyVGrid(columns: columns, spacing: 8) {
                        ForEach(CategoryColor.allCases) { color in
                            SettingsColorOption(
                                color: color.color,
                                label: color.accessibilityName,
                                isSelected: selectedColor == color
                            ) {
                                selectedColor = color
                            }
                        }
                    }
                } header: {
                    FinanceGlassSectionHeader(title: "Color")
                }
                .financeGlassFormSection()
            }
            .scrollDismissesKeyboard(.interactively)
            .financeFormContainer()
            .navigationTitle(isEditing ? "Editar categoría" : "Nueva categoría")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    FinanceCancelButton { dismiss() }
                }

                ToolbarItem(placement: .confirmationAction) {
                    FinanceConfirmButton(isEditing ? "Guardar categoría" : "Crear categoría") { saveCategory() }
                }

                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Listo") {
                        focusedField = nil
                    }
                }
            }
            .onAppear(perform: loadData)
            .alert("Revisa los datos", isPresented: $showingValidationAlert) {
                Button("Aceptar", role: .cancel) {}
            } message: {
                Text(validationMessage)
            }
        }
    }

    private func loadData() {
        guard let category else { return }
        categoryName = category.name
        selectedIcon = category.icon
        selectedEmoji = category.emoji ?? ""
        usesEmoji = category.emoji != nil
        selectedColor = category.categoryColor
    }

    private func saveCategory() {
        let trimmedName = categoryName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            validationMessage = "El nombre de la categoría es obligatorio."
            showingValidationAlert = true
            return
        }

        let duplicateExists = categories.contains { existing in
            guard let current = category else {
                return existing.name.localizedCaseInsensitiveCompare(trimmedName) == .orderedSame
            }

            return existing.id != current.id && existing.name.localizedCaseInsensitiveCompare(trimmedName) == .orderedSame
        }

        guard !duplicateExists else {
            validationMessage = "Ya existe una categoría con ese nombre."
            showingValidationAlert = true
            return
        }

        if usesEmoji && !CategoryIcon.isValidEmoji(trimmedEmoji) {
            validationMessage = "Escribe un único emoji para la categoría."
            showingValidationAlert = true
            return
        }

        if let category {
            category.name = trimmedName
            category.icon = selectedIcon
            if usesEmoji { category.emoji = trimmedEmoji }
            category.categoryColor = selectedColor
            onSaved?(category)
        } else {
            let newCategory = MovementCategory(name: trimmedName, icon: selectedIcon, color: selectedColor)
            if usesEmoji { newCategory.emoji = trimmedEmoji }
            modelContext.insert(newCategory)
            onSaved?(newCategory)
        }

        dismiss()
    }
}

private extension CategoryIcon {
    var accessibilityName: String {
        switch self {
        case .tag: return "etiqueta"
        case .cart: return "carrito"
        case .forkKnife: return "comida"
        case .car: return "coche"
        case .house: return "casa"
        case .bolt: return "rayo"
        case .tv: return "televisión"
        case .heart: return "corazón"
        case .cross: return "salud"
        case .gameController: return "videojuegos"
        case .gift: return "regalo"
        case .plane: return "avión"
        case .briefcase: return "trabajo"
        case .graduationCap: return "estudios"
        case .chartBar: return "gráfico"
        case .banknote: return "billetes"
        case .creditcard: return "tarjeta"
        case .wrench: return "herramientas"
        case .phone: return "teléfono"
        case .wifi: return "wifi"
        case .headphones: return "auriculares"
        case .desktopComputer: return "ordenador de sobremesa"
        case .laptopComputer: return "portátil"
        case .camera: return "cámara"
        case .book: return "libro"
        case .bag: return "bolsa"
        case .bicycle: return "bicicleta"
        case .bus: return "autobús"
        case .train: return "tren"
        case .fuelpump: return "combustible"
        case .pawprint: return "mascotas"
        case .leaf: return "hoja"
        case .cup: return "café"
        case .birthdayCake: return "tarta"
        case .musicNote: return "música"
        case .paintbrush: return "arte"
        case .scissors: return "tijeras"
        case .stethoscope: return "medicina"
        case .building: return "edificio"
        case .shippingbox: return "paquete"
        case .ticket: return "entrada"
        case .dumbbell: return "deporte"
        }
    }
}

private extension CategoryColor {
    var accessibilityName: String {
        switch self {
        case .red: return "rojo"
        case .orange: return "naranja"
        case .yellow: return "amarillo"
        case .green: return "verde"
        case .mint: return "menta"
        case .teal: return "verde azulado"
        case .cyan: return "cian"
        case .blue: return "azul"
        case .indigo: return "añil"
        case .pink: return "rosa"
        case .brown: return "marrón"
        case .gray: return "gris"
        case .purple: return "morado"
        case .magenta: return "magenta"
        case .rose: return "rosa oscuro"
        case .coral: return "coral"
        case .amber: return "ámbar"
        case .lime: return "lima"
        case .olive: return "oliva"
        case .forest: return "verde bosque"
        case .navy: return "azul marino"
        case .sky: return "azul cielo"
        case .slate: return "pizarra"
        case .plum: return "ciruela"
        }
    }
}
