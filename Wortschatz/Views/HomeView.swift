import SwiftData
import SwiftUI

/// Navigation value for the gender rules screen.
struct GenusRulesRoute: Hashable {}

struct HomeView: View {
    @Query(filter: #Predicate<Word> { $0.inCurrentList })
    private var words: [Word]

    @Environment(\.sessionTimer) private var sessionTimer
    // Read only so the Tagestraining subtitle refreshes when the settings change.
    @AppStorage(DailyTraining.learningCountKey) private var dailyLearningCount = DailyTraining.defaultCount
    @AppStorage(DailyTraining.masteredCountKey) private var dailyMasteredCount = DailyTraining.defaultCount
    @AppStorage(DailyTraining.levelsKey) private var dailyLevels = ""

    private var topics: [String] {
        Array(Set(words.map(\.topic).filter { !$0.isEmpty })).sorted()
    }

    private let topicColumns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12),
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    heroCard

                    dailyCard

                    genderLegend

                    genusRulesLink

                    levelsSection

                    topicsSection

                    wortartSection
                }
                .padding()
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Wortschatz")
            .toolbar { SessionTimerToolbar() }
            .navigationDestination(for: StudyMode.self) { StudyView(mode: $0) }
            .navigationDestination(for: GenusRulesRoute.self) { _ in GenusRulesView() }
        }
    }

    // MARK: - Hero

    private var heroCard: some View {
        let mastered = words.filter(\.isMastered).count
        let learning = words.filter { $0.status == .lernend }.count
        return NavigationLink(value: StudyMode.mix) {
            VStack(spacing: 16) {
                HStack(spacing: 16) {
                    MasteryRing(mastered: mastered, learning: learning, total: words.count, size: 68, lineWidth: 7)

                    VStack(alignment: .leading, spacing: 4) {
                        Text("Alles gemischt")
                            .font(.title3.weight(.bold))
                            .foregroundStyle(.primary)
                        Text("\(words.count) Wörter · \(mastered) gemeistert")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    Image(systemName: "play.circle.fill")
                        .font(.system(size: 36))
                        .foregroundStyle(Color.accentColor)
                }

                SegmentedProgressBar(mastered: mastered, learning: learning, total: words.count, height: 8)
            }
            .padding(18)
            .background(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(Color(.secondarySystemGroupedBackground))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(Color.accentColor.opacity(0.18), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Tagestraining

    /// e.g. "30 neue + 50 gemeisterte Wörter · A1, A2 – jeden Tag dieselben", from the settings.
    private var dailySubtitle: String {
        _ = (dailyLearningCount, dailyMasteredCount, dailyLevels)
        let config = DailyTraining.config()
        let counts = [
            config.learningCount > 0 ? "\(config.learningCount) neue" : nil,
            config.masteredCount > 0 ? "\(config.masteredCount) gemeisterte" : nil,
        ].compactMap { $0 }.joined(separator: " + ")
        let levels = config.levels.joined(separator: ", ")
        return "\(counts) Wörter · \(levels) – jeden Tag dieselben"
    }

    private var dailyCard: some View {
        let done = sessionTimer?.log.trainingDone(on: .now) ?? false
        return NavigationLink(value: StudyMode.daily) {
            HStack(spacing: 14) {
                Image(systemName: done ? "star.fill" : "star")
                    .font(.title2)
                    .foregroundStyle(done ? Color.yellow : Color.accentColor)
                    .frame(width: 40)

                VStack(alignment: .leading, spacing: 3) {
                    Text("Tagestraining")
                        .font(.headline)
                        .foregroundStyle(.primary)
                    Text(done ? "Geschafft! Heute alle gemeistert." : dailySubtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(16)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color(.secondarySystemGroupedBackground))
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Gender visual legend

    private var genderLegend: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Artikel-System")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)

            HStack(spacing: 10) {
                ForEach(Genus.allCases, id: \.self) { genus in
                    HStack(spacing: 6) {
                        Image(systemName: genus.symbol)
                            .font(.caption)
                        Text(genus.rawValue)
                            .font(.subheadline.weight(.semibold))
                    }
                    .foregroundStyle(genus.text)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(genus.fill)
                    )
                }
            }
        }
    }

    // MARK: - Genusregeln

    private var genusRulesLink: some View {
        NavigationLink(value: GenusRulesRoute()) {
            HStack(spacing: 12) {
                Image(systemName: "lightbulb.fill")
                    .foregroundStyle(.orange)
                    .frame(width: 32)
                Text("Genusregeln")
                    .font(.headline)
                    .foregroundStyle(.primary)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color(.secondarySystemGroupedBackground))
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Levels

    private var levelsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Nach Niveau")
                .font(.headline)

            HStack(spacing: 10) {
                ForEach(StudyMode.levels, id: \.self) { level in
                    let group = words.filter { $0.level == level }
                    let mastered = group.filter(\.isMastered).count
                    let learning = group.filter { $0.status == .lernend }.count

                    NavigationLink(value: StudyMode.level(level)) {
                        VStack(spacing: 10) {
                            LevelBadge(level: level)
                            MasteryRing(mastered: mastered, learning: learning, total: group.count, size: 50, lineWidth: 5)
                            Text("\(group.count)")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .fill(Color(.secondarySystemGroupedBackground))
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Niveau \(level), \(group.count) Wörter, \(mastered) gemeistert")
                }
            }
        }
    }

    // MARK: - Topics

    private var topicsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Nach Thema")
                .font(.headline)

            if topics.isEmpty {
                Label("Themen folgen bald.", systemImage: "square.grid.2x2")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
                    .background(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(Color(.secondarySystemGroupedBackground))
                    )
            } else {
                LazyVGrid(columns: topicColumns, spacing: 12) {
                    ForEach(topics, id: \.self) { topic in
                        topicCard(topic)
                    }
                }
            }
        }
    }

    // MARK: - Wortart

    /// Part-of-speech filter; hidden until the word list has Wortart values.
    @ViewBuilder
    private var wortartSection: some View {
        let counts = Dictionary(grouping: words.filter { !$0.wortart.isEmpty }, by: \.wortart)
        // Known classes first, in a fixed order; any unexpected value follows alphabetically.
        let known = StudyMode.wortarten.filter { counts[$0] != nil }
        let extra = counts.keys.filter { !StudyMode.wortarten.contains($0) }.sorted()
        let arten = known + extra

        if !arten.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("Nach Wortart")
                    .font(.headline)

                LazyVGrid(columns: topicColumns, spacing: 10) {
                    ForEach(arten, id: \.self) { art in
                        let group = counts[art] ?? []
                        NavigationLink(value: StudyMode.wortart(art)) {
                            HStack {
                                Text(art)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.8)
                                Spacer(minLength: 4)
                                Text("\(group.count)")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 12)
                            .background(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .fill(Color(.secondarySystemGroupedBackground))
                            )
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(art), \(group.count) Wörter")
                    }
                }
            }
        }
    }

    private func topicCard(_ topic: String) -> some View {
        let group = words.filter { $0.topic == topic }
        let mastered = group.filter(\.isMastered).count
        let learning = group.filter { $0.status == .lernend }.count
        let style = TopicStyle.style(for: topic)

        return NavigationLink(value: StudyMode.topic(topic)) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Image(systemName: style.symbol)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(style.color)
                        .frame(width: 32, height: 32)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(style.color.opacity(0.14)))

                    Spacer()

                    Text("\(group.count)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }

                Text(topic)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)

                Spacer(minLength: 0)

                SegmentedProgressBar(mastered: mastered, learning: learning, total: group.count, height: 5)
            }
            .padding(14)
            .frame(minHeight: 118)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color(.secondarySystemGroupedBackground))
            )
        }
        .buttonStyle(.plain)
    }
}

#Preview {
    HomeView()
        .modelContainer(for: Word.self, inMemory: true)
}
