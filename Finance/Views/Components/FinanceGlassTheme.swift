//
//  FinanceGlassTheme.swift
//  Finance
//
//  Created by OpenCode on 06/03/2026.
//

import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

enum FinanceGlassTokens {
    enum Spacing {
        static let small: CGFloat = 10
        static let medium: CGFloat = 14
        static let large: CGFloat = 18
        static let xLarge: CGFloat = 24
    }

    enum Radius {
        static let row: CGFloat = 16
        static let card: CGFloat = 20
        static let hero: CGFloat = 24
    }

    enum Typography {
        static let appDesign: Font.Design = .rounded

        static let cardTitleSize: CGFloat = 32
        static let cardTitleTracking: CGFloat = -0.32
        static let navTitleSize: CGFloat = 20
        static let bodySize: CGFloat = 16

        static var appDefaultFont: Font {
            body(size: bodySize)
        }

        static func display(size: CGFloat, weight: Font.Weight = .semibold) -> Font {
            .system(size: size, weight: weight, design: appDesign)
        }

        static func body(size: CGFloat, weight: Font.Weight = .regular) -> Font {
            .system(size: size, weight: weight, design: appDesign)
        }

#if canImport(UIKit)
        static func appUIFont(size: CGFloat, weight: UIFont.Weight = .regular) -> UIFont {
            let font = UIFont.systemFont(ofSize: size, weight: weight)
            guard let descriptor = font.fontDescriptor.withDesign(.rounded) else {
                return font
            }

            return UIFont(descriptor: descriptor, size: size)
        }

        static func displayUIFont(size: CGFloat, weight: UIFont.Weight = .semibold) -> UIFont {
            appUIFont(size: size, weight: weight)
        }

        static func navigationLargeTitleUIFont() -> UIFont {
            displayUIFont(size: cardTitleSize, weight: .semibold)
        }

        static func navigationInlineTitleUIFont() -> UIFont {
            displayUIFont(size: navTitleSize, weight: .semibold)
        }
#endif
    }
}

extension Color {
    static let financeAccent = Color.accentColor
#if canImport(UIKit)
    /// Superficie única de tarjetas y formularios.
    static let financeSurface = Color(uiColor: .secondarySystemGroupedBackground)
#else
    static let financeSurface = Color.primary.opacity(0.05)
#endif
}

struct FinanceGlassBackground: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        // Los círculos van superpuestos para que no estiren el fondo en las hojas bajas.
        LinearGradient(
            colors: colorScheme == .dark
                ? [Color(red: 0.015, green: 0.018, blue: 0.028), Color(red: 0.07, green: 0.08, blue: 0.12)]
                : [Color(red: 0.94, green: 0.965, blue: 1.0), Color(red: 0.985, green: 0.99, blue: 1.0)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        .overlay {
            ZStack {
                Circle()
                    .fill(Color.blue.opacity(colorScheme == .dark ? 0.22 : 0.16))
                    .frame(width: 320, height: 320)
                    .blur(radius: 70)
                    .offset(x: -150, y: -260)

                Circle()
                    .fill(Color.indigo.opacity(colorScheme == .dark ? 0.18 : 0.12))
                    .frame(width: 280, height: 280)
                    .blur(radius: 80)
                    .offset(x: 170, y: -120)

                Circle()
                    .fill(Color.teal.opacity(colorScheme == .dark ? 0.10 : 0.09))
                    .frame(width: 360, height: 360)
                    .blur(radius: 90)
                    .offset(x: 120, y: 360)
            }
        }
        .clipped()
    }
}

struct FinanceEmptyStateContent: View {
    let title: Text
    let systemImage: String
    let description: Text

    init(_ title: String, systemImage: String, description: Text) {
        self.title = Text(title)
        self.systemImage = systemImage
        self.description = description
    }

    init(title: Text, systemImage: String, description: Text) {
        self.title = title
        self.systemImage = systemImage
        self.description = description
    }

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.system(size: 40, weight: .semibold))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.secondary)

            title
                .font(.headline)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, alignment: .center)

            description
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 360, alignment: .center)
        }
        .frame(maxWidth: .infinity, alignment: .center)
        .padding(.horizontal, 24)
        .accessibilityElement(children: .combine)
    }
}

struct FinanceCenteredEmptyState: View {
    let title: Text
    let systemImage: String
    let description: Text

    init(_ title: LocalizedStringKey, systemImage: String, description: Text) {
        self.title = Text(title)
        self.systemImage = systemImage
        self.description = description
    }

