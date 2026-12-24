import Foundation
import SwiftData

/// Learning state of a single word.
enum LearningStatus: String, Codable, CaseIterable {
    case neu
    case lernend
    case gemeistert

    var title: String {
        switch self {
        case .neu: "Neu"
        case .lernend: "Lernend"
        case .gemeistert: "Gemeistert"
        }
    }
}

/// How the plural of a noun is known (derived from the CSV's plural_check column).
enum PluralKind {
    case regular
    case onlySingular
    case onlyPlural
    case unknown
}

@Model
final class Word {
    /// Number of correct answers in a row needed to count a word as mastered.
    static let masteryStreak = 5
    /// Upper limit of `wrongCount`.
    static let maxWrongCount = 5
    /// From this many correct answers in a row (the 4th and 5th try before mastery) no plural hint.
    static let pluralHintStreakLimit = 3

    /// Stable identity used to keep progress across imports: lemma + article.
    @Attribute(.unique) var key: String

    var lemma: String
    var article: String
    var plural: String
    var pluralNotation: String
    var pluralCheck: String
    var forms: String
    var reflexive: String
    var preposition: String
    var level: String
    var example: String
    var topic: String
    /// Stressed syllable, counted from 1 (nil when the list has no value).
    var stressSyllable: Int? = nil
    /// Pronunciation in IPA, without slashes.
    var ipa: String = ""
    /// Spanish translation of the lemma (automatic, unverified; may be empty).
    var translationES: String = ""
    /// Spanish translation of the example sentence (may be empty).
    var exampleES: String = ""
    /// Part of speech from the CSV (Substantiv, Verb, Adjektiv, …; may be empty).
    var wortart: String = ""
    /// Position in the CSV, so lists keep the source order.
    var sortIndex: Int
    /// False when the word is no longer in the bundled CSV. Progress is kept, the word is hidden.
    var inCurrentList: Bool

    // Progress
    var correctCount: Int
    var wrongCount: Int
    var streak: Int
    var lastSeen: Date?
    var statusRaw: String

    /// Cached conjugation overview (JSON of [ConjugationEntry]), saved after the first download.
    var conjugationData: Data? = nil

    // Cloud backup: when the progress / conjugation last changed (last write wins per word).
    // Optional with a default so SwiftData's lightweight migration keeps existing stores.
    var progressUpdatedAt: Date? = nil
    var conjugationUpdatedAt: Date? = nil

    /// When the word last reached the mastered status (nil if never, or after a later mistake).
    /// Local only for now (not part of the cloud backup); words mastered before this existed stay nil.
    var masteredAt: Date? = nil

    init(record: WordRecord, sortIndex: Int) {
        key = record.key
        lemma = record.lemma
        article = record.article
        plural = record.plural
        pluralNotation = record.pluralNotation
        pluralCheck = record.pluralCheck
        forms = record.forms
        reflexive = record.reflexive
        preposition = record.preposition
        level = record.level
        example = record.example
        topic = record.topic
        stressSyllable = record.stressSyllable
        ipa = record.ipa
        translationES = record.translationES
        exampleES = record.exampleES
        wortart = record.wortart
        self.sortIndex = sortIndex
        inCurrentList = true
        correctCount = 0
        wrongCount = 0
        streak = 0
        lastSeen = nil
        statusRaw = LearningStatus.neu.rawValue
    }

    static func makeKey(lemma: String, article: String) -> String {
        "\(lemma)|\(article)"
    }

    /// Updates content fields from the CSV without touching progress.
    func update(from record: WordRecord, sortIndex: Int) {
        lemma = record.lemma
        article = record.article
        plural = record.plural
        pluralNotation = record.pluralNotation
        pluralCheck = record.pluralCheck
        forms = record.forms
        reflexive = record.reflexive
        preposition = record.preposition
        level = record.level
        example = record.example
        topic = record.topic
        stressSyllable = record.stressSyllable
        ipa = record.ipa
        translationES = record.translationES
        exampleES = record.exampleES
        wortart = record.wortart
        self.sortIndex = sortIndex
        inCurrentList = true
    }

    // MARK: Progress

    var status: LearningStatus {
        get { LearningStatus(rawValue: statusRaw) ?? .neu }
        set { statusRaw = newValue.rawValue }
    }

    var isMastered: Bool { status == .gemeistert }

    /// The plural pattern hint is offered only before the streak reaches `pluralHintStreakLimit`.
    var allowsPluralHint: Bool { streak < Word.pluralHintStreakLimit }

    func record(correct: Bool, usedTranslation: Bool = false, at date: Date = .now) {
        let countsAsCorrect = correct && !usedTranslation
        lastSeen = date
        if countsAsCorrect {
            correctCount += 1
            streak += 1
            // Already mastered before this answer: each further correct one takes back an error.
            if isMastered { wrongCount = max(0, min(wrongCount, Word.maxWrongCount) - 1) }
            if streak >= Word.masteryStreak {
                if status != .gemeistert { masteredAt = date }
                status = .gemeistert
            } else {
                status = .lernend
            }
        } else {
            wrongCount = min(wrongCount + 1, Word.maxWrongCount)
            streak = 0
            status = .lernend
            masteredAt = nil
        }
        progressUpdatedAt = .now
    }

    // MARK: Display helpers

    var hasTranslation: Bool {
        !translationES.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Lemmas (exact spelling, case-sensitive) that appear in more than one entry, e.g. *der See* / *die See*.
    /// The front of such a card can't be answered without a hint, so the card shows the meaning for free.
    static func ambiguousLemmas(in words: [Word]) -> Set<String> {
        var seen = Set<String>()
        var repeated = Set<String>()
        for word in words where !seen.insert(word.lemma).inserted {
            repeated.insert(word.lemma)
        }
        return repeated
    }

    var genera: [Genus] { Genus.parse(article) }
    var isNoun: Bool { !genera.isEmpty }

    var pluralKind: PluralKind {
        let check = pluralCheck.lowercased()
        if check.contains("solo plural") || pluralNotation.lowercased().contains("nur plural") { return .onlyPlural }
        if check.contains("solo singular") { return .onlySingular }
        return plural.isEmpty ? .unknown : .regular
    }

    var conjugation: [ConjugationEntry]? {
        get { conjugationData.flatMap { try? JSONDecoder().decode([ConjugationEntry].self, from: $0) } }
        set {
            conjugationData = newValue.flatMap { try? JSONEncoder().encode($0) }
            conjugationUpdatedAt = .now
        }
    }

    /// Verbs are the words that come with principal parts.
    var isVerb: Bool { !isNoun && !forms.isEmpty }

    /// Lemma with "sich" when the verb is reflexive.
    var displayLemma: String {
        switch reflexive.lowercased() {
        case "ja": "sich \(lemma)"
        case "optional": "(sich) \(lemma)"
        default: lemma
        }
    }

    /// Preposition without source notes in brackets, e.g. "zu Dat (…)" -> "zu + Dat."
    var displayPreposition: String {
        var text = preposition
        if let bracket = text.firstIndex(of: "(") {
            text = String(text[..<bracket])
        }
        text = text.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return "" }
        let parts = text.split(separator: " ")
        if parts.count == 2 {
            return "\(parts[0]) + \(parts[1])."
        }
        return text
    }
}
