//
//  SettingsDataView.swift
//  Finance
//

import SwiftUI
import SwiftData
import UniformTypeIdentifiers

/// Copias de seguridad, importación y borrado. Los importadores, alertas y tareas
/// viven aquí para que sigan en pantalla mientras se usan.
struct SettingsDataView: View {
    /// La hoja recibe su contenido con `item`. Con `isPresented` y el dato aparte, la primera vez
    /// se abría con el valor antiguo: «No hay copias locales» aunque las hubiera.
    private struct SheetContent<Value>: Identifiable {
        let id = UUID()
        let value: Value
    }

    @Environment(\.modelContext) private var modelContext
    @ObservedObject private var persistenceCoordinator = PersistenceOperationCoordinator.shared
    @AppStorage(AppCurrency.storageKey) private var appCurrencyCode = AppCurrency.fallbackCode
    @AppStorage(AutoBackupService.enabledStorageKey) private var autoBackupEnabled = false
    @AppStorage(AutoBackupService.hourStorageKey) private var autoBackupHour = 0
    @AppStorage(AutoBackupService.minuteStorageKey) private var autoBackupMinute = 0

    @State private var showingImportPicker = false
    @State private var showingSyncFolderPicker = false
    @State private var showingImportModeDialog = false
    @State private var showingSyncImportConfirmation = false
    @State private var localBackups: SheetContent<[LocalRepairBackupService.BackupInfo]>?
    @State private var pendingImportURL: URL?
    @State private var showingDeleteAllConfirmation = false
    @State private var showingHistoricalRepairConfirmation = false
    @State private var syncFolderName: String?
    @State private var historicalMovementCount = 0
    @State private var deleteCounts: DataExportService.ImportCounts?
    @State private var exportedFile: SheetContent<URL>?
    @State private var operationTask: Task<Void, Never>?
    @State private var showingAlert = false
    @State private var alertTitle = ""
    @State private var alertMessage = ""

    var body: some View {
        Form {
            saveSection
            recoverSection
            autoBackupSection
            repairSection
            deleteSection
        }
        .financeFormContainer()
        .disabled(persistenceCoordinator.isBusy)
        .navigationTitle("Copias y datos")
        .navigationBarTitleDisplayMode(.inline)
        // Salir de la pantalla cancela la operación en curso.
        .navigationBarBackButtonHidden(persistenceCoordinator.isBusy)
        .toolbar {
            if persistenceCoordinator.isBusy {
                ToolbarItem(placement: .topBarTrailing) {
                    ProgressView()
                        .accessibilityLabel("Operación en curso")
                }
            }
        }
        .sheet(item: $exportedFile) { file in
            ShareSheet(activityItems: [file.value])
        }
        .sheet(item: $localBackups) { list in
            LocalBackupRestoreView(backups: list.value) { backup in
                restoreLocalBackup(backup)
            }
        }
        .alert("Eliminar todos los datos", isPresented: $showingDeleteAllConfirmation) {
            Button("Cancelar", role: .cancel) {}
            Button("Eliminar", role: .destructive) {
                deleteAllData(showSuccessAlert: true)
            }
        } message: {
            Text(deleteConfirmationMessage)
        }
        .alert(alertTitle, isPresented: $showingAlert) {
            Button("Aceptar", role: .cancel) {}
        } message: {
            Text(alertMessage)
        }
        .onAppear {
            syncFolderName = ManualSyncService.isConfigured ? ManualSyncService.syncFolderDisplayName() : nil
        }
        .onChange(of: autoBackupEnabled) { _, _ in
            updateAutoBackupSchedule()
        }
        .onChange(of: autoBackupHour) { _, _ in
            updateAutoBackupSchedule()
        }
        .onChange(of: autoBackupMinute) { _, _ in
            updateAutoBackupSchedule()
        }
        .onDisappear {
            operationTask?.cancel()
        }
    }

    // MARK: - Secciones

    private var saveSection: some View {
        Section {
            FinanceSelectionRow("Carpeta", value: syncFolderName) {
                showingSyncFolderPicker = true
            }
            .fileImporter(
                isPresented: $showingSyncFolderPicker,
                allowedContentTypes: [.folder],
                allowsMultipleSelection: false
            ) { result in
                handleSyncFolderSelection(result: result)
            }

            Button("Guardar en la carpeta", action: exportToICloudDrive)
                .disabled(syncFolderName == nil)

            Button("Exportar un archivo", action: exportData)
        } header: {
            FinanceGlassSectionHeader(title: "Guardar una copia")
        } footer: {
            if syncFolderName == nil {
                Text("Elige una carpeta de iCloud Drive para guardar ahí las copias.")
            }
        }
        .financeGlassFormSection()
    }

