import Foundation

/// Result of checking a noun card: chosen article and typed plural.
struct NounCheck: Equatable {
    var articleCorrect: Bool
    /// nil when the plural was not asked (only plural, only singular or unknown plural).
    var pluralCorrect: Bool?

    var isCorrect: Bool { articleCorrect && (pluralCorrect ?? true) }
}

enum AnswerChecker {
    /// The plural is asked only when the list gives a real plural form.
    static func asksPlural(_ word: Word) -> Bool {
        word.pluralKind == .regular
    }

    /// Article: any of the word's genders counts (e.g. "der/die Bekannte").
    /// Plural: exact match, only leading/trailing spaces are ignored.
    static func check(_ word: Word, article: Genus?, plural: String) -> NounCheck {
        let articleCorrect = article.map { word.genera.contains($0) } ?? false
        let pluralCorrect: Bool? = asksPlural(word)
            ? plural.trimmingCharacters(in: .whitespacesAndNewlines) == word.plural
            : nil
        return NounCheck(articleCorrect: articleCorrect, pluralCorrect: pluralCorrect)
    }
}
