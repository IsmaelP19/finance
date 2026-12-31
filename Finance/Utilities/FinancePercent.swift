//
//  FinancePercent.swift
//  Finance
//

import Foundation

/// Porcentajes con un único formato en toda la app.
enum FinancePercent {
    /// `value` ya expresado en tanto por ciento: 17.234 → «17,23 %».
    static func text(_ value: Decimal, signed: Bool = false, maximumFractionDigits: Int = 2) -> String {
        "\(number(value, signed: signed, maximumFractionDigits: maximumFractionDigits))\u{00A0}%"
    }

    /// Diferencia entre dos porcentajes.
    static func points(_ value: Decimal) -> String {
        let rounded = number(value, signed: true, maximumFractionDigits: 1)
        return "\(rounded) \(rounded == "+1" || rounded == "-1" ? "punto" : "puntos")"
    }

    /// `fraction` entre 0 y ∞, sin topar: 1.85 → «185 %».
    static func whole(fraction: Double) -> String {
        text(Decimal(fraction * 100), maximumFractionDigits: 0)
    }

    /// Reparte 100 enteros entre los valores para que la suma siempre cuadre.
    static func wholeShares(of values: [Double]) -> [Int] {
        let total = values.reduce(0, +)
        guard total > 0 else { return values.map { _ in 0 } }

        let exact = values.map { $0 / total * 100 }
        var shares = exact.map { Int($0.rounded(.down)) }
        let missing = 100 - shares.reduce(0, +)
        let byRemainder = exact.indices.sorted {
            let left = exact[$0] - exact[$0].rounded(.down)
            let right = exact[$1] - exact[$1].rounded(.down)
            return left == right ? $0 < $1 : left > right
        }
        for index in byRemainder.prefix(max(missing, 0)) {
            shares[index] += 1
        }
        return shares
    }

    /// Una parte que existe pero redondea a cero se muestra como «<1 %».
    static func shareText(_ share: Int, value: Double) -> String {
        share == 0 && value > 0 ? "<1\u{00A0}%" : "\(share)\u{00A0}%"
    }

    private static var formatters: [Int: NumberFormatter] = [:]

    private static func formatter(maximumFractionDigits: Int) -> NumberFormatter {
        if let formatter = formatters[maximumFractionDigits] { return formatter }
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.locale = Locale(identifier: "es_ES")
        formatter.maximumFractionDigits = maximumFractionDigits
        formatter.roundingMode = .halfUp
        formatters[maximumFractionDigits] = formatter
        return formatter
    }

    private static func number(_ value: Decimal, signed: Bool, maximumFractionDigits: Int) -> String {
        let text = formatter(maximumFractionDigits: maximumFractionDigits).string(from: value as NSDecimalNumber) ?? "0"
        // Evita «-0» y «+0» cuando el valor redondea a cero.
        if text == "-0" { return "0" }
        return signed && value > 0 && text != "0" ? "+\(text)" : text
    }
}

extension String {
    /// Solo la primera letra en mayúscula: «noviembre de 2026» → «Noviembre de 2026».
    var sentenceCased: String {
        guard let first else { return self }
        return first.uppercased() + dropFirst()
    }
}
