import SwiftData
import SwiftUI

/// Key verb forms grouped visually by tense/mood, with audio playback and auxiliary verb badges.
struct ConjugationView: View {
    let word: Word

    @Environment(\.dismiss) private var dismiss
    @Environment(\.syncService) private var syncService
    @State private var loading = false
    @State private var errorText: String?
    @State private var speech = SpeechService()

    var body: some View {
        NavigationStack {
            List {
                if let entries = word.conjugation, !entries.isEmpty {
                    let groups = grouped(entries)
                    ForEach(groups, id: \.title) { group in
                        Section(group.title) {
                            ForEach(group.entries, id: \.self) { entry in
                                conjugationRow(entry)
                            }
                        }
                    }

                    Section {
                        EmptyView()
                    } footer: {
                        Text("Quelle: \(ConjugationService.source)")
                    }
                } else if loading {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Wird geladen …").foregroundStyle(.secondary)
                    }
                } else if let errorText {
                    Section {
                        Label(errorText, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.secondary)
                        Button("Noch einmal versuchen") { Task { await load() } }
                    }
                }

                if !word.forms.isEmpty {
                    Section("Aus der Wortliste") {
                        HStack {
                            Text(word.forms)
                                .font(.subheadline.weight(.medium))
                            Spacer()
                            SpeakButton(text: word.forms, speech: speech)
                                .buttonStyle(.borderless)
                        }
                    }
                }
            }
            .navigationTitle(word.displayLemma)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") { dismiss() }
                }
            }
            .task {
                if word.conjugation == nil { await load() }
            }
            .onDisappear { speech.stop() }
        }
    }

    @ViewBuilder
    private func conjugationRow(_ entry: ConjugationEntry) -> some View {
        HStack(spacing: 10) {
            Text(entry.label)
                .foregroundStyle(.secondary)
            Spacer()
            if entry.label == "Hilfsverb" {
                let isSein = entry.value.lowercased().contains("sein")
                Text(entry.value)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(isSein ? Color.purple : Color.blue)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Capsule().fill((isSein ? Color.purple : Color.blue).opacity(0.14)))
            } else {
                Text(entry.value)
                    .fontWeight(.semibold)
                    .foregroundStyle(.primary)
                SpeakButton(text: entry.value, speech: speech)
                    .font(.subheadline)
                    .buttonStyle(.borderless)
                    .foregroundStyle(Color.accentColor)
            }
        }
    }

    private struct EntryGroup {
        let title: String
        let entries: [ConjugationEntry]
    }

    private func grouped(_ entries: [ConjugationEntry]) -> [EntryGroup] {
        let presens = entries.filter { $0.label.contains("Präsens") }
        let past = entries.filter {
            $0.label.contains("Präteritum") || $0.label.contains("Partizip") || $0.label == "Hilfsverb"
        }
        let other = entries.filter { entry in
            !presens.contains(entry) && !past.contains(entry)
        }
        return [
            EntryGroup(title: "Präsens", entries: presens),
            EntryGroup(title: "Vergangenheit & Perfekt", entries: past),
            EntryGroup(title: "Imperativ & Konjunktiv II", entries: other),
        ].filter { !$0.entries.isEmpty }
    }

    private func load() async {
        loading = true
        errorText = nil
        defer { loading = false }
        do {
            word.conjugation = try await ConjugationService.fetch(lemma: word.lemma)
            syncService?.scheduleDebouncedSync()
        } catch {
            errorText = error.localizedDescription
        }
    }
}
