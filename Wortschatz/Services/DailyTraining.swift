import Foundation

/// Tagestraining: 50 words not mastered yet + 50 mastered words, chosen at random once per day.
/// The choice is saved, so the same words come back whenever the mode is opened that day.
/// Achieved when every word of the day's selection is mastered (the 50 new ones mastered,
/// the 50 mastered ones kept); that day gets a yellow star in the calendar.
enum DailyTraining {
    static let learningCount = 50
    static let masteredCount = 50
    static let storageKey = "dailyTraining"

    struct Selection: Codable, Equatable {
        var day: String
        var keys: [String]
    }

    /// Today's word keys. Picks and saves a new selection on the first call of a day.
    static func keys(for date: Date = .now,
                     words: [Word],
                     log: PracticeLog,
                     defaults: UserDefaults = .standard) -> [String] {
        let day = log.dayKey(date)
        if let data = defaults.data(forKey: storageKey),
           let stored = try? JSONDecoder().decode(Selection.self, from: data),
           stored.day == day, !stored.keys.isEmpty {
            return stored.keys
        }
        var rng = SystemRandomNumberGenerator()
        let keys = select(learning: words.filter { !$0.isMastered }.map(\.key),
                          mastered: words.filter(\.isMastered).map(\.key),
                          using: &rng)
        // Nothing to save before the word list is imported.
        if !keys.isEmpty, let data = try? JSONEncoder().encode(Selection(day: day, keys: keys)) {
            defaults.set(data, forKey: storageKey)
        }
        return keys
    }

    /// Up to 50 of each group, at random (fewer when a group is smaller).
    static func select<R: RandomNumberGenerator>(learning: [String], mastered: [String], using rng: inout R) -> [String] {
        Array(learning.shuffled(using: &rng).prefix(learningCount))
            + Array(mastered.shuffled(using: &rng).prefix(masteredCount))
    }

    /// True when every selected word still in the list is mastered.
    static func isComplete(_ words: [Word]) -> Bool {
        !words.isEmpty && words.allSatisfy(\.isMastered)
    }
}
