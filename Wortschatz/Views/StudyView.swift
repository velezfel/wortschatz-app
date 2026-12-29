import SwiftData
import SwiftUI

struct StudyView: View {
    let mode: StudyMode

    @Query(filter: #Predicate<Word> { $0.inCurrentList }, sort: \Word.sortIndex)
    private var allWords: [Word]

    @State private var current: Word?
    @State private var revealed = false
    @State private var sessionRight = 0
    @State private var sessionWrong = 0

    // Noun answer
    @State private var chosenArticle: Genus?
    @State private var pluralInput = ""
    @State private var showPluralHint = false
    @State private var nounResult: NounCheck?
    @FocusState private var pluralFocused: Bool

    // Verb hint and conjugation sheet
    @State private var showPrepositionHint = false
    @State private var usedTranslationHint = false
    @State private var conjugationWord: Word?

    @Environment(\.syncService) private var syncService
    @Environment(\.sessionTimer) private var sessionTimer

    /// Tagestraining only: the day's fixed selection, loaded on appear.
    @State private var dailyKeys: Set<String>?
    /// Tagestraining only: shows the celebration the moment the day's training is completed.
    @State private var showCelebration = false
    /// Tagestraining only: the day the selection belongs to (also after midnight) and its review setting.
    @State private var dailyDate = Date.now
    @State private var reviewAfterDays = DailyTraining.defaultReviewAfterDays
    /// Tagestraining only: mastered words still to be reviewed, and whether the day is completed.
    @State private var dueCount = 0
    @State private var dailyComplete = false
    /// Keys of the last cards shown, so they are not repeated right away.
    @State private var recentKeys: [String] = []

    @Environment(\.dismiss) private var dismiss

    private var isDailyMode: Bool {
        if case .daily = mode { true } else { false }
    }

    // Cached derived data: filtering ~3000 SwiftData objects in `body` made every
    // keystroke and tap slow, so these are rebuilt only on appear and after each answer.

    /// This mode's words.
    @State private var words: [Word] = []
    /// Progress of `words`, for the session bar.
    @State private var counts = ProgressCounts()
    /// Lemmas shared by several entries (computed over the whole list, not just this mode's words).
    @State private var ambiguousLemmas: Set<String> = []

    private func refreshWords() {
        if isDailyMode {
            if let dailyKeys {
                words = allWords.filter { dailyKeys.contains($0.key) }
            } else {
                words = []
            }
        } else {
            words = allWords.filter(mode.includes)
        }
        counts = ProgressCounts(words)
        if isDailyMode {
            dueCount = DailyTraining.dueCount(words, afterDays: reviewAfterDays, today: dailyDate)
            dailyComplete = DailyTraining.isComplete(words, afterDays: reviewAfterDays, today: dailyDate)
        }
    }

    /// In topic mode the screen title is already the topic.
    private var isTopicMode: Bool {
        if case .topic = mode { true } else { false }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                if let current {
                    CardView(word: current,
                             revealed: revealed,
                             prepositionHint: showPrepositionHint,
                             translationHint: usedTranslationHint,
                             showsMeaning: ambiguousLemmas.contains(current.lemma),
                             alreadyFailed: nounResult?.isCorrect == false,
                             onRevealTranslation: { revealTranslation(for: current) },
                             showsTopic: !isTopicMode)
                        .id(current.key)
                        .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity),
                                                removal: .move(edge: .leading).combined(with: .opacity)))

