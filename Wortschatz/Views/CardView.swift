import SwiftUI

/// Visual study card.
/// Front: neutral colour so noun gender is not given away, topic + word-type cues,
/// syllable stress highlight, and optional preposition/translation hints.
/// Back: gender-tinted frame, article pills, structured grammar & example blocks, and German audio.
struct CardView: View {
    let word: Word
    let revealed: Bool
    /// Shows the verb's preposition on the front as a hint.
    var prepositionHint = false
    /// Shows the Spanish translation hint (counts the card as not known).
    var translationHint = false
    /// Shows the Spanish meaning on the front for free, because another entry has the same spelling
    /// (e.g. *der See* / *die See*). Never counts as "not known".
    var showsMeaning = false
    /// True when the card was already counted wrong (e.g. failed noun check).
    var alreadyFailed = false
    /// Called when the user taps the „Übersetzung“ hint button.
    var onRevealTranslation: (() -> Void)? = nil
    /// False when the screen title already shows the topic (saves a row).
    var showsTopic = true

    @ScaledMetric(relativeTo: .largeTitle) private var lemmaFontSize: CGFloat = 32
    @State private var speech = SpeechService()

    private var accent: Color {
        guard revealed, let first = word.genera.first else { return .secondary }
        return first.color
    }

    private var cardBackgroundFill: Color {
        if revealed, let first = word.genera.first {
            return first.fill.opacity(0.32)
        }
        return Color.clear
    }

    private var lemmaText: AttributedString {
        let display = word.displayLemma
        let prefix = display.hasSuffix(word.lemma) ? String(display.dropLast(word.lemma.count)) : ""
        return Syllables.attributed(
            prefix: prefix,
            lemma: word.lemma,
            stress: word.stressSyllable,
            fontSize: lemmaFontSize
        )
    }

    private var hasStressMark: Bool {
        Syllables.stressedSyllable(in: word.lemma, stress: word.stressSyllable) != nil
    }

    /// Speaks only the lemma on the front of a noun card so the article isn't revealed by audio.
    private var spokenWordText: String {
        if revealed && word.isNoun && !word.article.isEmpty {
            let mainArticle = word.genera.first?.rawValue ?? word.article
            return "\(mainArticle) \(word.lemma)"
        }
        return word.lemma
    }

