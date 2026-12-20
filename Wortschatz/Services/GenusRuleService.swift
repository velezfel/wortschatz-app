import Foundation

/// Loads the gender rules and finds the rule that fits a word.
enum GenusRuleService {
    static let rules: [GenusRule] = load()

    private static func load() -> [GenusRule] {
        guard let url = Bundle.main.url(forResource: "genus_rules", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([GenusRule].self, from: data)) ?? []
    }

    /// The rule with the longest matching ending, or nil. Only for nouns.
    static func rule(forLemma lemma: String, plural: String, in rules: [GenusRule] = GenusRuleService.rules) -> GenusRule? {
        let lower = lemma.lowercased()
        let pluralLower = plural.lowercased()
        return rules
            .filter { rule in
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
        return rule(forLemma: word.lemma, plural: word.plural)
    }
}
