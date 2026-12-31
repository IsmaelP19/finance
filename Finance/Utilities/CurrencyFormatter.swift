//
//  CurrencyFormatter.swift
//  Finance
//
//  Created by Ismael Pérez on 11/02/2026.
//

import Foundation

/// Crear un `NumberFormatter` cuesta mucho más que usarlo. Se configuran una vez y no
/// se modifican, así que pueden leerse desde cualquier hilo.
private nonisolated enum AppNumberFormatter {
    static let decimal = make(fractionDigits: 2)
    static let integer = make(fractionDigits: 0)

    private static func make(fractionDigits: Int) -> NumberFormatter {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.usesGroupingSeparator = true
        formatter.groupingSeparator = "."
        formatter.decimalSeparator = ","
        formatter.groupingSize = 3
        formatter.secondaryGroupingSize = 3
        formatter.maximumFractionDigits = fractionDigits
        formatter.minimumFractionDigits = fractionDigits
        return formatter
    }

    static func currencySymbol(for code: String) -> String {
        AppCurrency.symbol(for: code)
    }
}

// MARK: - Hide balances

/// Clave compartida de AppStorage para ocultar saldos.
enum HideBalances {
    static let storageKey = "hideBalances"
    /// Texto de sustitución cuando los saldos están ocultos.
    static let mask = "••••••"
}

// MARK: - Decimal extensions

/// Extensión para formatear valores Decimal como moneda.
extension Decimal {
    /// Formatea el valor como moneda (por defecto la moneda global de la app).
    /// Ejemplo: 1234.56 -> "1.234,56 €"
    func asCurrency(code: String = AppCurrency.currentCode()) -> String {
        if UserDefaults.standard.bool(forKey: HideBalances.storageKey) {
            return HideBalances.mask
        }
        let amount = AppNumberFormatter.decimal.string(from: self as NSDecimalNumber) ?? "0,00"
        // Espacio duro: el símbolo nunca cae solo a la línea siguiente.
        return "\(amount)\u{00A0}\(AppNumberFormatter.currencySymbol(for: code))"
    }

    /// Devuelve `HideBalances.mask` si `hidden` es true, o el importe formateado si es false.
    func masked(_ hidden: Bool, code: String = AppCurrency.currentCode()) -> String {
        hidden ? HideBalances.mask : asCurrency(code: code)
    }

    /// Formatea el valor para campos de edición (sin símbolo de moneda).
    /// Ejemplo: 13.20 -> "13,20" · 1000 -> "1.000,00"
    nonisolated func asEditableAmount() -> String {
        AppNumberFormatter.decimal.string(from: self as NSDecimalNumber) ?? "0,00"
    }

    /// Devuelve true si el valor es negativo.
    var isNegative: Bool {
        return self < 0
    }
}

extension Int {
    func grouped() -> String {
        let number = NSNumber(value: self)
        return AppNumberFormatter.integer.string(from: number) ?? "\(self)"
    }
}

// MARK: - Editable amounts

/// Parseo y sanitización de importes en campos de texto (`.` miles, `,` decimales).
enum EditableAmount {
    /// Convierte texto de campo editable a `Decimal`.
    /// Ejemplos: `"2.426,83"` → 2426.83 · `"13,20"` → 13.20 · `"1.000"` → 1000
    nonisolated static func parse(_ text: String) -> Decimal? {
        let cleaned = text.replacingOccurrences(of: "[ \u{00A0}]", with: "", options: .regularExpression)
        guard !cleaned.isEmpty else { return nil }

        if cleaned.contains(",") {
            let withoutThousands = cleaned.replacingOccurrences(of: ".", with: "")
            let normalized = withoutThousands.replacingOccurrences(of: ",", with: ".")
            return Decimal(string: normalized)
        }

        if cleaned.contains(".") {
            let withoutThousands = cleaned.replacingOccurrences(of: ".", with: "")
            return Decimal(string: withoutThousands)
        }

        return Decimal(string: cleaned)
    }

    /// Limita la entrada a dígitos, separador de miles `.` y una coma decimal.
    /// No convierte `.` en `,` para evitar corromper valores como `"2.426,83"`.
    nonisolated static func sanitizeInput(_ text: String) -> String {
        let trimmed = text.replacingOccurrences(of: "[ \u{00A0}]", with: "", options: .regularExpression)
        var output = ""
        var hasDecimalSeparator = false

        for character in trimmed {
            if character.isWholeNumber {
                output.append(character)
            } else if character == ".", !hasDecimalSeparator {
                output.append(character)
            } else if character == ",", !hasDecimalSeparator {
                hasDecimalSeparator = true
                output.append(character)
            }
        }

        if output.first == "," {
            output = "0" + output
        }

        return output
    }
}
