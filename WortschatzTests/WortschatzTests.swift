import Foundation
import SwiftData
import Testing
@testable import Wortschatz

/// Deterministic RNG so the statistical tests are reproducible.
struct SplitMix64: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

@MainActor
struct CSVParserTests {
    @Test func quotedFieldsAndCRLF() {
        let text = "\u{FEFF}lemma,forms\r\nabfahren,\"fährt ab, fuhr ab\"\r\nsagen,\"er sagt \"\"hallo\"\"\"\r\n"
        let rows = CSVParser.rows(text)
        #expect(rows.count == 3)
        #expect(rows[1] == ["abfahren", "fährt ab, fuhr ab"])
        #expect(rows[2] == ["sagen", "er sagt \"hallo\""])
    }

    @Test func recordsTolerateMissingAndExtraColumns() {
        let text = """
        Lemma,article,level,neue_spalte
        Arm,der,a1,x
        aber
        ,die,A1
        """
        let records = CSVParser.records(text).compactMap(WordRecord.init(row:))
        #expect(records.count == 2) // row without lemma is skipped
        #expect(records[0].lemma == "Arm")
        #expect(records[0].article == "der")
        #expect(records[0].level == "A1")
        #expect(records[0].plural == "")
        #expect(records[1].lemma == "aber")
        #expect(records[1].level == "")
    }
}

