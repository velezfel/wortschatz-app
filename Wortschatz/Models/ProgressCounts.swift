import Foundation

/// Progress totals for a group of words, counted in a single pass.
/// Reading SwiftData properties isn't free, so views build these once per render
/// instead of filtering the whole list again for every number they show.
struct ProgressCounts: Equatable {
    var total = 0
    var mastered = 0
    var learning = 0
    var new = 0
    var withErrors = 0

    init() {}

    init(_ words: some Sequence<Word>) {
        for word in words { add(word) }
    }

    /// Every word of the group is mastered (and there is at least one).
    var allMastered: Bool { total > 0 && mastered == total }

    mutating func add(_ word: Word) {
        total += 1
        switch word.status {
        case .gemeistert: mastered += 1
        case .lernend: learning += 1
        case .neu: new += 1
        }
        if word.wrongCount > 0 { withErrors += 1 }
    }
}

/// Totals for the whole list plus per level, topic and Wortart, all in one pass.
struct ProgressOverview {
    var all = ProgressCounts()
    var byLevel: [String: ProgressCounts] = [:]
    /// Only non-empty topics.
    var byTopic: [String: ProgressCounts] = [:]
    /// Only non-empty Wortart values.
    var byWortart: [String: ProgressCounts] = [:]

    init(_ words: [Word]) {
        for word in words {
            all.add(word)
            byLevel[word.level, default: ProgressCounts()].add(word)
            let topic = word.topic
            if !topic.isEmpty { byTopic[topic, default: ProgressCounts()].add(word) }
            let wortart = word.wortart
            if !wortart.isEmpty { byWortart[wortart, default: ProgressCounts()].add(word) }
        }
    }

    func level(_ level: String) -> ProgressCounts { byLevel[level] ?? ProgressCounts() }
    func topic(_ topic: String) -> ProgressCounts { byTopic[topic] ?? ProgressCounts() }
    func wortart(_ wortart: String) -> ProgressCounts { byWortart[wortart] ?? ProgressCounts() }

    /// Non-empty topics, sorted.
    var topics: [String] { byTopic.keys.sorted() }
}