    private var recoverSection: some View {
        Section {
            Button("Última copia de la carpeta") {
                showingSyncImportConfirmation = true
            }
            .disabled(syncFolderName == nil)
            .confirmationDialog(
                "Importar desde iCloud Drive",
                isPresented: $showingSyncImportConfirmation,
                titleVisibility: .visible
            ) {
                Button("Cancelar", role: .cancel) {}
                Button("Importar y reemplazar", role: .destructive) {
                    importLatestFromICloudDriveReplacingData()
                }
            } message: {
                Text("Se importará la última copia disponible en iCloud Drive y se reemplazarán todos los datos actuales.")
            }

            Button("Importar un archivo") {
                showingImportPicker = true
            }
            .fileImporter(
                isPresented: $showingImportPicker,
                allowedContentTypes: [.json],
                allowsMultipleSelection: false
            ) { result in
                handleImportSelection(result: result)
            }
            .confirmationDialog(
                "Importar datos",
                isPresented: $showingImportModeDialog,
                titleVisibility: .visible
            ) {
                Button("Mantener datos actuales") {
                    importFromPendingURL(replaceExistingData: false)
                }

                Button("Reemplazar datos actuales", role: .destructive) {
                    importFromPendingURL(replaceExistingData: true)
                }

                Button("Cancelar", role: .cancel) {
                    pendingImportURL = nil
                }
            } message: {
                Text("Puedes importar sumando los datos al estado actual o reemplazarlos completamente.")
            }

            Button("Copias locales de este iPhone", action: showLocalBackups)
        } header: {
            FinanceGlassSectionHeader(title: "Recuperar una copia")
        }
        .financeGlassFormSection()
    }

    private var autoBackupSection: some View {
        Section {
            Toggle("Copia diaria", isOn: $autoBackupEnabled)

            if autoBackupEnabled {
                SettingsTimePicker(hour: $autoBackupHour, minute: $autoBackupMinute)
            }
        } header: {
            FinanceGlassSectionHeader(title: "Copia automática")
        } footer: {
            if autoBackupEnabled {
                if syncFolderName == nil {
                    Text("No se hará ninguna copia hasta que elijas una carpeta.")
                        .foregroundStyle(.orange)
                } else {
                    Text("iOS puede retrasarla, sobre todo si la app está cerrada.")
                }
            }
        }
        .financeGlassFormSection()
    }

    private var repairSection: some View {
        Section {
            Button("Reparar saldos históricos", action: prepareHistoricalRepairConfirmation)
            .confirmationDialog(
                "Reparar saldos históricos",
                isPresented: $showingHistoricalRepairConfirmation,
                titleVisibility: .visible
            ) {
                Button("Cancelar", role: .cancel) {}
                Button("Reparar y crear copia de seguridad", role: .destructive) {
                    repairHistoricalBalances()
                }
            } message: {
                Text("Se creará una copia de seguridad local antes de revisar y recalcular los saldos de \(historicalMovementCount) \(historicalMovementCount == 1 ? "movimiento" : "movimientos").")
            }
        } footer: {
            Text("Úsalo si algún saldo no cuadra con sus movimientos.")
        }
        .financeGlassFormSection()
    }

    private var deleteSection: some View {
        Section {
            Button("Eliminar todos los datos", role: .destructive, action: prepareDeleteAllConfirmation)
                .foregroundStyle(.red)
        }
        .financeGlassFormSection()
    }

    // MARK: - Operaciones

    private func startPersistenceOperation(
        _ operation: PersistenceOperationCoordinator.Operation,
        action: @escaping @MainActor () async -> Void
    ) {
        guard persistenceCoordinator.begin(operation) else { return }

        operationTask?.cancel()
        operationTask = Task { @MainActor in
            defer { persistenceCoordinator.finish(operation) }
            await action()
        }
    }

    private func exportData() {
        startPersistenceOperation(.export) { @MainActor in
            do {
                let snapshot = try DataExportService.fetchSnapshot(in: modelContext)
                let url = try await DataExportService.exportDataAsync(snapshot: snapshot)
                guard !Task.isCancelled else { return }
                exportedFile = SheetContent(value: url)
            } catch {
                if !Task.isCancelled {
                    showError("Error al exportar: \(error.localizedDescription)")
                }
            }
        }
    }