@MainActor
struct WordImporterTests {
    private func makeContext() throws -> ModelContext {
        let container = try ModelContainer(for: Word.self,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        return ModelContext(container)
    }

    private let csv = """
    lemma,article,plural,plural_notation,plural_check,forms,reflexive,preposition,level,example,example_level
    Arm,der,Arme,-e,ok,,,,A1,Mein Arm tut weh.,A1
    Band,der,Bände,¨-e,ok,,,,B1,,
    Band,die,Bands,-s,ok,,,,B1,,
    abfahren,,,,,"fährt ab, ist abgefahren",,,A1,,
    """

    @Test func importsAllRowsWithHomonyms() throws {
        let context = try makeContext()
        let result = try WordImporter.importCSV(csv, into: context)
        #expect(result.inserted == 4)
        let words = try context.fetch(FetchDescriptor<Word>())
        #expect(words.count == 4)
        let verb = try #require(words.first { $0.lemma == "abfahren" })
        #expect(verb.forms == "fährt ab, ist abgefahren")
        #expect(!verb.isNoun)
    }

    @Test func reimportKeepsProgressAndHidesRemovedWords() throws {
        let context = try makeContext()
        _ = try WordImporter.importCSV(csv, into: context)
        let arm = try #require(try context.fetch(FetchDescriptor<Word>()).first { $0.lemma == "Arm" })
        arm.record(correct: false)
        arm.record(correct: true)

        let newCSV = """
        lemma,article,plural,level,topic
        Arm,der,Arme,A1,Körper
        Bein,das,Beine,A1,Körper
        """
        let result = try WordImporter.importCSV(newCSV, into: context)
        #expect(result.inserted == 1)
        #expect(result.updated == 1)
        #expect(result.hidden == 3)
        #expect(arm.wrongCount == 1)
        #expect(arm.correctCount == 1)
        #expect(arm.topic == "Körper")
        #expect(arm.inCurrentList)
    }

    @Test func importsWortartByHeaderAndUpdatesOnReimport() throws {
        let context = try makeContext()
        // Columns are read by name, so their position doesn't matter; unknown ones (wortart_status) are ignored.
        let first = """
        lemma,wortart_status,article,level,wortart
        ab,"Claude, ungeprüft",,A1,Präposition
        Arm,,der,A1,Substantiv
        laufen,,,A1,
        """
        _ = try WordImporter.importCSV(first, into: context)
        let words = try context.fetch(FetchDescriptor<Word>())
        let ab = try #require(words.first { $0.lemma == "ab" })
        let laufen = try #require(words.first { $0.lemma == "laufen" })
        #expect(ab.wortart == "Präposition")
        #expect(laufen.wortart == "")
        #expect(StudyMode.wortart("Präposition").includes(ab))
        #expect(!StudyMode.wortart("Substantiv").includes(ab))

        ab.record(correct: true)
        let second = """
        lemma,article,level,wortart,wortart_status
        ab,,A1,Adverb,geprüft
        laufen,,A1,Verb,geprüft
        """
        _ = try WordImporter.importCSV(second, into: context)
        #expect(ab.wortart == "Adverb")
        #expect(laufen.wortart == "Verb")
        #expect(ab.correctCount == 1) // progress survives the update

        // A CSV without the columns leaves them empty.
        let record = try #require(WordRecord(row: ["lemma": "Haus"]))
        #expect(record.wortart == "")
    }

    @Test func bundledSampleParses() throws {
        let text = try #require(WordImporter.bundledCSV())
        let records = CSVParser.records(text).compactMap(WordRecord.init(row:))
        #expect(records.count > 20)
        #expect(records.allSatisfy { StudyMode.levels.contains($0.level) })
        // The bundled list (words_clean.csv) ships with translations.
        #expect(records.contains { !$0.translationES.isEmpty })
    }

    @Test func importsTranslationColumnsWithoutLosingProgress() throws {
        let context = try makeContext()
        let initialCSV = """
        lemma,article,plural,level,example,translation_es,example_es,translation_status
        ab, , ,A1,Die Fahrt kostet ab Hamburg 200 Euro.,"desde, a partir de",El viaje cuesta 200 euros desde Hamburgo.,automatica_no_verificada
        abfliegen,,,A1,,, ,
        """
        _ = try WordImporter.importCSV(initialCSV, into: context)
        let words = try context.fetch(FetchDescriptor<Word>())
        let ab = try #require(words.first { $0.lemma == "ab" })
        let abfliegen = try #require(words.first { $0.lemma == "abfliegen" })

        #expect(ab.translationES == "desde, a partir de")
        #expect(ab.exampleES == "El viaje cuesta 200 euros desde Hamburgo.")
        #expect(abfliegen.translationES == "")
        #expect(abfliegen.exampleES == "")

        for _ in 0..<Word.masteryStreak { ab.record(correct: true) }
        abfliegen.record(correct: false)
        #expect(ab.status == .gemeistert)
        #expect(ab.streak == Word.masteryStreak)

        let updatedCSV = """
        lemma,article,plural,level,example,translation_es,example_es,translation_status
        ab,,,A1,Die Fahrt kostet ab Hamburg 200 Euro.,desde,El viaje desde Hamburgo cuesta 200 euros.,revisada
        abfliegen,,,A1,,despegar,,automatica_no_verificada
        """
        let result = try WordImporter.importCSV(updatedCSV, into: context)
        #expect(result.updated == 2)
        #expect(ab.translationES == "desde")
        #expect(ab.exampleES == "El viaje desde Hamburgo cuesta 200 euros.")
        #expect(ab.correctCount == Word.masteryStreak)
        #expect(ab.wrongCount == 0)
        #expect(ab.streak == Word.masteryStreak)
        #expect(ab.status == .gemeistert)
        #expect(abfliegen.translationES == "despegar")
        #expect(abfliegen.wrongCount == 1)
    }
}

@MainActor
struct ProgressCountsTests {
    private func word(_ lemma: String, level: String, topic: String = "", wortart: String = "") -> Word {
        let word = Word(record: WordRecord(lemma: lemma, article: "der", level: level), sortIndex: 0)
        word.topic = topic
        word.wortart = wortart
        return word
    }

    @Test func countsStatusesAndErrorsInOnePass() {
        let mastered = word("A", level: "A1")
        for _ in 0..<Word.masteryStreak { mastered.record(correct: true) }
        let learningWithError = word("B", level: "A1")
        learningWithError.record(correct: false)
        let fresh = word("C", level: "B1")

        let counts = ProgressCounts([mastered, learningWithError, fresh])
        #expect(counts == {
            var expected = ProgressCounts()
            expected.total = 3
            expected.mastered = 1
            expected.learning = 1
            expected.new = 1
            expected.withErrors = 1
            return expected
        }())
        #expect(!counts.allMastered)
        #expect(ProgressCounts([mastered]).allMastered)
        #expect(!ProgressCounts([Word]()).allMastered)
    }

    @Test func overviewGroupsByLevelTopicAndWortart() {
        let words = [
            word("A", level: "A1", topic: "Essen", wortart: "Nomen"),
            word("B", level: "A1", topic: "Essen"),
            word("C", level: "B1", topic: "", wortart: "Nomen"),
            word("D", level: "A2", topic: "Arbeit"),
        ]
        let overview = ProgressOverview(words)
        #expect(overview.all.total == 4)
        #expect(overview.level("A1").total == 2)
        #expect(overview.level("B1").total == 1)
        #expect(overview.level("C1").total == 0)
        // Empty topics and Wortart values are left out.
        #expect(overview.topics == ["Arbeit", "Essen"])
        #expect(overview.topic("Essen").total == 2)
        #expect(Set(overview.byWortart.keys) == ["Nomen"])
        #expect(overview.wortart("Nomen").total == 2)
    }
}

