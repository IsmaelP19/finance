//
//  LocalBackupRestoreView.swift
//  Finance
//

import SwiftUI

struct LocalBackupRestoreView: View {
    @Environment(\.dismiss) private var dismiss

    let backups: [LocalRepairBackupService.BackupInfo]
    let onRestore: (LocalRepairBackupService.BackupInfo) -> Void

    @State private var selectedBackup: LocalRepairBackupService.BackupInfo?

    var body: some View {
        NavigationStack {
            Group {
                if backups.isEmpty {
                    FinanceCenteredEmptyState(
                        "No hay copias locales",
                        systemImage: "externaldrive",
                        description: Text("Finance guardará una antes de la próxima reparación o restauración.")
                    )
                } else {
                    List {
                        Section {
                            ForEach(backups) { backup in
                                LocalBackupRow(backup: backup) {
                                    selectedBackup = backup
                                }
                            }
                        } header: {
                            FinanceGlassSectionHeader(title: "¿Qué copia quieres recuperar?")
                        }
                        .financeGlassFormSection()
                    }
                    .financeFormContainer()
                }
            }
            .navigationTitle("Copias locales")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    FinanceCloseButton { dismiss() }
                }
            }
            .confirmationDialog(
                "Restaurar copia de seguridad local",
                isPresented: Binding(
                    get: { selectedBackup != nil },
                    set: { isPresented in
                        if !isPresented {
                            selectedBackup = nil
                        }
                    }
                ),
                titleVisibility: .visible
            ) {
                Button("Cancelar", role: .cancel) {}
                Button("Restaurar y crear copia de seguridad", role: .destructive) {
                    guard let backup = selectedBackup else { return }
                    selectedBackup = nil
                    dismiss()
                    onRestore(backup)
                }
            } message: {
                if let selectedBackup {
                    Text("Se reemplazarán todos los datos actuales por la copia del \(selectedBackup.exportDate.formatted(date: .abbreviated, time: .shortened)). Antes se creará otra copia de seguridad local del estado actual.")
                }
            }
        }
    }
}

private struct LocalBackupRow: View {
    let backup: LocalRepairBackupService.BackupInfo
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            LabeledContent(
                backup.exportDate.formatted(date: .abbreviated, time: .shortened),
                value: ByteCountFormatter.string(fromByteCount: backup.fileSize, countStyle: .file)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Pide confirmación antes de restaurar esta copia")
    }
}
