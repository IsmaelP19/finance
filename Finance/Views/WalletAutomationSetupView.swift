//
//  WalletAutomationSetupView.swift
//  Finance
//
//  Created by Codex on 11/08/2026.
//

import AppIntents
import CoreTransferable
import SwiftUI
import UniformTypeIdentifiers

/// Guía para crear en Atajos una automatización personal de pagos de Wallet.
struct WalletAutomationSetupView: View {
    @AppStorage(AppCurrency.storageKey) private var appCurrencyCode = AppCurrency.fallbackCode

    var body: some View {
        List {
            templateSection
            stepsSection
            troubleshootingSection

            Section {
                ShortcutsLink()
                    .shortcutsLinkStyle(.automaticOutline)
                    .frame(maxWidth: .infinity)
                    .accessibilityLabel("Abrir Atajos de Finance")
            }
            .listRowBackground(Color.clear)
        }
        .financeFormContainer()
        .navigationTitle("Pagos con Wallet")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var templateSection: some View {
        Section {
            if let templateURL {
                ShareLink(
                    item: WalletShortcutTemplate(url: templateURL),
                    preview: SharePreview("Plantilla de pagos con Wallet")
                ) {
                    Label("Importar plantilla", systemImage: "square.and.arrow.up")
                }
                .accessibilityHint("Abre la hoja de compartir para añadir el atajo de Wallet a Atajos.")
            } else {
                Label(
                    "No se encuentra la plantilla en esta versión de Finance. Actualiza la app.",
                    systemImage: "exclamationmark.triangle.fill"
                )
                .foregroundStyle(.red)
            }
        } header: {
            FinanceGlassSectionHeader(title: "Importa la plantilla")
        } footer: {
            if templateURL != nil {
                Text("Si no aparece Atajos, guarda el archivo en Archivos y ábrelo desde allí.")
            }
        }
        .financeGlassFormSection()
    }

    private var templateURL: URL? {
        Bundle.main.url(forResource: "Finance-Wallet-plantilla-universal", withExtension: "shortcut")
    }

    private var stepsSection: some View {
        Section {
            WalletSetupStep(number: 1, title: "Selecciona las tarjetas", detail: "Abre la plantilla en Atajos. En «Al usar», marca las tarjetas que pagan desde la misma cuenta. Si usas varias cuentas, haz un atajo para cada una.")
            WalletSetupStep(number: 2, title: "Añade la acción de Finance", detail: "Debajo de «Texto», añade «Registrar gasto desde Wallet». Las otras dos acciones de Finance no sirven para esto.")
            WalletSetupStep(number: 3, title: "Rellena los campos", detail: "Mantén pulsado cada campo para elegir su variable. Comercio y Tarjeta salen de «Entrada del atajo».", fields: [
                ("Importe", "Texto"),
                ("Moneda", "Escribe \(appCurrencyCode)"),
                ("Cuenta bancaria", "La de esas tarjetas"),
                ("Comercio", "Comercio"),
                ("Tarjeta", "Tarjeta o pase"),
                ("Fecha", "Fecha actual")
            ])
            WalletSetupStep(number: 4, title: "Activa la automatización", detail: "En «Al usar», activa «Automatización». En Información → Privacidad, permite ejecutar con el iPhone bloqueado.")
        } header: {
            FinanceGlassSectionHeader(title: "En Atajos")
        } footer: {
            Text("La categoría se pone sola: la del último pago en ese comercio o, si es nuevo, la que proponga el modelo del iPhone. Si no está clara, el gasto se guarda sin categoría.\n\nLos pagos en otra moneda no se registran: apúntalos a mano.")
        }
        .financeGlassFormSection()
    }

    private var troubleshootingSection: some View {
        Section {
            Text("Abre Finance y vuelve a Atajos. Si sigue igual, reinicia el iPhone. Después borra ese bloque del atajo y repite los pasos 2 y 3.")
        } header: {
            FinanceGlassSectionHeader(title: "Si pone «Acción desconocida»")
        } footer: {
            Text("Puede pasar al actualizar o renovar Finance. Mientras tanto, los pagos no se registran.")
        }
        .financeGlassFormSection()
    }
}

private struct WalletShortcutTemplate: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(
            exportedContentType: UTType(importedAs: "com.apple.shortcut", conformingTo: .data)
        ) { template in
            SentTransferredFile(template.url)
        }
    }
}

private struct WalletSetupStep: View {
    let number: Int
    let title: String
    let detail: String
    var fields: [(label: String, value: String)] = []

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(number, format: .number)
                .font(.headline)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(.headline)
                Text(detail)
                    .foregroundStyle(.secondary)

                ForEach(fields, id: \.label) { field in
                    LabeledContent(field.label, value: field.value)
                        .font(.subheadline)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    private var accessibilityText: String {
        (["Paso \(number): \(title). \(detail)"] + fields.map { "\($0.label): \($0.value)." })
            .joined(separator: " ")
    }
}

#Preview {
    NavigationStack {
        WalletAutomationSetupView()
    }
}
