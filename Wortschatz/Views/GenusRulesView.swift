import SwiftUI

/// Reference list of all gender rules, grouped by gender.
struct GenusRulesView: View {
    private let rules = GenusRuleService.rules

    var body: some View {
        List {
            ForEach(Genus.allCases, id: \.self) { genus in
                let group = rules.filter { $0.gender == genus }
                if !group.isEmpty {
                    Section {
                        ForEach(group) { rule in
                            NavigationLink(value: rule) { row(rule, genus) }
                        }
                    } header: {
                        Label(genus.rawValue, systemImage: genus.symbol).foregroundStyle(genus.text)
                    }
                }
            }
        }
        .navigationTitle("Genusregeln")
        .navigationDestination(for: GenusRule.self) { GenusRuleDetailView(rule: $0) }
    }

    private func row(_ rule: GenusRule, _ genus: Genus) -> some View {
        HStack {
            Text(rule.titel).font(.body.weight(.semibold))
            Spacer()
            Text(rule.verlaesslichkeit).font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct GenusRuleDetailView: View {
    let rule: GenusRule

    var body: some View {
        let gender = rule.gender ?? .der
        List {
            Section {
                Label("\(rule.genus) – \(rule.titel)", systemImage: gender.symbol)
                    .font(.headline)
                    .foregroundStyle(gender.text)
                Text(rule.erklaerung)
                Text("Verlässlichkeit: \(rule.verlaesslichkeit)").font(.footnote).foregroundStyle(.secondary)
            }
            if !rule.beispiele.isEmpty {
                Section(rule.isTopic ? "Wörter" : "Beispiele") { ForEach(rule.beispiele, id: \.self) { Text($0) } }
            }
            Section {
                if rule.ausnahmen.isEmpty {
                    Text(rule.isTopic ? "Keine Ausnahmen in der Liste." : "Keine Ausnahmen im Wortschatz.").foregroundStyle(.secondary)
                } else {
                    ForEach(rule.ausnahmen, id: \.self) { Text($0) }
                }
            } header: {
                Text("Ausnahmen")
            } footer: {
                if !rule.isTopic {
                    Text("\(rule.nAusnahmen) von \(rule.nWorter) Wörtern im Wortschatz")
                }
            }
            Section("Quellen") {
                ForEach(rule.quellen, id: \.url) { source in
                    if let url = URL(string: source.url) {
                        Link(source.name, destination: url)
                    }
                }
            }
        }
        .navigationTitle(rule.titel)
        .navigationBarTitleDisplayMode(.inline)
    }
}