@MainActor
struct WordProgressTests {
    @Test func masteryAfterStreakAndResetOnError() {
        let word = Word(record: WordRecord(lemma: "Haus", article: "das"), sortIndex: 0)
        for _ in 0..<(Word.masteryStreak - 1) { word.record(correct: true) }
        #expect(word.status == .lernend)
        word.record(correct: true)
        #expect(word.status == .gemeistert)
        word.record(correct: false)
        #expect(word.status == .lernend)
        #expect(word.streak == 0)
        #expect(word.wrongCount == 1)
    }

    @Test func correctAnswersAfterMasteryTakeBackErrors() {
        let word = Word(record: WordRecord(lemma: "Haus", article: "das"), sortIndex: 0)
        // Errors stop at the limit.
        for _ in 0..<8 { word.record(correct: false) }
        #expect(word.wrongCount == Word.maxWrongCount)
        // Reaching mastery doesn't take back errors yet.
        for _ in 0..<Word.masteryStreak { word.record(correct: true) }
        #expect(word.isMastered)
        #expect(word.wrongCount == 5)
        word.record(correct: true)
        #expect(word.wrongCount == 4)
        for _ in 0..<10 { word.record(correct: true) }
        #expect(word.wrongCount == 0)
        // Higher counts saved before the limit existed go straight below it.
        word.wrongCount = 11
        word.record(correct: true)
        #expect(word.wrongCount == 4)
    }

    @Test func ambiguousLemmasAreDetectedCaseSensitively() {
        let words = [
            Word(record: WordRecord(lemma: "See", article: "der"), sortIndex: 0),
            Word(record: WordRecord(lemma: "See", article: "die"), sortIndex: 1),
            Word(record: WordRecord(lemma: "essen"), sortIndex: 2),
            Word(record: WordRecord(lemma: "Essen", article: "das"), sortIndex: 3),
            Word(record: WordRecord(lemma: "Haus", article: "das"), sortIndex: 4)
        ]
        #expect(Word.ambiguousLemmas(in: words) == ["See"])
    }

    @Test func usingTranslationRecordsErrorAndResetsStreak() {
        var record = WordRecord(lemma: "abfahren")
        record.translationES = "salir, partir"
        let word = Word(record: record, sortIndex: 0)

        for _ in 0..<Word.masteryStreak { word.record(correct: true) }
        #expect(word.status == .gemeistert)
        #expect(word.streak == Word.masteryStreak)
        #expect(word.wrongCount == 0)

        word.record(correct: true, usedTranslation: true)
        #expect(word.wrongCount == 1)
        #expect(word.correctCount == Word.masteryStreak)
        #expect(word.streak == 0)
        #expect(word.status == .lernend)
    }

    @Test func translationButtonHiddenWhenTranslationIsEmpty() {
        let emptyWord = Word(record: WordRecord(lemma: "Haus", article: "das"), sortIndex: 0)
        #expect(!emptyWord.hasTranslation)

        var whitespaceRecord = WordRecord(lemma: "Baum", article: "der")
        whitespaceRecord.translationES = "   "
        let whitespaceWord = Word(record: whitespaceRecord, sortIndex: 1)
        #expect(!whitespaceWord.hasTranslation)

        var translatedRecord = WordRecord(lemma: "Tisch", article: "der")
        translatedRecord.translationES = "mesa"
        let translatedWord = Word(record: translatedRecord, sortIndex: 2)
        #expect(translatedWord.hasTranslation)
    }

    @Test func genderParsing() {
        #expect(Genus.parse("der/die") == [.der, .die])
        #expect(Genus.parse("") == [])
    }
}

@MainActor
struct WordPickerTests {
    struct Item: Hashable {
        let id: Int
        let stats: PickStats
        static func == (a: Item, b: Item) -> Bool { a.id == b.id }
        func hash(into h: inout Hasher) { h.combine(id) }
    }

