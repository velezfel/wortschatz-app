import Foundation

/// Tagestraining: N words not mastered yet + M mastered words, limited to the chosen levels
/// (all set in Einstellungen; default 50 + 50, A1/A2/B1), chosen at random once per day.
/// The choice is saved, so the same words come back whenever the mode is opened that day.
/// Achieved when every word of the day's selection is mastered (the new ones mastered,
/// the already mastered ones kept); that day gets a yellow star in the calendar.
enum DailyTraining {
    static let defaultCount = 50
    static let allLevels = ["A1", "A2", "B1"]
    static let learningCountKey = "dailyLearningCount"
    static let masteredCountKey = "dailyMasteredCount"
    /// Chosen levels, stored as a comma-separated string (e.g. "A1,B1") so it works with @AppStorage.
    static let levelsKey = "dailyLevels"
    static let storageKey = "dailyTraining"

    /// The user's settings; also saved with each day's selection to detect changes.
    struct Config: Codable, Equatable {
        var learningCount: Int
        var masteredCount: Int
        var levels: [String]

        static let `default` = Config(learningCount: defaultCount, masteredCount: defaultCount, levels: allLevels)
    }

    struct Selection: Codable, Equatable {
        var day: String
        var keys: [String]
        /// Settings the selection was made with; nil for selections saved before they existed.
        var config: Config?
    }

    /// Current settings, made valid: counts are never negative, they never add up to 0
    /// (falls back to the default 50 + 50) and at least one level is active.
    static func config(defaults: UserDefaults = .standard) -> Config {
        func count(_ key: String) -> Int {
            guard defaults.object(forKey: key) != nil else { return defaultCount }
            return max(defaults.integer(forKey: key), 0)
        }
        let levels = decodeLevels(defaults.string(forKey: levelsKey) ?? "")
        let learning = count(learningCountKey)
        let mastered = count(masteredCountKey)
        if learning + mastered == 0 { return Config(learningCount: defaultCount, masteredCount: defaultCount,
                                                    levels: levels.isEmpty ? allLevels : levels) }
        return Config(learningCount: learning, masteredCount: mastered,
                      levels: levels.isEmpty ? allLevels : levels)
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
        let keys = select(learning: pool.filter { !$0.isMastered }.map(\.key),
                          mastered: pool.filter(\.isMastered).map(\.key),
                          learningCount: config.learningCount,
                          masteredCount: config.masteredCount,
                          using: &rng)
        // Nothing to save before the word list is imported.
        if !keys.isEmpty, let data = try? JSONEncoder().encode(Selection(day: day, keys: keys, config: config)) {
            defaults.set(data, forKey: storageKey)
        }
        return keys
    }

    /// Up to the requested number of each group, at random (fewer when a group is smaller).
    static func select<R: RandomNumberGenerator>(learning: [String], mastered: [String],
                                                 learningCount: Int = defaultCount,
                                                 masteredCount: Int = defaultCount,
                                                 using rng: inout R) -> [String] {
        Array(learning.shuffled(using: &rng).prefix(learningCount))
            + Array(mastered.shuffled(using: &rng).prefix(masteredCount))
    }

    /// True when every selected word still in the list is mastered.
    static func isComplete(_ words: [Word]) -> Bool {
        !words.isEmpty && words.allSatisfy(\.isMastered)
    }
}
