import Foundation

enum StudyMode: Hashable {
    case mix
    case level(String)
    case topic(String)
    case hardest
    case wortart(String)
    /// Tagestraining: the day's fixed selection (filtered by StudyView, see DailyTraining).
    case daily

    static let levels = ["A1", "A2", "B1"]
    /// Display order of the part-of-speech filter on the home screen.
    static let wortarten = [
        "Substantiv", "Verb", "Adjektiv", "Adverb", "Präposition", "Pronomen",
        "Konjunktion", "Artikel", "Numerale", "Interjektion", "Partikel", "Wortgruppe",
    ]

    var title: String {
        switch self {
        case .mix: "Alles gemischt"
        case .level(let level): "Niveau \(level)"
        case .topic(let topic): topic
        case .hardest: "Schwierigste Wörter"
        case .wortart(let art): art
        case .daily: "Tagestraining"
        }
    }

    func includes(_ word: Word) -> Bool {
        switch self {
        case .mix: true
        case .level(let level): word.level == level
        case .topic(let topic): word.topic == topic
        case .hardest: word.wrongCount > 0
        case .wortart(let art): word.wortart == art
        case .daily: true
        }
    }
}
