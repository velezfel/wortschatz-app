import Foundation

/// Tagestraining: N words not mastered yet (up to half of them already started, the ones not seen for
/// longest first; the rest chosen at random) + every mastered word that is due
/// for review, limited to the chosen levels (all set in Einstellungen; default 50 new, review after
/// 1 day, A1/A2/B1). Chosen once per day: the choice is saved, so the same words come back
/// whenever the mode is opened that day.
/// A mastered word is due when more than `reviewAfterDays` calendar days have passed since it was
/// last practised (0 = every day, 1 = at most one whole day without review, ...); words never
/// practised since mastering (no `lastSeen`) are always due. There is no cap on due words.
/// Achieved when every word of the day's selection is mastered and none of them is still due, so each
/// due word must have been reviewed (one failed in its review has to be mastered again); that day gets a yellow star in the calendar.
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
        /// Settings the selection was made with; nil when unknown (older versions).
        var config: Config?
        /// The keys picked as new words (the rest are due mastered words); nil for older selections.
        var newKeys: [String]?

        init(day: String, keys: [String], config: Config?, newKeys: [String]? = nil) {
            self.day = day
            self.keys = keys
            self.config = config
            self.newKeys = newKeys
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            day = try container.decode(String.self, forKey: .day)
            keys = try container.decode([String].self, forKey: .keys)
            // Settings saved by older versions have another shape: keep the keys, treat the settings as unknown.
            config = (try? container.decodeIfPresent(Config.self, forKey: .config)) ?? nil
            newKeys = try container.decodeIfPresent([String].self, forKey: .newKeys)
        }
    }

    /// Result of `select`: the new words and the due mastered words.
    struct Picked: Equatable {
        var newKeys: [String]
        var dueKeys: [String]
        var all: [String] { newKeys + dueKeys }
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
    /// When the settings change later that day, the selection is rebuilt but keeps today's words
    /// (still within the chosen levels): the new words being learned are not re-drawn, and mastered
    /// words already reviewed today (so no longer due) stay in the list and keep counting.
    static func keys(for date: Date = .now,
                     words: [Word],
                     log: PracticeLog,
                     defaults: UserDefaults = .standard) -> [String] {
        let day = log.dayKey(date)
        let config = config(defaults: defaults)
        let stored = defaults.data(forKey: storageKey)
            .flatMap { try? JSONDecoder().decode(Selection.self, from: $0) }
        let todays = stored?.day == day ? stored : nil
        // Reuse today's selection unless the user changed the settings since it was made.
        if let todays, !todays.keys.isEmpty, todays.config == config {
            return todays.keys
        }

        let pool = words.filter { config.levels.contains($0.level) }
        let byKey = Dictionary(pool.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        // Today's earlier words still in the chosen levels, split into new words and reviews.
        let earlier = (todays?.keys ?? []).filter { byKey[$0] != nil }
        let earlierNew = todays?.newKeys.map { Set($0) }
        let keepingNew = earlier.filter { earlierNew?.contains($0) ?? !(byKey[$0]?.isMastered ?? false) }
        let keepingDue = earlier.filter { !keepingNew.contains($0) }

        var rng = SystemRandomNumberGenerator()
        // Mastered words that are due, the ones left unreviewed longest first.
        let due = pool
            .filter { $0.isMastered && isDue(lastSeen: $0.lastSeen, afterDays: config.reviewAfterDays,
                                             today: date, calendar: log.calendar) }
            .sorted { ($0.lastSeen ?? .distantPast) < ($1.lastSeen ?? .distantPast) }
        // Words begun on an earlier day but never mastered: without a reserved place, the random draw
        // over the whole list would hardly ever bring them back.
        let started = pool
            .filter { $0.status == .lernend }
            .sorted { ($0.lastSeen ?? .distantPast) < ($1.lastSeen ?? .distantPast) }
        let picked = select(learning: pool.filter { !$0.isMastered }.map(\.key),
                            started: started.map(\.key),
                            due: due.map(\.key),
                            learningCount: config.learningCount,
                            keepingNew: keepingNew,
                            keepingDue: keepingDue,
                            using: &rng)
        let keys = picked.all
        // Nothing to save before the word list is imported.
        if !keys.isEmpty,
           let data = try? JSONEncoder().encode(Selection(day: day, keys: keys, config: config,
                                                          newKeys: picked.newKeys)) {
            defaults.set(data, forKey: storageKey)
        }
        return keys
    }

    /// Up to `learningCount` new words, plus ALL the due mastered words (no cap).
    /// `keepingNew` (today's earlier new words) are taken first; up to half of the free places go to
    /// `started` (in the given order) and the rest is drawn at random from `learning`; `keepingDue` (today's earlier reviews) stay even if no longer due. No duplicates.
    static func select<R: RandomNumberGenerator>(learning: [String], started: [String] = [], due: [String],
                                                 learningCount: Int = defaultCount,
                                                 keepingNew: [String] = [],
                                                 keepingDue: [String] = [],
                                                 using rng: inout R) -> Picked {
        var newKeys = Array(keepingNew.prefix(learningCount))
        var taken = Set(newKeys)
        let free = max(learningCount - newKeys.count, 0)
        let resumed = started.filter { !taken.contains($0) }.prefix(free / 2)
        newKeys += resumed
        taken.formUnion(resumed)
        let missing = free - resumed.count
        let drawn = learning.filter { !taken.contains($0) }.shuffled(using: &rng).prefix(missing)
        newKeys += drawn
        taken.formUnion(drawn)
        var dueKeys: [String] = []
        for key in keepingDue + due where taken.insert(key).inserted {
            dueKeys.append(key)
        }
        return Picked(newKeys: newKeys, dueKeys: dueKeys)
    }

    /// Mastered words of the selection that still have to be reviewed today.
    static func dueCount(_ words: [Word], afterDays: Int, today: Date = .now, calendar: Calendar = .current) -> Int {
        words.filter { $0.isMastered && isDue(lastSeen: $0.lastSeen, afterDays: afterDays, today: today, calendar: calendar) }.count
    }

    /// True when every selected word still in the list is mastered and none is due any more.
    static func isComplete(_ words: [Word], afterDays: Int, today: Date = .now, calendar: Calendar = .current) -> Bool {
        !words.isEmpty && words.allSatisfy(\.isMastered)
            && dueCount(words, afterDays: afterDays, today: today, calendar: calendar) == 0
    }
}