    private func counts(_ items: [Item], picks: Int = 20_000) -> [Int: Int] {
        var rng = SplitMix64(state: 42)
        var result: [Int: Int] = [:]
        for _ in 0..<picks {
            let item = WordPicker.pick(from: items, stats: \.stats, using: &rng)!
            result[item.id, default: 0] += 1
        }
        return result
    }

    @Test func masteredWordsStillAppear() {
        var items = (0..<20).map { Item(id: $0, stats: PickStats(wrongCount: 0, streak: 0, isMastered: false)) }
        items += (100..<180).map { Item(id: $0, stats: PickStats(wrongCount: 0, streak: 8, isMastered: true)) }
        let result = counts(items)
        let masteredPicks = result.filter { $0.key >= 100 }.values.reduce(0, +)
        let share = Double(masteredPicks) / 20_000
        #expect(share > 0.09 && share < 0.15)
    }

    @Test func onlyMasteredWordsStillWork() {
        let items = (0..<5).map { Item(id: $0, stats: PickStats(wrongCount: 0, streak: 9, isMastered: true)) }
        #expect(counts(items, picks: 500).values.reduce(0, +) == 500)
    }

    @Test func errorsWeighMore() {
        let items = [
            Item(id: 1, stats: PickStats(wrongCount: 0, streak: 0, isMastered: false)),
            Item(id: 2, stats: PickStats(wrongCount: 3, streak: 0, isMastered: false)),
        ]
        let result = counts(items)
        // weights 1 vs 7
        #expect(result[2, default: 0] > result[1, default: 0] * 5)
    }

    @Test func weightNeverBelowMinimum() {
        #expect(WordPicker.weight(wrongCount: 0, streak: 50) == WordPicker.minimumWeight)
        #expect(WordPicker.weight(wrongCount: 2, streak: 0) == 5)
        // Errors above the limit don't add weight.
        #expect(WordPicker.weight(wrongCount: 11, streak: 0) == WordPicker.weight(wrongCount: 5, streak: 0))
    }

    @Test func dailySharesPutDueWordsFirst() {
        var items = (0..<20).map { Item(id: $0, stats: PickStats(wrongCount: 0, streak: 0, isMastered: false)) }
        items += (100..<120).map { Item(id: $0, stats: PickStats(wrongCount: 0, streak: 6, isMastered: true, isDue: true)) }
        items += (200..<220).map { Item(id: $0, stats: PickStats(wrongCount: 0, streak: 6, isMastered: true)) }
        var rng = SplitMix64(state: 3)
        var due = 0
        for _ in 0..<5_000 {
            let id = WordPicker.pick(from: items, stats: \.stats, shares: .daily, using: &rng)!.id
            // While something is due, mastered words that are not due wait.
            #expect(id < 200)
            if id >= 100 { due += 1 }
        }
        let share = Double(due) / 5_000
        #expect(share > 0.62 && share < 0.71)
    }

    @Test func masteredWordsWithErrorsComeUpMore() {
        let result = counts([
            Item(id: 1, stats: PickStats(wrongCount: 0, streak: 6, isMastered: true)),
            Item(id: 2, stats: PickStats(wrongCount: 3, streak: 6, isMastered: true)),
        ])
        #expect(result[2, default: 0] > result[1, default: 0] * 5)
    }

    @Test func avoidsImmediateRepeat() {
        let items = [
            Item(id: 1, stats: PickStats(wrongCount: 9, streak: 0, isMastered: false)),
            Item(id: 2, stats: PickStats(wrongCount: 0, streak: 0, isMastered: false)),
        ]
        var rng = SplitMix64(state: 7)
        for _ in 0..<100 {
            let item = WordPicker.pick(from: items, stats: \.stats, avoiding: { $0.id == 1 }, using: &rng)
            #expect(item?.id == 2)
        }
    }
}

@MainActor
struct AnswerCheckerTests {
    private func noun(_ lemma: String, _ article: String, plural: String, check: String = "ok") -> Word {
        var record = WordRecord(lemma: lemma, article: article)
        record.plural = plural
        record.pluralNotation = "-en"
        record.pluralCheck = check
        return Word(record: record, sortIndex: 0)
    }

