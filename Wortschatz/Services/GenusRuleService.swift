import Foundation

/// Loads the gender rules and finds the rule that fits a word.
enum GenusRuleService {
    static let rules: [GenusRule] = load()

    private static func load() -> [GenusRule] {
        guard let url = Bundle.main.url(forResource: "genus_rules", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([GenusRule].self, from: data)) ?? []
    }

    /// Topic rules (exact lemma match) come first; otherwise the rule with the longest matching ending, or nil. Only for nouns.
    static func rule(forLemma lemma: String, plural: String, article: String = "", in rules: [GenusRule] = GenusRuleService.rules) -> GenusRule? {
        let topicMatches = rules.filter { $0.isTopic && $0.woerter?.contains(lemma) == true }
        if let match = topicMatches.first(where: { article.contains($0.genus) }) ?? topicMatches.first {
            return match
        }
        let lower = lemma.lowercased()
        let pluralLower = plural.lowercased()
        return rules
            .filter { rule in
                guard !rule.isTopic else { return false }
                guard lower.hasSuffix(rule.muster), lower.count > rule.muster.count + 1 else { return false }
                if rule.falsosPositivos.contains(lemma) { return false }
                if rule.ausschliessenEndungen.contains(where: { lower.hasSuffix($0) }) { return false }
                if !rule.pluralRequerido.isEmpty, !pluralLower.hasSuffix(rule.pluralRequerido) { return false }
                return true
            }
            .max { $0.muster.count < $1.muster.count }
    }

    static func rule(for word: Word) -> GenusRule? {
        guard word.isNoun else { return nil }
        return rule(forLemma: word.lemma, plural: word.plural, article: word.article)
    }
}
