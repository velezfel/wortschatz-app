import SwiftUI

/// Small bubble with the word's level (A1 / A2 / B1).
struct LevelBadge: View {
    let level: String

    var body: some View {
        Text(level.isEmpty ? "?" : level)
            .font(.caption2.weight(.bold))
            .foregroundStyle(textColor)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Capsule().fill(fillColor))
            .accessibilityLabel("Niveau \(level)")
    }

    /// Pastel fill (mint / peach / lavender) with deeper text of the same hue.
    private var fillColor: Color {
        switch level {
        case "A1": Color(light: 0xD6F0EE, dark: 0x1F3B39)
        case "A2": Color(light: 0xFCE7D4, dark: 0x45311F)
        case "B1": Color(light: 0xE9E0F8, dark: 0x342A47)
        default: Color(.tertiarySystemFill)
        }
    }

    private var textColor: Color {
        switch level {
        case "A1": Color(light: 0x1F6B66, dark: 0xA3DDD8)
        case "A2": Color(light: 0x9A5219, dark: 0xF4C79E)
        case "B1": Color(light: 0x6343A0, dark: 0xCDBAF2)
        default: .secondary
        }
    }
}

/// Coloured article with a shape, so gender is not shown by colour alone.
struct ArticleTag: View {
    let genus: Genus

    var body: some View {
        Label(genus.rawValue, systemImage: genus.symbol)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(genus.text)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(Capsule().fill(genus.fill))
            // Read only "der"/"die"/"das", not the shape's name.
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(genus.rawValue)
    }
}

#Preview {
    VStack {
        HStack { ForEach(StudyMode.levels, id: \.self) { LevelBadge(level: $0) } }
        HStack { ForEach(Genus.allCases, id: \.self) { ArticleTag(genus: $0) } }
    }
}
