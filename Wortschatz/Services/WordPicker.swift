import Foundation

/// The numbers the picker needs about a word.
struct PickStats {
    var wrongCount: Int
    var streak: Int
    var isMastered: Bool
    /// Tagestraining only: a mastered word still waiting for today's review.
    var isDue = false
}

/// Weighted random choice of the next card.
/// - Words with more errors come up more often, both while learning and once mastered.
/// - Mastered words never disappear: a fixed share of the picks comes from them.
/// - In the Tagestraining, mastered words that are due go first and get a larger share.
enum WordPicker {
    /// How often a mastered word is picked while there are still words to learn.
    struct Shares {
        /// While at least one mastered word is due.
        var due: Double
        /// When none is due.
        var mastered: Double

        static let standard = Shares(due: 0.12, mastered: 0.12)
        static let daily = Shares(due: 2.0 / 3.0, mastered: 0.3)
    }

    /// Same as a brand-new word, so a word answered correctly once doesn't get stuck behind the new ones.
    static let minimumWeight = 1.0
    /// A card is not repeated until at least this many other cards have been shown (if there are enough).
    static let recentWindow = 3

    /// 1 + wrong*2 - min(streak, 5), never below `minimumWeight`. Errors count up to `Word.maxWrongCount`.
    static func weight(wrongCount: Int, streak: Int) -> Double {
        let errors = min(wrongCount, Word.maxWrongCount)
        return max(minimumWeight, 1 + Double(errors) * 2 - Double(min(streak, 5)))
    }

    static func pick<T, R: RandomNumberGenerator>(
        from items: [T],
        stats: (T) -> PickStats,
        avoiding: (T) -> Bool = { _ in false },
        shares: Shares = .standard,
        using rng: inout R
    ) -> T? {
        var pool = items.filter { !avoiding($0) }
        if pool.isEmpty { pool = items }

        var learning: [(item: T, weight: Double)] = []
        var mastered: [(item: T, weight: Double)] = []
        var due: [(item: T, weight: Double)] = []
        for item in pool {
            let itemStats = stats(item)
            if !itemStats.isMastered {
                learning.append((item, weight(wrongCount: itemStats.wrongCount, streak: itemStats.streak)))
            } else {
                // The streak of a mastered word is always 5 or more: only its errors make a difference.
                let entry = (item: item, weight: weight(wrongCount: itemStats.wrongCount, streak: 0))
                mastered.append(entry)
                if itemStats.isDue { due.append(entry) }
            }
        }

        let review = due.isEmpty ? mastered : due
        if learning.isEmpty { return weightedChoice(review, using: &rng) }
        let share = due.isEmpty ? shares.mastered : shares.due
        if !review.isEmpty, Double.random(in: 0..<1, using: &rng) < share {
            return weightedChoice(review, using: &rng)
        }
        return weightedChoice(learning, using: &rng)
    }

    private static func weightedChoice<T, R: RandomNumberGenerator>(
        _ entries: [(item: T, weight: Double)],
        using rng: inout R
    ) -> T? {
        guard !entries.isEmpty else { return nil }
        var target = Double.random(in: 0..<entries.reduce(0) { $0 + $1.weight }, using: &rng)
        for entry in entries {
            if target < entry.weight { return entry.item }
            target -= entry.weight
        }
        return entries.last?.item
    }
}

extension Word {
    var pickStats: PickStats {
        PickStats(wrongCount: wrongCount, streak: streak, isMastered: isMastered)
    }
}
