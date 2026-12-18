import SwiftUI

/// Grammatical gender, with the colour and shape used everywhere in the app.
/// Shape + label make the gender readable without relying on colour alone.
enum Genus: String, CaseIterable {
    case der
    case die
    case das

    // Soft pastel palette. Each gender has three tones of the same hue:
    // `color` (mid tone: selected buttons, card border), `fill` (pale background), `text` (deep, readable on `fill`).

    var color: Color {
        switch self {
        case .der: Color(light: 0x6E9BE6, dark: 0x5A84CC)
        case .die: Color(light: 0xE27F77, dark: 0xC9675F)
        case .das: Color(light: 0x67B57F, dark: 0x4F9A68)
        }
    }

    var fill: Color {
        switch self {
        case .der: Color(light: 0xDDE8FB, dark: 0x24324A)
        case .die: Color(light: 0xFBE0DE, dark: 0x472A29)
        case .das: Color(light: 0xDDF0E2, dark: 0x22392A)
        }
    }

    var text: Color {
        switch self {
        case .der: Color(light: 0x2F5DA8, dark: 0xAFC8F5)
        case .die: Color(light: 0xAE4640, dark: 0xF3B3AE)
        case .das: Color(light: 0x2E7547, dark: 0xA9DDB7)
        }
    }

    var symbol: String {
        switch self {
        case .der: "circle.fill"
        case .die: "triangle.fill"
        case .das: "square.fill"
        }
    }

    /// Parses "der", "die", "der/die" … into genders. Unknown text gives an empty list.
    static func parse(_ article: String) -> [Genus] {
        article
            .lowercased()
            .split(separator: "/")
            .compactMap { Genus(rawValue: $0.trimmingCharacters(in: .whitespaces)) }
    }
}

extension Color {
    /// Colour with separate light and dark mode values, given as hex RGB (e.g. 0x6E9BE6).
    init(light: UInt32, dark: UInt32) {
        func rgb(_ hex: UInt32) -> UIColor {
            UIColor(red: CGFloat((hex >> 16) & 0xFF) / 255,
                    green: CGFloat((hex >> 8) & 0xFF) / 255,
                    blue: CGFloat(hex & 0xFF) / 255,
                    alpha: 1)
        }
        self.init(uiColor: UIColor { $0.userInterfaceStyle == .dark ? rgb(dark) : rgb(light) })
    }
}
