//
//  AutomaticMovementSync.swift
//  Finance
//

import SwiftUI
import SwiftData

/// Vista invisible que anota los recurrentes automáticos al abrir la app o al
/// cambiar una regla, y pregunta si alguno parece ya apuntado.
struct AutomaticMovementSync: View {
    static let didChangeMovements = Notification.Name("AutomaticMovementSync.didChangeMovements")

    private struct Trigger: Equatable {
        let isBlocked: Bool
        let refreshedAt: Date
        let rules: [String]
    }

    /// Evita anotar encima de una copia que se está restaurando o de otro aviso abierto.
    let isBlocked: Bool

    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @Query private var rules: [RecurringMovement]
    @AppStorage(AppCurrency.storageKey) private var currencyCode = AppCurrency.fallbackCode
    @AppStorage(HideBalances.storageKey) private var hideBalances = false

    @State private var refreshedAt = Date()
    @State private var duplicates: [AutomaticMovementService.PossibleDuplicate] = []
    /// «Decidir después»: no se vuelve a preguntar hasta reabrir la app.
    @State private var postponedIDs: Set<String> = []
    @State private var errorMessage: String?

    private var trigger: Trigger {
        Trigger(
            isBlocked: isBlocked,
            refreshedAt: refreshedAt,
            rules: rules.filter(\.registersAutomatically)
                .map { "\($0.id)|\($0.updatedAt.timeIntervalSince1970)" }
                .sorted()
        )
    }

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
            .task(id: trigger) { await registerDueMovements() }
            .onChange(of: scenePhase) { _, newPhase in
                if newPhase == .active { refreshedAt = Date() }
            }
            .alert(
                "¿Es el mismo movimiento?",
                isPresented: Binding(
                    get: { !isBlocked && !duplicates.isEmpty },
                    set: { _ in }
                ),
                presenting: duplicates.first
            ) { duplicate in
                Button("Sí, es el mismo") {
                    resolve(duplicate) { try AutomaticMovementService.link(duplicate, in: modelContext) }
                }
                Button("No, anotar otro") {
                    resolve(duplicate) {
                        _ = try AutomaticMovementService.register(
                            rule: duplicate.rule, dueDate: duplicate.dueDate,
                            currencyCode: currencyCode, in: modelContext
                        )
                    }
                }
                Button("Decidir después", role: .cancel) {
                    postponedIDs.insert(duplicate.id)
                    duplicates.removeAll { $0.id == duplicate.id }
                }
            } message: { duplicate in
                Text(message(for: duplicate))
            }
            .alert(
                "No se pudo anotar el movimiento",
                isPresented: Binding(
                    get: { errorMessage != nil },
                    set: { if !$0 { errorMessage = nil } }
                )
            ) {
                Button("Aceptar", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
    }

    private func message(for duplicate: AutomaticMovementService.PossibleDuplicate) -> String {
        let movement = duplicate.movement
        let accounts = movement.type == .transfer ? "entre las mismas cuentas" : "en la misma cuenta"
        return "«\(duplicate.rule.concept)» toca el \(duplicate.dueDate.asSpanishShortDate()) y ya tienes «\(movement.concept)», de \(movement.amount.masked(hideBalances, code: currencyCode)), \(accounts) el \(movement.occurredAt.asSpanishShortDate())."
    }

    private func registerDueMovements() async {
        guard !isBlocked, rules.contains(where: \.registersAutomatically) else {
            duplicates = []
            return
        }
        // Deja que se cierre el formulario y que se compruebe si hay una copia más reciente.
        try? await Task.sleep(for: .milliseconds(900))
        guard !Task.isCancelled, !PersistenceOperationCoordinator.shared.isBusy else { return }

        do {
            let outcome = try AutomaticMovementService.registerDueMovements(
                currencyCode: currencyCode, in: modelContext
            )
            duplicates = outcome.possibleDuplicates.filter { !postponedIDs.contains($0.id) }
            if !outcome.registered.isEmpty {
                NotificationCenter.default.post(name: Self.didChangeMovements, object: nil)
            }
            if !outcome.failedConcepts.isEmpty {
                errorMessage = "Siguen pendientes en Movimientos: \(outcome.failedConcepts.joined(separator: ", "))."
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func resolve(_ duplicate: AutomaticMovementService.PossibleDuplicate, action: () throws -> Void) {
        do {
            try action()
            NotificationCenter.default.post(name: Self.didChangeMovements, object: nil)
        } catch {
            modelContext.rollback()
            postponedIDs.insert(duplicate.id)
            errorMessage = error.localizedDescription
        }
        duplicates.removeAll { $0.id == duplicate.id }
    }
}