    private func handleImportSelection(result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            pendingImportURL = url
            showingImportModeDialog = true
        case .failure(let error):
            showError("Error al seleccionar archivo: \(error.localizedDescription)")
        }
    }

    private func importFromPendingURL(replaceExistingData: Bool) {
        guard let url = pendingImportURL else { return }
        pendingImportURL = nil

        startPersistenceOperation(replaceExistingData ? .restore : .importData) { @MainActor in
            guard url.startAccessingSecurityScopedResource() else {
                showError("No se pudo acceder al archivo seleccionado.")
                return
            }
            defer { url.stopAccessingSecurityScopedResource() }

            do {
                let importResult = try await DataExportService.importDataAsync(from: url)
                guard !Task.isCancelled else { return }

                if replaceExistingData {
                    let snapshot = try DataExportService.fetchSnapshot(in: modelContext)
                    let revision = await DataExportService.revisionAsync(of: snapshot)
                    // Sin carpeta de iCloud, la copia previa se queda en este iPhone.
                    if ManualSyncService.isConfigured {
                        try await ManualSyncService.createVerifiedPreRestoreBackupAsync(snapshot: snapshot)
                    } else {
                        _ = try await createLocalPreRestoreBackupAsync(snapshot: snapshot)
                    }
                    guard !Task.isCancelled else { return }
                    guard try await DataExportService.revisionAsync(in: modelContext) == revision else {
                        throw PersistenceOperationError.localChangesDetected
                    }
                }

                let report = try DataExportService.importData(
                    importResult,
                    into: modelContext,
                    mode: replaceExistingData ? .replace : .merge,
                    currencyCode: appCurrencyCode
                )

                alertTitle = report.alertTitle
                alertMessage = report.summary
                showingAlert = true
            } catch {
                if !Task.isCancelled {
                    showError("Error al importar: \(error.localizedDescription)")
                }
            }
        }
    }

    private func repairHistoricalBalances() {
        startPersistenceOperation(.repair) { @MainActor in
            guard !Task.isCancelled else { return }
            var repairDidMutateContext = false
            do {
                let snapshot = try DataExportService.fetchSnapshot(in: modelContext)
                let revision = await DataExportService.revisionAsync(of: snapshot)
                _ = try await createLocalPreRestoreBackupAsync(snapshot: snapshot)
                guard !Task.isCancelled else { return }
                guard try await DataExportService.revisionAsync(in: modelContext) == revision else {
                    throw PersistenceOperationError.localChangesDetected
                }
                repairDidMutateContext = true
                let report = try MovementBalanceService.repair(in: modelContext)

                alertTitle = report.accountsChanged == 0 && report.movementsChanged == 0
                    ? "Saldos históricos verificados"
                    : "Saldos históricos reparados"
                alertMessage = "Cuentas: \(report.accountsChecked) revisadas, \(report.accountsChanged) corregidas. Movimientos: \(report.movementsChecked) revisados, \(report.movementsChanged) corregidos. Antes se guardó una copia local."
                showingAlert = true
            } catch {
                if !Task.isCancelled {
                    if repairDidMutateContext {
                        modelContext.rollback()
                    }
                    showError("No se pudieron reparar los saldos históricos: \(error.localizedDescription)")
                }
            }
        }
    }

    private func showLocalBackups() {
        do {
            localBackups = SheetContent(value: try LocalRepairBackupService.availableBackups())
        } catch {
            showError("No se pudieron cargar las copias de seguridad locales: \(error.localizedDescription)")
        }
    }

    /// Crea el backup previo de una restauración local sin bloquear MainActor.
    /// Solo se captura el snapshot en MainActor; la conversión JSON, copia,
    /// validación y poda trabajan con valores Sendable y filesystem.
    private func createLocalPreRestoreBackupAsync(
        snapshot: DataExportService.DataSnapshot
    ) async throws -> URL {
        let tempURL = try await DataExportService.exportDataAsync(snapshot: snapshot)
        let task = Task.detached(priority: .utility) {
            try Task.checkCancellation()
            defer { try? FileManager.default.removeItem(at: tempURL) }

            let applicationSupportURL = try FileManager.default.url(
                for: .applicationSupportDirectory,
                in: .userDomainMask,
                appropriateFor: nil,
                create: true
            )
            let directoryURL = applicationSupportURL.appendingPathComponent("PreRepairBackups", isDirectory: true)
            try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)

            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(secondsFromGMT: 0)
            formatter.dateFormat = "yyyyMMdd_HHmmss_SSS"
            let fileName = "Finance_pre_repair_\(formatter.string(from: Date())).json"
            let destinationURL = directoryURL.appendingPathComponent(fileName)

            if FileManager.default.fileExists(atPath: destinationURL.path) {
                try FileManager.default.removeItem(at: destinationURL)
            }
            try FileManager.default.copyItem(at: tempURL, to: destinationURL)

            guard FileManager.default.fileExists(atPath: destinationURL.path),
                  DataExportService.readExportDate(from: destinationURL) != nil else {
                throw PersistenceOperationError.localBackupUnavailable
            }

            do {
                try DataExportService.validateExportFile(from: destinationURL)
            } catch {
                throw PersistenceOperationError.localBackupUnavailable
            }

            let backupURLs = try FileManager.default.contentsOfDirectory(
                at: directoryURL,
                includingPropertiesForKeys: [.contentModificationDateKey],
                options: [.skipsHiddenFiles]
            )
            .filter {
                $0.lastPathComponent.hasPrefix("Finance_pre_repair_")
                    && $0.pathExtension.lowercased() == "json"
            }
            .sorted {
                let lhsDate = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? nil
                let rhsDate = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? nil
                return (lhsDate ?? .distantPast) > (rhsDate ?? .distantPast)
            }

            for backupURL in backupURLs.dropFirst(2) {
                try? FileManager.default.removeItem(at: backupURL)
            }

            return destinationURL
        }
        return try await withTaskCancellationHandler(operation: {
            try await task.value
        }, onCancel: {
            task.cancel()
        })
    }

    private func restoreLocalBackup(_ backup: LocalRepairBackupService.BackupInfo) {
        localBackups = nil
        startPersistenceOperation(.restore) { @MainActor in
            do {
                let importResult = try await DataExportService.importDataAsync(from: backup.url)
                guard !Task.isCancelled else { return }

                let snapshot = try DataExportService.fetchSnapshot(in: modelContext)
                let revision = await DataExportService.revisionAsync(of: snapshot)
                _ = try await createLocalPreRestoreBackupAsync(snapshot: snapshot)

                guard !Task.isCancelled,
                      try await DataExportService.revisionAsync(in: modelContext) == revision else {
                    throw PersistenceOperationError.localChangesDetected
                }

                _ = try DataExportService.importData(
                    importResult,
                    into: modelContext,
                    mode: .replace,
                    currencyCode: appCurrencyCode
                )

                alertTitle = "Copia de seguridad restaurada"
                let repairedReferencesMessage = importResult.repairedReferences > 0
                    ? " Se repararon \(importResult.repairedReferences) referencias opcionales inválidas."
                    : ""
                alertMessage = "Se restauró la copia del \(backup.exportDate.formatted(date: .abbreviated, time: .shortened)).\(repairedReferencesMessage) Lo que tenías antes está en Copias locales."
                showingAlert = true
            } catch {
                if !Task.isCancelled {
                    showError("No se pudo restaurar la copia de seguridad local: \(error.localizedDescription)")
                }
            }
        }
    }

    private func deleteAllData(showSuccessAlert: Bool) {
        startPersistenceOperation(.delete) { @MainActor in
            guard !Task.isCancelled else { return }
            CrashReportService.shared.recordBreadcrumb("SettingsView.deleteAllData")

            guard let snapshot = try? DataExportService.fetchSnapshot(in: modelContext) else {
                showError("Error al cargar los datos para eliminar.")
                return
            }
            guard !Task.isCancelled else { return }

            withAnimation {
                for movement in snapshot.movements {
                    modelContext.delete(movement)
                }

                for investmentSnapshot in snapshot.investmentSnapshots {
                    modelContext.delete(investmentSnapshot)
                }

                for recurring in snapshot.recurringMovements {
                    modelContext.delete(recurring)
                }

                for budget in snapshot.budgets {
                    modelContext.delete(budget)
                }

                for debt in snapshot.debts {
                    modelContext.delete(debt)
                }

                for category in snapshot.categories {
                    modelContext.delete(category)
                }

                for account in snapshot.accounts {
                    modelContext.delete(account)
                }

                for bank in snapshot.banks {
                    modelContext.delete(bank)
                }
            }

            do {
                try modelContext.save()
            } catch {
                modelContext.rollback()
                showError("Error al eliminar los datos: \(error.localizedDescription)")
                return
            }

            guard showSuccessAlert else { return }
            alertTitle = "Datos eliminados"
            alertMessage = "Se eliminaron todos los datos de la aplicación."
            showingAlert = true
        }
    }

    private func prepareHistoricalRepairConfirmation() {
        do {
            historicalMovementCount = try DataExportService.fetchMovementCount(in: modelContext)
            showingHistoricalRepairConfirmation = true
        } catch {
            showError("No se pudo contar los movimientos: \(error.localizedDescription)")
        }
    }

    private func prepareDeleteAllConfirmation() {
        do {
            let snapshot = try DataExportService.fetchSnapshot(in: modelContext)
            deleteCounts = DataExportService.ImportCounts(
                banks: snapshot.banks.count,
                accounts: snapshot.accounts.count,
                categories: snapshot.categories.count,
                movements: snapshot.movements.count,
                investmentSnapshots: snapshot.investmentSnapshots.count,
                recurringMovements: snapshot.recurringMovements.count,
                budgets: snapshot.budgets.count,
                budgetItems: snapshot.budgets.flatMap(\.items).count,
                debts: snapshot.debts.count
            )
            showingDeleteAllConfirmation = true
        } catch {
            showError("No se pudieron cargar los datos: \(error.localizedDescription)")
        }
    }

    private var deleteConfirmationMessage: String {
        "Se eliminarán estos datos: bancos (\(deleteCounts?.banks ?? 0)), cuentas (\(deleteCounts?.accounts ?? 0)), categorías (\(deleteCounts?.categories ?? 0)), movimientos (\(deleteCounts?.movements ?? 0)), registros de inversión (\(deleteCounts?.investmentSnapshots ?? 0)), recurrencias (\(deleteCounts?.recurringMovements ?? 0)), presupuestos (\(deleteCounts?.budgets ?? 0)) y deudas (\(deleteCounts?.debts ?? 0)). Esta acción no se puede deshacer."
    }

    private func showError(_ message: String) {
        alertTitle = "Error"
        alertMessage = message
        showingAlert = true
    }

    private func handleSyncFolderSelection(result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            let didAccess = url.startAccessingSecurityScopedResource()
            defer {
                if didAccess {
                    url.stopAccessingSecurityScopedResource()
                }
            }

            guard didAccess else {
                showError("No se pudo acceder a la carpeta seleccionada.")
                return
            }

            do {
                try ManualSyncService.setSyncDirectory(url)
                syncFolderName = url.lastPathComponent
                updateAutoBackupSchedule()
                alertTitle = "Carpeta configurada"
                alertMessage = "Se guardarán copias de seguridad en \(url.lastPathComponent)."
                showingAlert = true
            } catch {
                showError("No se pudo guardar la carpeta: \(error.localizedDescription)")
            }
        case .failure(let error):
            showError("Error al seleccionar carpeta: \(error.localizedDescription)")
        }
    }

    private func exportToICloudDrive() {
        startPersistenceOperation(.export) { @MainActor in
            do {
                let snapshot = try DataExportService.fetchSnapshot(in: modelContext)
                let backup = try await ManualSyncService.exportToSyncDirectoryAsync(snapshot: snapshot)
                guard !Task.isCancelled else { return }

                let formatter = DateFormatter()
                formatter.dateStyle = .short
                formatter.timeStyle = .short

                alertTitle = "Copia de seguridad exportada"
                alertMessage = "Se guardó \(backup.url.lastPathComponent) en iCloud Drive (\(formatter.string(from: backup.exportDate)))."
                showingAlert = true
            } catch {
                if !Task.isCancelled {
                    showError("Error al exportar a iCloud Drive: \(error.localizedDescription)")
                }
            }
        }
    }

    private func importLatestFromICloudDriveReplacingData() {
        startPersistenceOperation(.restore) { @MainActor in
            do {
                let (importResult, exportDate, revision) = try await ManualSyncService.prepareLatestBackupForRestoreAsync(
                    snapshotProvider: {
                        try DataExportService.fetchSnapshot(in: modelContext)
                    }
                )
                try Task.checkCancellation()
                guard try await DataExportService.revisionAsync(in: modelContext) == revision else {
                    throw PersistenceOperationError.localChangesDetected
                }
                _ = try DataExportService.importData(
                    importResult,
                    into: modelContext,
                    mode: .replace,
                    currencyCode: appCurrencyCode
                )

                ManualSyncService.markImported(exportDate: exportDate)

                let formatter = DateFormatter()
                formatter.dateStyle = .short
                formatter.timeStyle = .short

                alertTitle = "Importación completada"
                alertMessage = "Se importó la copia de iCloud Drive del \(formatter.string(from: exportDate))."
                showingAlert = true
            } catch {
                if !Task.isCancelled {
                    showError("Error al importar desde iCloud Drive: \(error.localizedDescription)")
                }
            }
        }
    }

    private func updateAutoBackupSchedule() {
        AutoBackupService.refreshBackgroundSchedule(
            enabled: autoBackupEnabled,
            hour: autoBackupHour,
            minute: autoBackupMinute
        )
    }
}