                    if current.isNoun {
                        nounPanel(for: current)
                    } else {
                        otherPanel(for: current)
                    }
                } else {
                    ContentUnavailableView("Keine Wörter",
                                           systemImage: "tray",
                                           description: Text("In diesem Modus gibt es noch keine Wörter."))
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
        }
        // Everything fits on a phone screen: only scrolls when it really doesn't (e.g. very large text).
        .scrollBounceBehavior(.basedOnSize)
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .top, spacing: 0) {
            sessionBar
                .padding(.horizontal)
                .padding(.vertical, 6)
                .background(Color(.systemGroupedBackground))
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let current {
                actionBar(for: current)
                    .padding(.horizontal)
                    .padding(.vertical, 6)
                    .background(Color(.systemGroupedBackground))
            }
        }
        .background(Color(.systemGroupedBackground))
        .overlay {
            if showCelebration {
                DailyCelebrationView(wordCount: counts.total,
                                     minutesToday: sessionTimer?.log.minutes(on: .now) ?? 0,
                                     sessionRight: sessionRight,
                                     onContinue: { withAnimation(.easeOut(duration: 0.25)) { showCelebration = false } },
                                     onFinish: { showCelebration = false; dismiss() })
                    .transition(.opacity)
            }
        }
        .navigationBarBackButtonHidden(showCelebration)
        .navigationTitle(mode.title)
        .navigationBarTitleDisplayMode(.inline)
        // Frees the space of the tab bar while studying; the back button returns to the tabs.
        .toolbar(.hidden, for: .tabBar)
        .toolbar { SessionTimerToolbar() }
        .onAppear {
            sessionTimer?.beginPractice()
            if isDailyMode, dailyKeys == nil {
                let log = sessionTimer?.log ?? PracticeLog()
                dailyDate = .now
                reviewAfterDays = DailyTraining.config().reviewAfterDays
                let keys = DailyTraining.keys(for: dailyDate, words: allWords, log: log)
                if !keys.isEmpty { dailyKeys = Set(keys) }
            }
            ambiguousLemmas = Word.ambiguousLemmas(in: allWords)
            refreshWords()
            if current == nil { next() }
        }
        // The list changed under us (import or cloud restore finished): rebuild the caches.
        .onChange(of: allWords.count) {
            ambiguousLemmas = Word.ambiguousLemmas(in: allWords)
            refreshWords()
        }
        .onDisappear { sessionTimer?.endPractice() }
        .sensoryFeedback(.selection, trigger: chosenArticle)
        .sensoryFeedback(.success, trigger: sessionRight)
        .sensoryFeedback(.error, trigger: sessionWrong)
        .sheet(item: $conjugationWord) { word in
            ConjugationView(word: word)
                .presentationDetents([.medium, .large])
                .presentationBackground(Color(.systemGroupedBackground))
        }
    }

    @ViewBuilder
    private func actionBar(for word: Word) -> some View {
        if word.isNoun {
            if nounResult != nil {
                primaryButton("Weiter", symbol: "arrow.right", color: .accentColor) { next() }
            } else {
                // Sits right above the keyboard: has to be held so a stray tap doesn't submit.
                HoldToConfirmButton(title: "Prüfen", symbol: "checkmark.circle", color: .accentColor,
                                    enabled: chosenArticle != nil) { check(word) }
            }
        } else if revealed {
            VStack(spacing: 8) {
                if usedTranslationHint {
                    Label("Übersetzung genutzt – zählt als nicht gewusst", systemImage: "info.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                HStack(spacing: 12) {
                    primaryButton("Nicht gewusst", symbol: "xmark", color: .red) {
                        record(word, correct: false); next()
                    }
                    if !usedTranslationHint {
                        HoldToConfirmButton(title: "Gewusst", symbol: "checkmark", color: .green) {
                            record(word, correct: true); next()
                        }
                    }
                }
            }
        } else {
            primaryButton("Aufdecken", symbol: "eye", color: .accentColor) { revealed = true }
        }
    }

    private var sessionBar: some View {
        VStack(spacing: 6) {
            HStack(spacing: 10) {
                HStack(spacing: 4) {
                    Image(systemName: "checkmark.circle.fill")
                    Text("\(sessionRight)")
                }
                .foregroundStyle(.green)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Capsule().fill(Color.green.opacity(0.14)))

                HStack(spacing: 4) {
                    Image(systemName: "xmark.circle.fill")
                    Text("\(sessionWrong)")
                }
                .foregroundStyle(.red)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Capsule().fill(Color.red.opacity(0.14)))

                Spacer()

                if isDailyMode, dailyComplete {
                    Image(systemName: "star.fill")
                        .foregroundStyle(.yellow)
                        .accessibilityLabel("Tagestraining geschafft")
                }

                Text(isDailyMode && dueCount > 0
                     ? "\(counts.mastered)/\(counts.total) gemeistert · \(dueCount) fällig"
                     : "\(counts.mastered)/\(counts.total) gemeistert")
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
            }
            .font(.subheadline.weight(.semibold))

            SegmentedProgressBar(mastered: counts.mastered, learning: counts.learning, total: counts.total, height: 5)
        }
    }

    // MARK: Nouns: choose the article, type the plural

    @ViewBuilder
    private func nounPanel(for word: Word) -> some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                ForEach(Genus.allCases, id: \.self) { genus in
                    articleButton(genus, word: word)
                }
            }

            if AnswerChecker.asksPlural(word) {
                pluralField(for: word)
            }

            if let nounResult {
                resultBanner(result: nounResult, usedTranslation: usedTranslationHint)
                // Shown after every check, right or wrong: it reinforces the rule,
                // and the card itself warns when the word is an exception.
                if let rule = GenusRuleService.rule(for: word) {
                    GenusRuleCard(rule: rule, word: word)
                }
            }
        }
    }

    private func articleButton(_ genus: Genus, word: Word) -> some View {
        let selected = chosenArticle == genus
        let isRight = word.genera.contains(genus)
        let checked = nounResult != nil
        return Button {
            guard !checked else { return }
            chosenArticle = genus
        } label: {
            HStack(spacing: 5) {
                Image(systemName: genus.symbol)
                    .accessibilityHidden(true)
                Text(genus.rawValue)
                if checked, isRight { Image(systemName: "checkmark").accessibilityLabel("richtig") }
                if checked, selected, !isRight { Image(systemName: "xmark").accessibilityLabel("falsch") }
            }
            .font(.headline)
            .frame(maxWidth: .infinity, minHeight: 42)
            .foregroundStyle(selected || (checked && isRight) ? .white : genus.text)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(selected || (checked && isRight) ? genus.color : genus.fill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(selected && !checked ? genus.text.opacity(0.5) : .clear, lineWidth: 2)
            )
            .scaleEffect(selected && !checked ? 1.03 : 1.0)
            .opacity(checked && !selected && !isRight ? 0.35 : 1)
            .animation(.snappy(duration: 0.2), value: selected)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder
    private func pluralField(for word: Word) -> some View {
        let checked = nounResult != nil
        let pluralRight = nounResult?.pluralCorrect ?? false
        let borderColor: Color = if checked {
            pluralRight ? .green : .red
        } else if pluralFocused {
            .accentColor
        } else {
            .clear
        }

        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("die")
                    .fontWeight(.semibold)
                    .foregroundStyle(Genus.die.text)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Genus.die.fill))

                TextField("Plural eingeben", text: $pluralInput)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($pluralFocused)
                    .submitLabel(.done)
                    .onSubmit { if chosenArticle != nil, !checked { check(word) } }
                    .disabled(checked)

                if checked {
                    Image(systemName: pluralRight ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .foregroundStyle(pluralRight ? .green : .red)
                        .accessibilityLabel(pluralRight ? "richtig" : "falsch")
                } else if !word.pluralNotation.isEmpty {
                    if word.allowsPluralHint {
                        Button {
                            withAnimation(.snappy) { showPluralHint.toggle() }
                        } label: {
                            Image(systemName: showPluralHint ? "lightbulb.fill" : "lightbulb")
                                .foregroundStyle(showPluralHint ? .orange : .secondary)
                        }
                        .accessibilityLabel("Hinweis")
                    } else {
                        // 4th and 5th try before mastery: no hint.
                        Image(systemName: "lightbulb.slash")
                            .foregroundStyle(.tertiary)
                            .accessibilityLabel("Kein Hinweis, fast gemeistert")
                    }
                }
            }
            .font(.title3)
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color(.secondarySystemGroupedBackground))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(borderColor, lineWidth: checked || pluralFocused ? 2 : 0)
            )

            if showPluralHint, !checked, word.allowsPluralHint {
                Label("Muster: \(word.pluralNotation)", systemImage: "lightbulb.fill")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(Color.orange.opacity(0.12)))
                    .transition(.opacity.combined(with: .scale(scale: 0.95)))
            }

            if checked, !pluralRight {
                HStack(spacing: 8) {
                    Text(pluralInput.isEmpty ? "Keine Eingabe" : pluralInput)
                        .strikethrough()
                        .foregroundStyle(.red)
                    Image(systemName: "arrow.right")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("die \(word.plural)")
                        .fontWeight(.semibold)
                        .foregroundStyle(.green)
                    if !word.pluralNotation.isEmpty {
                        Text(word.pluralNotation)
                            .font(.caption.weight(.bold))
                            .foregroundStyle(Genus.die.text)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Genus.die.fill))
                    }
                }
                .font(.subheadline)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.red.opacity(0.08))
                )
            }
        }
    }

    private func resultBanner(result: NounCheck, usedTranslation: Bool) -> some View {
        let countedCorrect = result.isCorrect && !usedTranslation
        let title: String = if countedCorrect {
            "Richtig!"
        } else if result.isCorrect && usedTranslation {
            "Übersetzung genutzt – als nicht gewusst gezählt"
        } else if !result.articleCorrect && result.pluralCorrect == false {
            "Artikel & Plural falsch"
        } else if !result.articleCorrect {
            "Artikel falsch"
        } else {
            "Plural falsch"
        }

        let color: Color = countedCorrect ? .green : .red
        let symbol = countedCorrect ? "hand.thumbsup.fill" : "arrow.uturn.backward"

        return Label(title, systemImage: symbol)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 14)
            .padding(.vertical, 5)
            .background(Capsule().fill(color.opacity(0.12)))
            .multilineTextAlignment(.center)
    }

    private func check(_ word: Word) {
        let result = AnswerChecker.check(word, article: chosenArticle, plural: pluralInput)
        pluralFocused = false
        record(word, correct: result.isCorrect)
        withAnimation(.snappy) {
            nounResult = result
            revealed = true
        }
    }

    // MARK: Other words: reveal and self-assess, preposition as a hint

    @ViewBuilder
    private func otherPanel(for word: Word) -> some View {
        VStack(spacing: 12) {
            if !revealed, !word.displayPreposition.isEmpty, !showPrepositionHint {
                Button {
                    showPrepositionHint = true
                } label: {
                    Label("Präposition zeigen", systemImage: "lightbulb")
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
            }

            if revealed, word.isVerb {
                Button {
                    conjugationWord = word
                } label: {
                    Label("Konjugation ansehen", systemImage: "tablecells")
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
            }
        }
    }

    // MARK: Shared

    private func primaryButton(_ title: String, symbol: String, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .frame(maxWidth: .infinity, minHeight: 34)
        }
        .buttonStyle(.borderedProminent)
        .tint(color)
        .controlSize(.large)
    }

    private func revealTranslation(for word: Word) {
        guard !usedTranslationHint, word.hasTranslation else { return }
        let alreadyCheckedCorrect = nounResult?.isCorrect == true
        withAnimation(.snappy) {
            usedTranslationHint = true
        }
        if alreadyCheckedCorrect {
            sessionRight = max(0, sessionRight - 1)
            record(word, correct: false)
        }
    }

    private func record(_ word: Word, correct: Bool) {
        let countsAsCorrect = correct && !usedTranslationHint
        word.record(correct: correct, usedTranslation: usedTranslationHint)
        if countsAsCorrect { sessionRight += 1 } else { sessionWrong += 1 }
        syncService?.scheduleDebouncedSync()
        sessionTimer?.flush()
        sessionTimer?.log.recordMastered(total: allWords.filter(\.isMastered).count, on: .now)
        refreshWords()
        if isDailyMode, dailyComplete, sessionTimer?.log.markTrainingDone(on: .now) == true {
            celebrate()
        }
    }

    /// Waits a moment so the last answer's result ("Richtig!") can be seen, then celebrates.
    private func celebrate() {
        pluralFocused = false
        Task {
            try? await Task.sleep(for: .milliseconds(700))
            withAnimation(.easeOut(duration: 0.3)) { showCelebration = true }
        }
    }

    private func pickStats(for word: Word) -> PickStats {
        var stats = word.pickStats
        if isDailyMode, stats.isMastered {
            stats.isDue = DailyTraining.isDue(lastSeen: word.lastSeen, afterDays: reviewAfterDays, today: dailyDate)
        }
        return stats
    }

    private func next() {
        var rng = SystemRandomNumberGenerator()
        // Leave at least one word to choose from in very small lists.
        let recent = Set(recentKeys.suffix(min(WordPicker.recentWindow, max(words.count - 1, 0))))
        let picked = WordPicker.pick(from: words,
                                     stats: pickStats(for:),
                                     avoiding: { recent.contains($0.key) },
                                     shares: isDailyMode ? .daily : .standard,
                                     using: &rng)
        if let picked {
            recentKeys = Array((recentKeys + [picked.key]).suffix(WordPicker.recentWindow))
        }
        withAnimation(.snappy) {
            revealed = false
            chosenArticle = nil
            pluralInput = ""
            showPluralHint = false
            nounResult = nil
            showPrepositionHint = false
            usedTranslationHint = false
            current = picked
        }
    }
}
/// A prominent button that only fires after being held for `duration` seconds.
/// While held, a darker layer sweeps across it from left to right; releasing early resets it.
private struct HoldToConfirmButton: View {
    static let defaultDuration: Double = 1.5