    @Test func articleAndExactPlural() {
        let word = noun("Abfahrt", "die", plural: "Abfahrten")
        #expect(AnswerChecker.check(word, article: .die, plural: "Abfahrten").isCorrect)
        #expect(AnswerChecker.check(word, article: .die, plural: " Abfahrten ").isCorrect)
        #expect(!AnswerChecker.check(word, article: .die, plural: "abfahrten").isCorrect)
        #expect(!AnswerChecker.check(word, article: .der, plural: "Abfahrten").isCorrect)
        #expect(!AnswerChecker.check(word, article: nil, plural: "Abfahrten").isCorrect)
    }

    @Test func doubleGenderAcceptsBoth() {
        let word = noun("Bekannte", "der/die", plural: "Bekannten")
        #expect(AnswerChecker.check(word, article: .der, plural: "Bekannten").isCorrect)
        #expect(AnswerChecker.check(word, article: .die, plural: "Bekannten").isCorrect)
        #expect(!AnswerChecker.check(word, article: .das, plural: "Bekannten").isCorrect)
    }

    @Test func pluralNotAskedForOnlyPlural() {
        let word = noun("Eltern", "die", plural: "Eltern", check: "solo plural")
        #expect(!AnswerChecker.asksPlural(word))
        let result = AnswerChecker.check(word, article: .die, plural: "")
        #expect(result.pluralCorrect == nil)
        #expect(result.isCorrect)
    }
}

@MainActor
struct ConjugationTests {
    private let wikitext = """
    == abholen ({{Sprache|Deutsch}}) ==
    === {{Wortart|Verb|Deutsch}} ===
    {{Deutsch Verb Übersicht
    |Präsens_ich=hole ab
    |Präsens_du=holst ab
    |Präsens_er, sie, es=holt ab
    |Präteritum_ich=holte ab
    |Partizip II=[[abgeholt]]
    |Konjunktiv II_ich=holte ab
    |Imperativ Singular=hol ab
    |Imperativ Singular*=hole ab
    |Imperativ Plural=holt ab
    |Hilfsverb=haben<ref>Duden</ref>
    }}
    {{Worttrennung}}
    """

    @Test func parsesOverviewTemplate() {
        let entries = ConjugationService.entries(fromWikitext: wikitext)
        #expect(entries.first == ConjugationEntry(label: "ich (Präsens)", value: "hole ab"))
        #expect(entries.contains(ConjugationEntry(label: "Partizip II", value: "abgeholt")))
        #expect(entries.contains(ConjugationEntry(label: "Hilfsverb", value: "haben")))
        #expect(entries.count == 9)
    }

    @Test func noTemplateGivesNothing() {
        #expect(ConjugationService.entries(fromWikitext: "nur Text").isEmpty)
    }

    @Test func cachesOnWord() {
        var record = WordRecord(lemma: "abholen")
        record.forms = "holt ab, hat abgeholt"
        let verb = Word(record: record, sortIndex: 0)
        #expect(verb.isVerb)
        #expect(verb.conjugation == nil)
        verb.conjugation = [ConjugationEntry(label: "Partizip II", value: "abgeholt")]
        #expect(verb.conjugation?.first?.value == "abgeholt")
        #expect(!Word(record: WordRecord(lemma: "Arm", article: "der"), sortIndex: 0).isVerb)
    }
}

@MainActor
final class PluralHintAndDailyTrainingTests {
    /// Throwaway defaults for each test (Swift Testing makes a new instance per test); deleted in deinit
    /// so test runs don't leave a plist behind for every run.
    private let suiteName = "DailyTests-\(UUID().uuidString)"
    private let defaults: UserDefaults

    init() throws {
        defaults = try #require(UserDefaults(suiteName: suiteName))
    }

    deinit {
        defaults.removePersistentDomain(forName: suiteName)
    }

    @Test func pluralHintIsOfferedOnlyBeforeTheFourthTry() {
        let word = Word(record: WordRecord(lemma: "Haus", article: "das"), sortIndex: 0)
        for streak in 0...2 {
            word.streak = streak
            #expect(word.allowsPluralHint)
        }
        // 4th and 5th try: streak 3 and 4.
        word.streak = 3
        #expect(!word.allowsPluralHint)
        word.streak = 4
        #expect(!word.allowsPluralHint)
    }

