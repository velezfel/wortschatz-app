import SwiftUI

/// Visual identity (icon + colour) for every topic in the vocabulary list.
struct TopicStyle {
    let symbol: String
    let color: Color

    static func style(for topic: String) -> TopicStyle {
        switch topic {
        case "Arbeit und Beruf":
            TopicStyle(symbol: "briefcase.fill", color: .indigo)
        case "Ausbildung und Schule":
            TopicStyle(symbol: "graduationcap.fill", color: .purple)
        case "Behörden und Gesellschaft":
            TopicStyle(symbol: "building.columns.fill", color: .blue)
        case "Einkaufen und Geld":
            TopicStyle(symbol: "cart.fill", color: .mint)
        case "Essen und Trinken":
            TopicStyle(symbol: "fork.knife", color: .orange)
        case "Familie und Beziehungen":
            TopicStyle(symbol: "person.2.fill", color: .pink)
        case "Farben und Formen":
            TopicStyle(symbol: "paintpalette.fill", color: .cyan)
        case "Freizeit und Hobbys":
            TopicStyle(symbol: "figure.run", color: .teal)
        case "Gefühle und Charakter":
            TopicStyle(symbol: "heart.fill", color: .red)
        case "Grammatikwörter":
            TopicStyle(symbol: "textformat.abc", color: .slateAccent)
        case "Kleidung":
            TopicStyle(symbol: "tshirt.fill", color: .purple)
        case "Kommunikation und Medien":
            TopicStyle(symbol: "bubble.left.and.bubble.right.fill", color: .blue)
        case "Körper und Gesundheit":
            TopicStyle(symbol: "cross.case.fill", color: .red)
        case "Natur, Tiere und Wetter":
            TopicStyle(symbol: "leaf.fill", color: .green)
        case "Orte und Gebäude":
            TopicStyle(symbol: "building.2.fill", color: .brown)
        case "Reisen und Verkehr":
            TopicStyle(symbol: "airplane", color: .cyan)
        case "Verben des Alltags":
            TopicStyle(symbol: "bolt.fill", color: .orange)
        case "Wohnen und Haushalt":
            TopicStyle(symbol: "house.fill", color: .brown)
        case "Zahlen und Mengen":
            TopicStyle(symbol: "number.circle.fill", color: .teal)
        case "Zeit und Kalender":
            TopicStyle(symbol: "calendar", color: .orange)
        default:
            TopicStyle(symbol: "square.grid.2x2.fill", color: .accentColor)
        }
    }
}

private extension Color {
    static var slateAccent: Color {
        Color(light: 0x56657A, dark: 0x9BB0C9)
    }
}

/// Compact topic chip shown on study cards so learners form semantic visual associations.
struct TopicChip: View {
    let topic: String

    private var style: TopicStyle { TopicStyle.style(for: topic) }

    var body: some View {
        Label(topic, systemImage: style.symbol)
            .font(.caption.weight(.medium))
            .foregroundStyle(style.color)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Capsule().fill(style.color.opacity(0.12)))
            .lineLimit(1)
    }
}

/// Grammatical word-type pill shown on the card header.
struct WordTypeBadge: View {
    let word: Word

    private var info: (title: String, symbol: String, color: Color) {
        // The CSV's Wortart wins; the heuristics below are the fallback for empty values.
        if !word.wortart.isEmpty {
            switch word.wortart {
            case "Substantiv": return (word.wortart, "cube.fill", .indigo)
            case "Verb": return (word.isVerb && !word.reflexive.isEmpty ? "Reflexivverb" : word.wortart, "bolt.fill", .orange)
            default: return (word.wortart, "text.word.spacing", .teal)
            }
        }
        if word.isNoun {
            return ("Nomen", "cube.fill", .indigo)
        }
        if word.isVerb {
            let isReflexive = !word.reflexive.isEmpty
            return (isReflexive ? "Reflexivverb" : "Verb", "bolt.fill", .orange)
        }
        return ("Wort", "text.word.spacing", .teal)
    }

    var body: some View {
        Label(info.title, systemImage: info.symbol)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(info.color)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(info.color.opacity(0.14)))
    }
}

/// Five-step visual progress meter for a single word (`0...Word.masteryStreak`).
struct StreakDots: View {
    let streak: Int
    let isMastered: Bool

    private var filledCount: Int {
        min(max(streak, 0), Word.masteryStreak)
    }

    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<Word.masteryStreak, id: \.self) { index in
                Circle()
                    .fill(index < filledCount ? (isMastered ? Color.green : Color.orange) : Color(.tertiarySystemFill))
                    .frame(width: 7, height: 7)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Serie \(filledCount) von \(Word.masteryStreak)")
    }
}

/// Proportional three-part progress bar (mastered, learning, new).
struct SegmentedProgressBar: View {
    let mastered: Int
    let learning: Int
    let total: Int
    var height: CGFloat = 8

    private var safeTotal: Double { Double(max(total, 1)) }
    private var masteredRatio: Double { min(1, Double(mastered) / safeTotal) }
    private var learningRatio: Double { min(1 - masteredRatio, Double(learning) / safeTotal) }

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color(.tertiarySystemFill))
                HStack(spacing: 1) {
                    if mastered > 0 {
                        Rectangle()
                            .fill(Color.green)
                            .frame(width: max(4, width * masteredRatio))
                    }
                    if learning > 0 {
                        Rectangle()
                            .fill(Color.orange)
                            .frame(width: max(4, width * learningRatio))
                    }
                }
                .clipShape(Capsule())
            }
        }
        .frame(height: height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(mastered) gemeistert, \(learning) lernend, von \(total)")
    }
}

/// Circular progress ring showing mastery percentage at a glance.
struct MasteryRing: View {
    let mastered: Int
    let learning: Int
    let total: Int
    var size: CGFloat = 56
    var lineWidth: CGFloat = 6

    private var safeTotal: Double { Double(max(total, 1)) }
    private var masteredShare: Double { Double(mastered) / safeTotal }
    private var activeShare: Double { Double(mastered + learning) / safeTotal }
    private var percent: Int { Int((masteredShare * 100).rounded()) }

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color(.tertiarySystemFill), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: activeShare)
                .stroke(Color.orange.opacity(0.65), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Circle()
                .trim(from: 0, to: masteredShare)
                .stroke(Color.green, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text("\(percent)%")
                .font(.system(size: size * 0.25, weight: .bold, design: .rounded))
                .foregroundStyle(.primary)
                .minimumScaleFactor(0.6)
        }
        .frame(width: size, height: size)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(percent) Prozent gemeistert")
    }
}

/// Reusable audio pronunciation button.
struct SpeakButton: View {
    let text: String
    let speech: SpeechService
    var label: String? = nil

    private var isSpeaking: Bool {
        speech.speakingText == text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        Button {
            speech.speak(text)
        } label: {
            Group {
                if let label {
                    Label(label, systemImage: isSpeaking ? "speaker.wave.3.fill" : "speaker.wave.2.fill")
                } else {
                    Image(systemName: isSpeaking ? "speaker.wave.3.fill" : "speaker.wave.2.fill")
                }
            }
            .symbolEffect(.variableColor.iterative, isActive: isSpeaking)
        }
        .accessibilityLabel("Anhören")
    }
}