    var body: some View {
        ZStack {
            FinanceGlassBackground()
                .ignoresSafeArea()

            FinanceEmptyStateContent(
                title: title,
                systemImage: systemImage,
                description: description
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct FinanceGlassListContainerModifier: ViewModifier {
    func body(content: Content) -> some View {
#if os(iOS)
        content
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .environment(\.defaultMinListRowHeight, 48)
            .background(FinanceGlassBackground().ignoresSafeArea())
#else
        content
            .scrollContentBackground(.hidden)
            .background(FinanceGlassBackground().ignoresSafeArea())
#endif
    }
}

/// Formulario agrupado nativo: cada sección es una sola tarjeta con separadores.
private struct FinanceFormContainerModifier: ViewModifier {
    func body(content: Content) -> some View {
#if os(iOS)
        content
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(FinanceGlassBackground().ignoresSafeArea())
#else
        content
            .scrollContentBackground(.hidden)
            .background(FinanceGlassBackground().ignoresSafeArea())
#endif
    }
}

private struct FinanceGlassFormSectionModifier: ViewModifier {
    func body(content: Content) -> some View {
        content
            .listRowBackground(Color.financeSurface)
    }
}

private struct FinanceGlassClearListRowModifier: ViewModifier {
    let vertical: CGFloat

    func body(content: Content) -> some View {
        // Los lados usan el margen del sistema: 16 o, en los iPhone grandes, 20.
        content
            .listRowInsets(.vertical, vertical)
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
    }
}

private struct FinanceGlassCenteredEmptyListRowModifier: ViewModifier {
    let minHeight: CGFloat
    let insets: EdgeInsets

    func body(content: Content) -> some View {
        content
            .frame(maxWidth: .infinity)
            .frame(minHeight: minHeight, alignment: .center)
            .listRowInsets(insets)
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
    }
}

struct FinanceGlassSectionHeader: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.subheadline.weight(.semibold))
            .textCase(nil)
            // `Color` y no `.secondary`: dentro de una cabecera de lista se aclararía dos veces.
            .foregroundStyle(Color.secondary)
            .accessibilityAddTraits(.isHeader)
    }
}

struct CurrencySymbolLabel: View {
    enum AmountFieldCompanion {
        case hero
        case inline
        case title2
        case headline
        case body
        case caption
        case standard

        var font: Font {
            switch self {
            case .hero:
                return .system(size: 22, weight: .semibold, design: .rounded)
            case .inline, .title2:
                return .title3.weight(.semibold)
            case .headline:
                return .headline.weight(.semibold)
            case .body:
                return .body.weight(.semibold)
            case .caption:
                return .subheadline.weight(.semibold)
            case .standard:
                return .subheadline.weight(.semibold)
            }
        }
    }

    let code: String
    var companion: AmountFieldCompanion = .standard
    var foregroundStyle: Color = .secondary

    var body: some View {
        Text(AppCurrency.symbol(for: code))
            .font(companion.font)
            .foregroundStyle(foregroundStyle)
            .accessibilityLabel(AppCurrency.displayName(for: code))
    }
}

/// Mismo margen lateral que el título de la barra: 16 o, en los iPhone anchos, 20.
private struct FinancePageMarginsModifier: ViewModifier {
    @State private var isWide = false

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, isWide ? 20 : 16)
            .onGeometryChange(for: Bool.self) { $0.size.width >= 414 } action: { isWide = $0 }
    }
}

private struct FinanceGlassCardModifier: ViewModifier {
    let cornerRadius: CGFloat

    func body(content: Content) -> some View {
        content
            .padding(16)
            .background(Color.financeSurface, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}

extension View {
    func financeGlassListContainer() -> some View {
        modifier(FinanceGlassListContainerModifier())
    }

    func financeFormContainer() -> some View {
        modifier(FinanceFormContainerModifier())
    }

    func financeGlassFormSection() -> some View {
        modifier(FinanceGlassFormSectionModifier())
    }

    func financeGlassClearListRow(vertical: CGFloat = 6) -> some View {
        modifier(FinanceGlassClearListRowModifier(vertical: vertical))
    }

    func financeGlassCenteredEmptyListRow(
        minHeight: CGFloat = 420,
        insets: EdgeInsets = EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16)
    ) -> some View {
        modifier(FinanceGlassCenteredEmptyListRowModifier(minHeight: minHeight, insets: insets))
    }

    func financePageMargins() -> some View {
        modifier(FinancePageMarginsModifier())
    }

    func financeGlassPageBackground() -> some View {
        background(FinanceGlassBackground().ignoresSafeArea())
    }

    func financeGlassCard(cornerRadius: CGFloat = FinanceGlassTokens.Radius.card) -> some View {
        modifier(FinanceGlassCardModifier(cornerRadius: cornerRadius))
    }

    func financeToolbarIconStyle() -> some View {
        font(.system(size: 17, weight: .semibold))
            .symbolRenderingMode(.hierarchical)
            .frame(width: 32, height: 32)
            .contentShape(Rectangle())
    }

}