    @Test func dailySelectionTakesUpToFiftyNewAndAllDueWords() {
        var rng = SplitMix64(state: 7)
        let learning = (0..<80).map { "l\($0)|der" }
        let due = (0..<70).map { "m\($0)|die" }
        let keys = DailyTraining.select(learning: learning, due: due, using: &rng).all
        #expect(keys.filter { $0.hasPrefix("l") }.count == 50)
        // No cap on the due mastered words.
        #expect(keys.filter { $0.hasPrefix("m") }.count == 70)
        #expect(Set(keys).count == keys.count)
    }

    @Test func dailySelectionHonoursTheNewWordsCount() {
        var rng = SplitMix64(state: 7)
        let learning = (0..<80).map { "l\($0)|der" }
        let due = (0..<30).map { "m\($0)|die" }
        let picked = DailyTraining.select(learning: learning, due: due, learningCount: 10, using: &rng)
        #expect(picked.newKeys.count == 10)
        #expect(picked.newKeys.allSatisfy { $0.hasPrefix("l") })
        #expect(picked.dueKeys == due)
    }

    @Test func dailySelectionKeepsEarlierWordsFirst() {
        var rng = SplitMix64(state: 7)
        let learning = (0..<80).map { "l\($0)|der" }
        let picked = DailyTraining.select(learning: learning, due: ["m1|die"], learningCount: 5,
                                          keepingNew: ["l3|der", "l9|der"],
                                          keepingDue: ["m0|die", "m1|die"], using: &rng)
        #expect(picked.newKeys.count == 5)
        #expect(Array(picked.newKeys.prefix(2)) == ["l3|der", "l9|der"])
        #expect(Set(picked.newKeys).count == 5)
        // Earlier reviews stay; no duplicates with the due list.
        #expect(picked.dueKeys == ["m0|die", "m1|die"])
    }

    @Test func halfOfTheNewWordsResumeStartedOnes() {
        var rng = SplitMix64(state: 7)
        let started = (0..<30).map { "s\($0)|der" }
        let learning = started + (0..<500).map { "l\($0)|der" }
        let picked = DailyTraining.select(learning: learning, started: started, due: [], learningCount: 20, using: &rng)
        #expect(picked.newKeys.count == 20)
        #expect(Set(picked.newKeys).count == 20)
        // The first ones of the list (not seen for longest) are always in.
        #expect(Array(picked.newKeys.prefix(10)) == Array(started.prefix(10)))
        // With few started words the rest is filled from the others.
        let few = DailyTraining.select(learning: learning, started: ["s0|der"], due: [], learningCount: 20, using: &rng)
        #expect(few.newKeys.count == 20)
        #expect(few.newKeys.first == "s0|der")
    }

    @Test func changingTheSettingsLaterKeepsTodaysWords() throws {
        let log = PracticeLog(defaults: defaults)
        let words = (0..<50).map { Word(record: WordRecord(lemma: "W\($0)", article: "der"), sortIndex: $0) }
        for word in words.prefix(20) { word.status = .gemeistert }
        defaults.set(5, forKey: DailyTraining.learningCountKey)
        defaults.set(0, forKey: DailyTraining.reviewAfterDaysKey)
        let first = DailyTraining.keys(words: words, log: log, defaults: defaults)
        #expect(first.count == 25)
        // Practise everything today: the reviews are no longer due, one new word gets mastered.
        for word in words where first.contains(word.key) { word.lastSeen = .now }
        let newWord = try #require(words.first { first.contains($0.key) && !$0.isMastered })
        newWord.status = .gemeistert
        // More new words later the same day: today's 25 stay, 3 more are added.
        defaults.set(8, forKey: DailyTraining.learningCountKey)
        let second = DailyTraining.keys(words: words, log: log, defaults: defaults)
        #expect(second.count == 28)
        #expect(Set(first).isSubset(of: Set(second)))
    }

