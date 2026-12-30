//
//  AutomaticTransferSync.swift
//  Finance
//

import SwiftUI
import SwiftData

/// Vista invisible que anota las transferencias automáticas al abrir la app o al
/// cambiar una regla, y pregunta si alguna parece ya apuntada a mano.
struct AutomaticTransferSync: View {
    static let didChangeMovements = Notification.Name("AutomaticTransferSync.didChangeMovements")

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
    @State private var duplicates: [AutomaticTransferService.PossibleDuplicate] = []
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
            .task(id: trigger) { await registerDueTransfers() }
            .onChange(of: scenePhase) { _, newPhase in
                if newPhase == .active { refreshedAt = Date() }
            }
            .alert(
                "¿Es la misma transferencia?",
                isPresented: Binding(
                    get: { !isBlocked && !duplicates.isEmpty },
                    set: { _ in }
                ),
                presenting: duplicates.first
            ) { duplicate in
                Button("Sí, es la misma") {
                    resolve(duplicate) { try AutomaticTransferService.link(duplicate, in: modelContext) }
                }
                Button("No, anotar otra") {
                    resolve(duplicate) {
                        _ = try AutomaticTransferService.register(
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
                Text("«\(duplicate.rule.concept)» toca el \(duplicate.dueDate.asSpanishShortDate()) y ya hay una transferencia de \(duplicate.movement.amount.masked(hideBalances, code: currencyCode)) entre las mismas cuentas el \(duplicate.movement.occurredAt.asSpanishShortDate()).")
            }
            .alert(
                "No se pudo anotar la transferencia",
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

    private func registerDueTransfers() async {
        guard !isBlocked, rules.contains(where: \.registersAutomatically) else {
            duplicates = []
            return
        }
        // Deja que se cierre el formulario y que se compruebe si hay una copia más reciente.
        try? await Task.sleep(for: .milliseconds(900))
        guard !Task.isCancelled, !PersistenceOperationCoordinator.shared.isBusy else { return }

        do {
            let outcome = try AutomaticTransferService.registerDueTransfers(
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

    private func resolve(_ duplicate: AutomaticTransferService.PossibleDuplicate, action: () throws -> Void) {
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
