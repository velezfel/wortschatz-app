import Foundation

/// The numbers the picker needs about a word.
struct PickStats {
    var wrongCount: Int
    var streak: Int
    var isMastered: Bool
}

/// Weighted random choice of the next card.
/// - Words with more errors come up more often.
/// - Mastered words never disappear: about `masteredShare` of the picks come from them.
enum WordPicker {
    static let masteredShare = 0.12
    static let minimumWeight = 0.5

    /// 1 + wrong*2 - min(streak, 5), never below `minimumWeight`.
    static func weight(wrongCount: Int, streak: Int) -> Double {
        max(minimumWeight, 1 + Double(wrongCount) * 2 - Double(min(streak, 5)))
    }

    static func pick<T, R: RandomNumberGenerator>(
        from items: [T],
        stats: (T) -> PickStats,
        avoiding: (T) -> Bool = { _ in false },
        using rng: inout R
    ) -> T? {
        var pool = items.filter { !avoiding($0) }
        if pool.isEmpty { pool = items }
        guard !pool.isEmpty else { return nil }

        let mastered = pool.filter { stats($0).isMastered }
        let learning = pool.filter { !stats($0).isMastered }

        if learning.isEmpty { return mastered.randomElement(using: &rng) }
        if !mastered.isEmpty, Double.random(in: 0..<1, using: &rng) < masteredShare {
            return mastered.randomElement(using: &rng)
        }

        let weights = learning.map { stats($0).weightValue }
        let total = weights.reduce(0, +)
        var target = Double.random(in: 0..<total, using: &rng)
        for (item, weight) in zip(learning, weights) {
            if target < weight { return item }
            target -= weight
        }
        return learning.last
    }
}

private extension PickStats {
    var weightValue: Double { WordPicker.weight(wrongCount: wrongCount, streak: streak) }
}

extension Word {
    var pickStats: PickStats {
        PickStats(wrongCount: wrongCount, streak: streak, isMastered: isMastered)
    }
}