    @Test func wordIsDueAfterMoreThanTheChosenDays() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(secondsFromGMT: 0))
        let today = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 23, hour: 8)))
        // Seen late in the evening N days ago: only calendar days count, not hours.
        func seen(daysAgo: Int) -> Date {
            let day = calendar.date(byAdding: .day, value: -daysAgo, to: today) ?? today
            return calendar.date(bySettingHour: 23, minute: 30, second: 0, of: day) ?? day
        }
        func due(_ daysAgo: Int, after: Int) -> Bool {
            DailyTraining.isDue(lastSeen: seen(daysAgo: daysAgo), afterDays: after, today: today, calendar: calendar)
        }
        // 0 = every day: seen today is done, seen yesterday is due.
        #expect(!due(0, after: 0))
        #expect(due(1, after: 0))
        // 1 = at most one whole day without review: yesterday is fine, two days ago is due.
        #expect(!due(1, after: 1))
        #expect(due(2, after: 1))
        #expect(!due(3, after: 3))
        #expect(due(4, after: 3))
        // Never practised since mastering: always due.
        #expect(DailyTraining.isDue(lastSeen: nil, afterDays: 30, today: today, calendar: calendar))
    }

    @Test func dailySettingsDefaultToFiftyOneDayAllLevelsAndAreClamped() throws {
        #expect(DailyTraining.config(defaults: defaults) == .default)
        #expect(DailyTraining.config(defaults: defaults).reviewAfterDays == 1)
        defaults.set(20, forKey: DailyTraining.learningCountKey)
        defaults.set(3, forKey: DailyTraining.reviewAfterDaysKey)
        defaults.set("B1,A1", forKey: DailyTraining.levelsKey)
        let config = DailyTraining.config(defaults: defaults)
        #expect(config.learningCount == 20)
        #expect(config.reviewAfterDays == 3)
        #expect(config.levels == ["A1", "B1"])
        // Negative numbers become 0 (0 new words is allowed; 0 review days = every day).
        defaults.set(-3, forKey: DailyTraining.learningCountKey)
        defaults.set(-1, forKey: DailyTraining.reviewAfterDaysKey)
        #expect(DailyTraining.config(defaults: defaults).learningCount == 0)
        #expect(DailyTraining.config(defaults: defaults).reviewAfterDays == 0)
        // No valid level falls back to all of them.
        defaults.set("", forKey: DailyTraining.levelsKey)
        #expect(DailyTraining.config(defaults: defaults).levels == DailyTraining.allLevels)
    }

    @Test func dailySelectionOnlyUsesTheChosenLevels() throws {
        let log = PracticeLog(defaults: defaults)
        let levels = ["A1", "A2", "B1"]
        let words = (0..<90).map { i in
            Word(record: WordRecord(lemma: "W\(i)", article: "der", level: levels[i % 3]), sortIndex: i)
        }
        defaults.set("A1,B1", forKey: DailyTraining.levelsKey)
        defaults.set(11, forKey: DailyTraining.learningCountKey)
        let keys = DailyTraining.keys(words: words, log: log, defaults: defaults)
        #expect(keys.count == 11)
        let chosen = words.filter { keys.contains($0.key) }
        #expect(chosen.allSatisfy { $0.level == "A1" || $0.level == "B1" })
    }

    @Test func loweringTheNewWordsCountTrimsTodaysWords() throws {
        let log = PracticeLog(defaults: defaults)
        let words = (0..<200).map { Word(record: WordRecord(lemma: "W\($0)", article: "der"), sortIndex: $0) }
        for word in words.prefix(100) { word.status = .gemeistert }
        // Mastered, never practised: all 100 are due, plus 50 new ones.
        let first = DailyTraining.keys(words: words, log: log, defaults: defaults)
        #expect(first.count == 150)
        defaults.set(10, forKey: DailyTraining.learningCountKey)
        let second = DailyTraining.keys(words: words, log: log, defaults: defaults)
        #expect(second.count == 110)
        // Nothing is re-drawn: the 10 new words and the reviews all come from today's first list.
        #expect(Set(second).isSubset(of: Set(first)))
    }

    @Test func dailySelectionLeavesOutMasteredWordsThatAreNotDue() throws {
        let log = PracticeLog(defaults: defaults)
        let words = (0..<20).map { Word(record: WordRecord(lemma: "W\($0)", article: "der"), sortIndex: $0) }
        for word in words { word.status = .gemeistert }
        // Practised today: not due with the default of 1 day.
        for word in words.prefix(15) { word.lastSeen = .now }
        defaults.set(0, forKey: DailyTraining.learningCountKey)
        let keys = DailyTraining.keys(words: words, log: log, defaults: defaults)
        #expect(Set(keys) == Set(words.suffix(5).map(\.key)))
    }

    @Test func dailySelectionStaysTheSameDuringTheDay() throws {
        let log = PracticeLog(defaults: defaults)
        let words = (0..<200).map { Word(record: WordRecord(lemma: "W\($0)", article: "der"), sortIndex: $0) }
        for word in words.prefix(100) { word.status = .gemeistert }
        let first = DailyTraining.keys(words: words, log: log, defaults: defaults)
        let second = DailyTraining.keys(words: words, log: log, defaults: defaults)
        #expect(first.count == 150)
        #expect(first == second)
        // Next day: a new selection is made and saved for that day (not today's one reused).
        let tomorrow = try #require(log.calendar.date(byAdding: .day, value: 1, to: .now))
        let other = DailyTraining.keys(for: tomorrow, words: words, log: log, defaults: defaults)
        #expect(other.count == 150)
        let stored = try #require(defaults.data(forKey: DailyTraining.storageKey)
            .flatMap { try? JSONDecoder().decode(DailyTraining.Selection.self, from: $0) })
        #expect(stored.day == log.dayKey(tomorrow))
        #expect(stored.keys == other)
    }

    @Test func trainingIsCompleteWhenAllAreMasteredAndNoneIsDue() {
        let words = (0..<3).map { Word(record: WordRecord(lemma: "W\($0)", article: "der"), sortIndex: $0) }
        #expect(!DailyTraining.isComplete(words, afterDays: 1))
        // Mastered but not reviewed yet: still due, so not complete.
        for word in words { word.status = .gemeistert }
        #expect(DailyTraining.dueCount(words, afterDays: 1) == 3)
        #expect(!DailyTraining.isComplete(words, afterDays: 1))
        for word in words { word.lastSeen = .now }
        #expect(DailyTraining.dueCount(words, afterDays: 1) == 0)
        #expect(DailyTraining.isComplete(words, afterDays: 1))
        #expect(!DailyTraining.isComplete([], afterDays: 1))
    }

    @Test func calendarMarksTheStarPerDay() throws {
        let log = PracticeLog(defaults: defaults)
        #expect(!log.trainingDone(on: .now))
        // Only the first call of the day reports a change (it triggers the celebration).
        #expect(log.markTrainingDone(on: .now))
        #expect(!log.markTrainingDone(on: .now))
        #expect(log.trainingDone(on: .now))
        #expect(PracticeLog(defaults: defaults).trainingDone(on: .now))
    }
}

