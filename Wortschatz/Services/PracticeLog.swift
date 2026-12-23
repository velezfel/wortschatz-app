import Foundation
import Observation

/// Practice time per day, the daily goal and the days with a completed Tagestraining.
/// Stored as JSON in UserDefaults (small: one entry per practiced day).
@Observable
final class PracticeLog {
    static let storageKey = "practiceDays"
    static let goalKey = "dailyGoalMinutes"
    static let defaultGoalMinutes = 15
    static let goalRange = 5...240
    /// The calendar judges days from this date on (earlier days stay neutral).
    static let firstTrackedDay = DateComponents(year: 2026, month: 12, day: 15)

    struct DayEntry: Codable, Equatable {
        var seconds: Double = 0
        /// Goal in force when this day was practiced, so changing the goal doesn't recolor the past.
        var goalMinutes: Int
        var trainingDone = false
        /// Total mastered words after the last answer of that day (nil on days before this was tracked).
        var masteredTotal: Int?
    }

    /// Keyed by `dayKey` ("yyyy-MM-dd" in the user's calendar).
    private(set) var days: [String: DayEntry]

    var goalMinutes: Int {
        // The Stepper in Einstellungen keeps it inside `goalRange`.
        didSet { defaults.set(goalMinutes, forKey: Self.goalKey) }
    }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored let calendar: Calendar

    init(defaults: UserDefaults = .standard, calendar: Calendar = .current) {
        self.defaults = defaults
        self.calendar = calendar
        let storedGoal = defaults.object(forKey: Self.goalKey) as? Int
        goalMinutes = min(max(storedGoal ?? Self.defaultGoalMinutes, Self.goalRange.lowerBound), Self.goalRange.upperBound)
        days = defaults.data(forKey: Self.storageKey)
            .flatMap { try? JSONDecoder().decode([String: DayEntry].self, from: $0) } ?? [:]
    }

    // MARK: Days

    func dayKey(_ date: Date) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    var firstTrackedDate: Date {
        calendar.date(from: Self.firstTrackedDay) ?? .distantPast
    }

    func seconds(on date: Date) -> Double {
        days[dayKey(date)]?.seconds ?? 0
    }

    func minutes(on date: Date) -> Int {
        Int(seconds(on: date) / 60)
    }

    func trainingDone(on date: Date) -> Bool {
        days[dayKey(date)]?.trainingDone ?? false
    }

    /// Goal for that day: today always uses the current goal, past days the one saved with them.
    func goal(on date: Date, now: Date = .now) -> Int {
        if calendar.isDate(date, inSameDayAs: now) { return goalMinutes }
        return days[dayKey(date)]?.goalMinutes ?? goalMinutes
    }

    // MARK: Changes

    /// Adds practice time to the day that contains `date`.
    func add(seconds: Double, on date: Date) {
        guard seconds > 0 else { return }
        let key = dayKey(date)
        var entry = days[key] ?? DayEntry(goalMinutes: goalMinutes)
        entry.seconds += seconds
        entry.goalMinutes = goalMinutes
        days[key] = entry
        save()
    }

    /// Adds the interval start..<end, split at midnight between the days it covers.
    func add(from start: Date, to end: Date) {
        var cursor = start
        while cursor < end {
            let nextDay = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: cursor)) ?? end
            let segmentEnd = min(end, nextDay)
            add(seconds: segmentEnd.timeIntervalSince(cursor), on: cursor)
            cursor = segmentEnd
        }
    }

    /// Saves the total number of mastered words for the day that contains `date`.
    func recordMastered(total: Int, on date: Date) {
        let key = dayKey(date)
        var entry = days[key] ?? DayEntry(goalMinutes: goalMinutes)
        guard entry.masteredTotal != total else { return }
        entry.masteredTotal = total
        days[key] = entry
        save()
    }

    /// Mastered total per day from `start` to `end` (inclusive). A day without its own value keeps the
    /// last known one; days before the first value are left out. `todayTotal` overrides the day of `now`.
    func masteredSeries(from start: Date, to end: Date, todayTotal: Int, now: Date = .now) -> [(date: Date, total: Int)] {
        var last: Int?
        // Last value before the range, so the line starts at the right height.
        let startKey = dayKey(start)
        last = days.filter { $0.key < startKey }.max { $0.key < $1.key }?.value.masteredTotal
        var result: [(date: Date, total: Int)] = []
        var day = calendar.startOfDay(for: start)
        let lastDay = calendar.startOfDay(for: end)
        while day <= lastDay {
            if calendar.isDate(day, inSameDayAs: now) {
                last = todayTotal
            } else if let saved = days[dayKey(day)]?.masteredTotal {
                last = saved
            }
            if let last { result.append((day, last)) }
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        return result
    }

    /// Marks the day's Tagestraining as done. Returns true only the first time that day,
    /// so the celebration is shown once and not on every later answer.
    @discardableResult
    func markTrainingDone(on date: Date) -> Bool {
        let key = dayKey(date)
        var entry = days[key] ?? DayEntry(goalMinutes: goalMinutes)
        guard !entry.trainingDone else { return false }
        entry.trainingDone = true
        days[key] = entry
        save()
        return true
    }

    private func save() {
        if let data = try? JSONEncoder().encode(days) {
            defaults.set(data, forKey: Self.storageKey)
        }
    }
}