    var body: some View {
        VStack(spacing: 8) {
            headerBar

            if showsTopic, !word.topic.isEmpty {
                TopicChip(topic: word.topic)
            }

            Spacer(minLength: 4)

            if revealed, word.isNoun {
                HStack(spacing: 6) {
                    ForEach(word.genera, id: \.self) { ArticleTag(genus: $0) }
                }
                .transition(.scale.combined(with: .opacity))
            }

            // Lemma with stressed syllable underlined
            Text(lemmaText)
                .font(.system(size: lemmaFontSize, weight: hasStressMark ? .semibold : .bold, design: .rounded))
                .foregroundStyle(revealed && word.isNoun ? (word.genera.first?.text ?? .primary) : .primary)
                .multilineTextAlignment(.center)
                .minimumScaleFactor(0.55)

            // Pronunciation row: IPA + audio button
            HStack(spacing: 10) {
                if revealed, !word.ipa.isEmpty {
                    Text("/\(word.ipa)/")
                        .font(.callout.monospaced())
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(Color(.tertiarySystemFill)))
                }

                SpeakButton(text: spokenWordText, speech: speech, label: revealed ? "Anhören" : nil)
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .controlSize(.small)
                    .tint(revealed ? accent : .accentColor)
            }

            if revealed {
                details
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            } else {
                frontHints
            }

            Spacer(minLength: 4)

            if word.hasTranslation {
                if showsMeaning {
                    meaningSection
                } else {
                    translationSection
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 240)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .fill(Color(.secondarySystemGroupedBackground))
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .fill(cardBackgroundFill)
            }
        )
        .overlay(
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .strokeBorder(accent.opacity(revealed ? 0.9 : 0.22), lineWidth: revealed ? 3.5 : 1)
        )
        .shadow(color: (revealed ? accent : .black).opacity(revealed ? 0.14 : 0.07), radius: 14, y: 6)
        .rotation3DEffect(.degrees(revealed ? 0 : 0.01), axis: (x: 0, y: 1, z: 0))
        .animation(.snappy, value: revealed)
        .animation(.snappy, value: prepositionHint)
        .animation(.snappy, value: translationHint)
        .onDisappear { speech.stop() }
    }

    // MARK: - Subviews

    private var headerBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: statusSymbol)
                    .foregroundStyle(statusColor)
                    .accessibilityHidden(true)
                StreakDots(streak: word.streak, isMastered: word.isMastered)
                Text(word.status.title)
                    .foregroundStyle(.secondary)
            }
            .font(.caption.weight(.medium))

            Spacer()

            WordTypeBadge(word: word)
            LevelBadge(level: word.level)
        }
    }

    @ViewBuilder
    private var frontHints: some View {
        VStack(spacing: 10) {
            if prepositionHint, !word.displayPreposition.isEmpty {
                prepositionCapsule
                    .transition(.scale.combined(with: .opacity))
            }
            Text(prompt)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
    }

    /// Free meaning for words spelled like another entry; the translated example appears once revealed.
    private var meaningSection: some View {
        VStack(spacing: 6) {
            Label(word.translationES, systemImage: "text.magnifyingglass")
                .font(.headline)
                .multilineTextAlignment(.center)

            if revealed, !word.exampleES.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text("„\(word.exampleES)“")
                    .font(.subheadline.italic())
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            Text("Gleiche Schreibweise, anderes Wort")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(.tertiarySystemFill))
        )
    }

    @ViewBuilder
    private var translationSection: some View {
        if translationHint {
            VStack(spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "translate")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(word.translationES)
                        .font(.headline)
                        .multilineTextAlignment(.center)
                }

                // Only reveal the translated example once the German example itself is visible.
                if revealed, !word.exampleES.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text("„\(word.exampleES)“")
                        .font(.subheadline.italic())
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }

                Text("automatisch, nicht geprüft")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color(.tertiarySystemFill))
            )
            .transition(.opacity.combined(with: .scale(scale: 0.96)))
        } else {
            VStack(spacing: 4) {
                Button {
                    onRevealTranslation?()
                } label: {
                    Label("Übersetzung", systemImage: "translate")
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .controlSize(.small)

                Text(alreadyFailed ? "Bereits als falsch gezählt" : "Zählt automatisch als nicht gewusst")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .transition(.opacity)
        }
    }

    private var prepositionCapsule: some View {
        Label(word.displayPreposition, systemImage: "link")
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(Capsule().fill(Color(.tertiarySystemFill)))
    }

    private var prompt: String {
        if word.isNoun {
            return AnswerChecker.asksPlural(word) ? "Wähle den Artikel und schreib den Plural." : "Wähle den Artikel."
        }
        if !word.forms.isEmpty { return "Welche Formen?" }
        return "Kennst du das Wort?"
    }

    @ViewBuilder
    private var details: some View {
        VStack(spacing: 8) {
            if word.isNoun || !word.forms.isEmpty || !word.displayPreposition.isEmpty {
                VStack(spacing: 6) {
                    if word.isNoun {
                        pluralLine
                    }
                    if !word.forms.isEmpty {
                        formsRow
                    }
                    if !word.displayPreposition.isEmpty {
                        prepositionCapsule
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color(.tertiarySystemGroupedBackground))
                )
            }

            if !word.example.isEmpty {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "quote.opening")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.top, 3)

                    Text(word.example)
                        .font(.subheadline)
                        .foregroundStyle(.primary)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    SpeakButton(text: word.example, speech: speech)
                        .font(.subheadline)
                        .buttonStyle(.borderless)
                        .foregroundStyle(accent)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color(.tertiarySystemGroupedBackground))
                )
            }
        }
    }

    private var formsRow: some View {
        let parts = word.forms
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                ForEach(parts, id: \.self) { part in
                    Text(part)
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(Color(.secondarySystemGroupedBackground)))
                }
            }
            Text(word.forms)
                .font(.headline)
                .multilineTextAlignment(.center)
        }
    }

    @ViewBuilder
    private var pluralLine: some View {
        switch word.pluralKind {
        case .regular:
            HStack(spacing: 6) {
                Text("Plural:")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Text("die")
                    .foregroundStyle(Genus.die.text)
                    .fontWeight(.semibold)
                Text(word.plural)
                    .fontWeight(.semibold)
                if !word.pluralNotation.isEmpty {
                    Text(word.pluralNotation)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Genus.die.text)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Genus.die.fill))
                }
            }
            .font(.title3)
        case .onlyPlural:
            Label("nur Plural", systemImage: "square.stack.fill")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
        case .onlySingular:
            Label("nur Singular", systemImage: "1.circle.fill")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
        case .unknown:
            Text("Plural: –")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }

    private var statusSymbol: String {
        switch word.status {
        case .neu: "sparkle"
        case .lernend: "arrow.triangle.2.circlepath"
        case .gemeistert: "checkmark.seal.fill"
        }
    }

    private var statusColor: Color {
        switch word.status {
        case .neu: .secondary
        case .lernend: .orange
        case .gemeistert: .green
        }
    }
}

#Preview("Nomen (aufgedeckt)") {
    let word: Word = {
        var r = WordRecord(lemma: "Abfahrt", article: "die", level: "A1")
        r.plural = "Abfahrten"
        r.pluralNotation = "-en"
        r.pluralCheck = "ok"
        r.ipa = "ˈapˌfaːrt"
        r.stressSyllable = 1
        r.topic = "Reisen und Verkehr"
        r.example = "Es bleiben uns noch zwanzig Minuten bis zur Abfahrt."
        r.translationES = "salida"
        r.exampleES = "Todavía nos quedan veinte minutos hasta la salida."
        let w = Word(record: r, sortIndex: 0)
        w.streak = 3
        w.status = .lernend
        return w
    }()
    ScrollView {
        CardView(word: word, revealed: true, translationHint: true)
            .padding()
    }
    .background(Color(.systemGroupedBackground))
}