@MainActor
struct GenusRuleTests {
    private func rule(_ lemma: String, plural: String = "", article: String = "") -> String? {
        GenusRuleService.rule(forLemma: lemma, plural: plural, article: article)?.id
    }

    @Test func rulesLoadFromBundle() {
        #expect(GenusRuleService.rules.count == 42)
    }

    @Test func suffixRules() {
        #expect(rule("Rechnung") == "ung")
        #expect(rule("Hündchen") == "chen")
        #expect(rule("Student") == "ent")
        #expect(rule("Zimmer") == "er")
    }

    @Test func excludedAndFalsePositives() {
        #expect(rule("Kuchen") == nil)
        #expect(rule("Dokument") == "ment")
        #expect(rule("Lehrerin", plural: "Lehrerinnen") == "in")
        #expect(rule("Wein", plural: "Weine") == "thema_alkohol")
    }

    @Test func topicRules() {
        let bier = GenusRuleService.rule(forLemma: "Bier", plural: "Biere")
        #expect(bier?.id == "thema_alkohol")
        #expect(bier?.genus == "der") // das Bier is an exception
        #expect(rule("Winter") == "thema_jahreszeiten")
        #expect(rule("Frühling") == "thema_jahreszeiten")
        #expect(rule("Apfel") == "thema_obst")
        #expect(rule("Orange", article: "die") == "thema_obst")
        #expect(rule("Orange", article: "das") == "thema_farben")
        #expect(rule("Zimmer") == "er")
    }

    /// Exceptions still match their rule, so the card can warn that the gender differs.
    @Test func exceptionsMatchARuleWithAnotherGender() {
        let kaese = GenusRuleService.rule(forLemma: "Käse", plural: "Käse")
        #expect(kaese?.id == "e")
        #expect(kaese?.gender == .die)
        #expect(kaese?.ausnahmen.contains("der Käse") == true)
        #expect(GenusRuleService.rule(forLemma: "Zimmer", plural: "Zimmer")?.gender == .der)
    }
}
