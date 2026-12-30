//
//  ReceiptScanFlowView.swift
//  Finance
//

import SwiftUI
import UIKit

/// Estado visual del flujo captura → OCR → revisión.
/// La operación OCR se inyecta para mantener este archivo libre de persistencia y
/// permitir que ReceiptOCRService conecte su API real cuando esté disponible.
struct ReceiptScanFlowView: View {
    enum Phase: Equatable {
        case ready
        case processing
        case review
        case error(String)
    }

    let recognize: ([UIImage]) async throws -> ReceiptScanDraft
    let onComplete: (ReceiptScanDraft) -> Void
    let onManualEntry: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var phase: Phase = .ready
    @State private var scannedPageCount = 0
    @State private var draft: ReceiptScanDraft?
    @State private var showingScanner = false
    @State private var recognitionTask: Task<Void, Never>?

    init(
        recognize: @escaping ([UIImage]) async throws -> ReceiptScanDraft,
        onComplete: @escaping (ReceiptScanDraft) -> Void,
        onManualEntry: @escaping () -> Void = {}
    ) {
        self.recognize = recognize
        self.onComplete = onComplete
        self.onManualEntry = onManualEntry
    }

    var body: some View {
        NavigationStack {
            Group {
                switch phase {
                case .ready:
                    readyContent
                case .processing:
                    processingContent
                case .review:
                    reviewContent
                case let .error(message):
                    errorContent(message: message)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .financeGlassPageBackground()
            .navigationTitle("Escanear ticket")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    FinanceCloseButton {
                        recognitionTask?.cancel()
                        dismiss()
                    }
                }
            }
            .onDisappear {
                recognitionTask?.cancel()
                recognitionTask = nil
            }
            .sheet(isPresented: $showingScanner) {
                ReceiptScannerView(
                    onScan: beginOCR,
                    onCancel: { showingScanner = false },
                    onError: { error in
                        showingScanner = false
                        phase = .error(error.localizedDescription)
                    }
                )
                .ignoresSafeArea()
            }
        }
    }

    private var readyContent: some View {
        VStack(spacing: 24) {
            Image(systemName: "doc.viewfinder")
                .font(.system(size: 56, weight: .medium))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)

            Text("Encuadra el ticket entero. Revisarás los datos antes de guardar.")
                .multilineTextAlignment(.center)

            Button {
                showingScanner = true
            } label: {
                Label("Abrir cámara", systemImage: "camera.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
        .padding(24)
        .frame(maxWidth: 440)
    }

    private var processingContent: some View {
        VStack(spacing: FinanceGlassTokens.Spacing.large) {
            ProgressView()
                .controlSize(.large)

            Text("Leyendo el ticket…")
                .font(.headline)

            Text("La imagen no se guarda.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(FinanceGlassTokens.Spacing.xLarge)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Procesando ticket")
    }

    private var reviewContent: some View {
        List {
            if let draft {
                Section {
                    if let merchant = draft.merchant, !merchant.isEmpty {
                        FinanceValueRow("Comercio", value: merchant)
                    }

                    FinanceValueRow(
                        "Importe",
                        value: draft.amount?.asCurrency(code: draft.currencyCode ?? AppCurrency.fallbackCode)
                            ?? "Tendrás que escribirlo"
                    )

                    if let occurredAt = draft.occurredAt {
                        FinanceValueRow("Fecha", value: occurredAt.formatted(date: .abbreviated, time: .omitted))
                    }

                    if scannedPageCount > 1 {
                        FinanceValueRow("Páginas", value: "\(scannedPageCount)")
                    }

                    ForEach(draft.warnings, id: \.self) { warning in
                        Label {
                            Text(warning)
                        } icon: {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                        }
                        .font(.subheadline)
                    }
                } header: {
                    FinanceGlassSectionHeader(title: "Datos detectados")
                } footer: {
                    Text("En el siguiente paso puedes corregirlos y elegir la cuenta y la categoría.")
                }
                .financeGlassFormSection()

                Section {
                    Button {
                        onComplete(draft)
                        dismiss()
                    } label: {
                        Text("Revisar movimiento")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }
        }
        .financeFormContainer()
    }

    private func errorContent(message: String) -> some View {
        VStack(spacing: FinanceGlassTokens.Spacing.large) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 42, weight: .semibold))
                .foregroundStyle(.orange)
                .accessibilityHidden(true)

            Text("No se pudo leer el ticket")
                .font(.title3.weight(.semibold))
                .multilineTextAlignment(.center)

            Text(message.isEmpty ? "Inténtalo de nuevo o escribe el movimiento a mano." : message)
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            VStack(spacing: 12) {
                Button {
                    phase = .ready
                    showingScanner = true
                } label: {
                    Text("Intentar de nuevo")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)

                Button {
                    onManualEntry()
                    dismiss()
                } label: {
                    Text("Escribirlo a mano")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
            .controlSize(.large)
        }
        .padding(FinanceGlassTokens.Spacing.xLarge)
        .frame(maxWidth: 460)
        .accessibilityElement(children: .contain)
    }

    private func beginOCR(images: [UIImage]) {
        recognitionTask?.cancel()
        showingScanner = false
        scannedPageCount = images.count
        phase = .processing

        recognitionTask = Task {
            do {
                let result = try await recognize(images)
                guard !Task.isCancelled else { return }
                draft = result
                phase = .review
            } catch {
                guard !Task.isCancelled else { return }
                phase = .error(error.localizedDescription)
            }
        }
    }
}