    let title: String
    let symbol: String
    let color: Color
    var enabled = true
    var duration = Self.defaultDuration
    let action: () -> Void

    @State private var progress: CGFloat = 0

    var body: some View {
        // Drawn as a regular prominent button, but the touch is handled by the long press below
        // (a Button would swallow it and fire on a plain tap).
        Button {} label: {
            Label(title, systemImage: symbol)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .frame(maxWidth: .infinity, minHeight: 34)
        }
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.capsule)
        .tint(color)
        .controlSize(.large)
        .disabled(!enabled)
        .allowsHitTesting(false)
        .overlay {
            Rectangle()
                .fill(.black.opacity(0.3))
                .scaleEffect(x: progress, y: 1, anchor: .leading)
                .clipShape(Capsule())
                .allowsHitTesting(false)
        }
        .contentShape(Capsule())
        .onLongPressGesture(minimumDuration: duration, maximumDistance: 30) {
            guard enabled else { return }
            progress = 0
            action()
        } onPressingChanged: { pressing in
            guard enabled else { return }
            if pressing {
                withAnimation(.linear(duration: duration)) { progress = 1 }
            } else {
                withAnimation(.easeOut(duration: 0.2)) { progress = 0 }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Gedrückt halten")
        // VoiceOver: a double tap is enough, there is no stray-tap risk there.
        .accessibilityAction { if enabled { action() } }
    }
}

