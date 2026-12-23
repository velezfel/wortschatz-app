import Foundation

/// Tagestraining: N words not mastered yet (chosen at random) + every mastered word that is due
/// for review, limited to the chosen levels (all set in Einstellungen; default 50 new, review after
/// 1 day, A1/A2/B1). Chosen once per day: the choice is saved, so the same words come back
/// whenever the mode is opened that day.
/// A mastered word is due when more than `reviewAfterDays` calendar days have passed since it was
/// last practised (0 = every day, 1 = at most one whole day without review, ...); words never
/// practised since mastering (no `lastSeen`) are always due. There is no cap on due words.
/// Achieved when every word of the day's selection is mastered (the new ones mastered,
/// the already mastered ones kept); that day gets a yellow star in the calendar.
enum DailyTraining {
    static let defaultCount = 50
    static let defaultReviewAfterDays = 1
    /// Upper limit offered in Einstellungen for `reviewAfterDays`.
    static let reviewAfterDaysRange = 0...30
    static let allLevels = ["A1", "A2", "B1"]
    static let learningCountKey = "dailyLearningCount"
    static let reviewAfterDaysKey = "dailyReviewAfterDays"
    /// Chosen levels, stored as a comma-separated string (e.g. "A1,B1") so it works with @AppStorage.
    static let levelsKey = "dailyLevels"
    static let storageKey = "dailyTraining"

    /// The user's settings; also saved with each day's selection to detect changes.
    struct Config: Codable, Equatable {
        var learningCount: Int
        var reviewAfterDays: Int
        var levels: [String]

        static let `default` = Config(learningCount: defaultCount,
                                      reviewAfterDays: defaultReviewAfterDays,
                                      levels: allLevels)
    }

    struct Selection: Codable, Equatable {
        var day: String
        var keys: [String]
        /// Settings the selection was made with; nil for selections saved before they existed.
        var config: Config?
    }

    /// Current settings, made valid: the numbers are never negative and at least one level is active.
    static func config(defaults: UserDefaults = .standard) -> Config {
        func number(_ key: String, default fallback: Int) -> Int {
            guard defaults.object(forKey: key) != nil else { return fallback }
            return max(defaults.integer(forKey: key), 0)
        }
        let levels = decodeLevels(defaults.string(forKey: levelsKey) ?? "")
        return Config(learningCount: number(learningCountKey, default: defaultCount),
                      reviewAfterDays: number(reviewAfterDaysKey, default: defaultReviewAfterDays),
                      levels: levels.isEmpty ? allLevels : levels)
    }

    /// True when a mastered word must be practised today: more than `afterDays` calendar days
    /// since it was last seen (by calendar day, so the time of day does not matter).
    static func isDue(lastSeen: Date?, afterDays: Int, today: Date = .now, calendar: Calendar = .current) -> Bool {
        guard let lastSeen else { return true }
        let days = calendar.dateComponents([.day],
                                           from: calendar.startOfDay(for: lastSeen),
                                           to: calendar.startOfDay(for: today)).day ?? 0
        return days > afterDays
    }

    static func decodeLevels(_ text: String) -> [String] {
        let chosen = Set(text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) })
        return allLevels.filter(chosen.contains)
    }

    static func encodeLevels(_ levels: [String]) -> String {
        allLevels.filter(levels.contains).joined(separator: ",")
    }

    /// Today's word keys. Picks and saves a new selection on the first call of a day.
    static func keys(for date: Date = .now,
                     words: [Word],
                     log: PracticeLog,
                     defaults: UserDefaults = .standard) -> [String] {
        let day = log.dayKey(date)
        let config = config(defaults: defaults)
        // Reuse today's selection unless the user changed the settings since it was made.
        if let data = defaults.data(forKey: storageKey),
           let stored = try? JSONDecoder().decode(Selection.self, from: data),
           stored.day == day, !stored.keys.isEmpty,
           (stored.config ?? .default) == config {
            return stored.keys
        }
        let pool = words.filter { config.levels.contains($0.level) }
        var rng = SystemRandomNumberGenerator()
        // Mastered words that are due, the ones left unreviewed longest first.
        let due = pool
            .filter { $0.isMastered && isDue(lastSeen: $0.lastSeen, afterDays: config.reviewAfterDays,
                                             today: date, calendar: log.calendar) }
            .sorted { ($0.lastSeen ?? .distantPast) < ($1.lastSeen ?? .distantPast) }
        let keys = select(learning: pool.filter { !$0.isMastered }.map(\.key),
                          due: due.map(\.key),
                          learningCount: config.learningCount,
                          using: &rng)
        // Nothing to save before the word list is imported.
        if !keys.isEmpty, let data = try? JSONEncoder().encode(Selection(day: day, keys: keys, config: config)) {
            defaults.set(data, forKey: storageKey)
        }
        return keys
    }

    /// Up to `learningCount` not-mastered words at random, plus ALL the due mastered words (no cap).
    static func select<R: RandomNumberGenerator>(learning: [String], due: [String],
                                                 learningCount: Int = defaultCount,
                                                 using rng: inout R) -> [String] {
        Array(learning.shuffled(using: &rng).prefix(learningCount)) + due
    }

    /// True when every selected word still in the list is mastered.
    static func isComplete(_ words: [Word]) -> Bool {
        !words.isEmpty && words.allSatisfy(\.isMastered)
    }
}
