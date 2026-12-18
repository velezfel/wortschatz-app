import Charts
import SwiftData
import SwiftUI

struct StatsView: View {
    @Query(filter: #Predicate<Word> { $0.inCurrentList }, sort: \Word.sortIndex)
    private var words: [Word]

    @State private var selectedWord: Word?

    private var hardest: [Word] {
        words.filter { $0.wrongCount > 0 }
            .sorted { $0.wrongCount > $1.wrongCount }
            .prefix(15)
            .map { $0 }
    }

    var body: some View {
        NavigationStack {
            List {
                Section("Gesamt") {
                    overviewCard
                        .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16))
                }

                Section("Nach Niveau") {
                    ForEach(StudyMode.levels, id: \.self) { level in
                        levelRow(level: level, words: words.filter { $0.level == level })
                    }
                }

                Section {
                    if hardest.isEmpty {
                        Label("Noch keine Fehler.", systemImage: "checkmark.seal")
                            .foregroundStyle(.secondary)
                    } else {
                        NavigationLink(value: StudyMode.hardest) {
                            Label("Schwierigste Wörter üben", systemImage: "flame.fill")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.orange)
                        }

                        ForEach(hardest) { word in
                            Button {
                                selectedWord = word
                            } label: {
                                hardestRow(word)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                } header: {
                    Text("Schwierigste Wörter")
                }
            }
            .navigationTitle("Statistik")
            .navigationDestination(for: StudyMode.self) { StudyView(mode: $0) }
            .toolbar { SessionTimerToolbar() }
            .sheet(item: $selectedWord) { word in
                WordPreviewSheet(word: word)
            }
        }
    }

    // MARK: - Donut & KPI Grid

    private struct Slice: Identifiable {
        let id: String
        let title: String
        let count: Int
        let color: Color
    }

    private var overviewCard: some View {
        let mastered = words.filter(\.isMastered).count
        let learning = words.filter { $0.status == .lernend }.count
        let newCount = words.filter { $0.status == .neu }.count
        let withErrors = words.filter { $0.wrongCount > 0 }.count
        let total = max(words.count, 1)
        let percent = Int((Double(mastered) / Double(total) * 100).rounded())

        let slices: [Slice] = [
            Slice(id: "mastered", title: "Gemeistert", count: mastered, color: .green),
            Slice(id: "learning", title: "Lernend", count: learning, color: .orange),
            Slice(id: "new", title: "Neu", count: newCount, color: Color(.systemGray4)),
        ].filter { $0.count > 0 }

        return VStack(spacing: 16) {
            HStack(spacing: 20) {
                ZStack {
                    if slices.isEmpty {
                        Circle()
                            .stroke(Color(.tertiarySystemFill), lineWidth: 16)
                    } else {
                        Chart(slices) { slice in
                            SectorMark(
                                angle: .value("Anzahl", slice.count),
                                innerRadius: .ratio(0.64),
                                angularInset: 2
                            )
                            .cornerRadius(4)
                            .foregroundStyle(slice.color)
                        }
                    }

                    VStack(spacing: 1) {
                        Text("\(percent)%")
                            .font(.title3.weight(.bold).monospacedDigit())
                        Text("\(words.count)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(width: 112, height: 112)

                VStack(alignment: .leading, spacing: 8) {
                    kpiRow(title: "Gemeistert", value: mastered, color: .green, symbol: "checkmark.seal.fill")
                    kpiRow(title: "Lernend", value: learning, color: .orange, symbol: "arrow.triangle.2.circlepath")
                    kpiRow(title: "Neu", value: newCount, color: .secondary, symbol: "sparkle")
                    kpiRow(title: "Mit Fehlern", value: withErrors, color: .red, symbol: "exclamationmark.circle.fill")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func kpiRow(title: String, value: Int, color: Color, symbol: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.caption)
                .foregroundStyle(color)
                .frame(width: 16)
            Text(title)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Spacer()
            Text(value, format: .number)
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundStyle(color == .secondary ? .primary : color)
        }
    }

    // MARK: - Level Rows

    private func levelRow(level: String, words: [Word]) -> some View {
        let mastered = words.filter(\.isMastered).count
        let learning = words.filter { $0.status == .lernend }.count
        let errors = words.filter { $0.wrongCount > 0 }.count

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                LevelBadge(level: level)
                Text("\(mastered) von \(words.count) gemeistert")
                Spacer()
                if errors > 0 {
                    Label("\(errors)", systemImage: "xmark.circle.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.red)
                }
            }
            .font(.subheadline)

            SegmentedProgressBar(mastered: mastered, learning: learning, total: words.count, height: 7)
        }
        .padding(.vertical, 4)
    }

    // MARK: - Hardest Word Row

    private func hardestRow(_ word: Word) -> some View {
        HStack(spacing: 8) {
            if let genus = word.genera.first {
                Image(systemName: genus.symbol)
                    .foregroundStyle(genus.text)
                    .accessibilityHidden(true)
            }
            Text(word.isNoun ? "\(word.article) \(word.lemma)" : word.displayLemma)
                .fontWeight(.medium)
            Spacer()
            Label("\(word.wrongCount)", systemImage: "xmark")
                .foregroundStyle(.red)
            Label("\(word.correctCount)", systemImage: "checkmark")
                .foregroundStyle(.green)
            LevelBadge(level: word.level)
        }
        .font(.subheadline)
    }
}

/// Interactive detail modal when tapping a difficult word in Statistik.
private struct WordPreviewSheet: View {
    let word: Word

    @Environment(\.dismiss) private var dismiss
    @State private var showTranslation = true
    @State private var showConjugation = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    CardView(
                        word: word,
                        revealed: true,
                        translationHint: showTranslation && word.hasTranslation,
                        onRevealTranslation: { showTranslation = true }
                    )

                    if word.isVerb {
                        Button {
                            showConjugation = true
                        } label: {
                            Label("Konjugation ansehen", systemImage: "tablecells")
                        }
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                    }
                }
                .padding()
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle(word.displayLemma)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") { dismiss() }
                }
            }
            .sheet(isPresented: $showConjugation) {
                ConjugationView(word: word)
                    .presentationDetents([.medium, .large])
                    .presentationBackground(Color(.systemGroupedBackground))
            }
        }
    }
}
