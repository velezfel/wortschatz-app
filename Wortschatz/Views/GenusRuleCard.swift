import SwiftUI

/// Shown after a wrong article: the rule that applies to the word, or the note that it is an exception.
struct GenusRuleCard: View {
    let rule: GenusRule
    let word: Word

    private var isException: Bool { !word.genera.contains(rule.gender ?? .der) }

    var body: some View {
        let gender = rule.gender ?? .der
        let wordGender = word.genera.first ?? gender
        VStack(alignment: .leading, spacing: 6) {
            if isException {
                Label("Ausnahme: \(word.article) \(word.lemma)", systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(wordGender.text)
                Text(rule.isTopic
                     ? "\(rule.titel): Die meisten Wörter sind „\(rule.genus)“. „\(word.lemma)“ ist eine Ausnahme: „\(word.article)“."
                     : "\(rule.titel): Die meisten Wörter sind „\(rule.genus)“. „\(word.lemma)“ gehört nicht dazu und ist „\(word.article)“.")
                    .font(.footnote)
                    .foregroundStyle(.primary)
                Text("Regel: " + rule.erklaerung)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                Label("Regel: \(rule.titel) → \(rule.genus)", systemImage: "lightbulb.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(gender.text)
                Text(rule.erklaerung)
                    .font(.footnote)
                    .foregroundStyle(.primary)
                if !rule.beispiele.isEmpty {
                    Text("Beispiele: " + rule.beispiele.prefix(2).joined(separator: ", "))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill((isException ? wordGender : gender).fill))
    }
}
