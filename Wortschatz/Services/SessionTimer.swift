import Foundation
import Observation

/// Counts today's active practice time: it runs only while a study screen is open
/// and the app is in the foreground. Finished intervals are saved in `PracticeLog`,
/// so the total survives relaunches and starts again at zero every new day.
@Observable
final class SessionTimer {
    let log: PracticeLog

    /// Start of the current active interval, or nil while paused.
    private var runningSince: Date?
    private var appActive = false
    /// Number of study screens on screen (a counter, so appear/disappear order doesn't matter).
    private var practiceScreens = 0

    init(log: PracticeLog = PracticeLog()) {
        self.log = log
    }

    var isRunning: Bool { runningSince != nil }

    // MARK: Inputs

    func setAppActive(_ active: Bool, at now: Date = .now) {
        appActive = active
        update(at: now)
    }

    func beginPractice(at now: Date = .now) {
        practiceScreens += 1
        update(at: now)
    }

    func endPractice(at now: Date = .now) {
        practiceScreens = max(0, practiceScreens - 1)
        update(at: now)
    }

    /// Saves the running interval so far (e.g. after each answer), without stopping the timer.
    func flush(at now: Date = .now) {
        guard let start = runningSince, now > start else { return }
        log.add(from: start, to: now)
        runningSince = now
    }

    private func update(at now: Date) {
        if appActive && practiceScreens > 0 { resume(at: now) } else { pause(at: now) }
    }

    // MARK: Interval

    func resume(at now: Date = .now) {
        guard runningSince == nil else { return }
        runningSince = now
    }

    func pause(at now: Date = .now) {
        guard let start = runningSince else { return }
        log.add(from: start, to: now)
        runningSince = nil
    }

    /// Practice time of the day containing `now`, including the running interval.
    func elapsed(at now: Date = .now) -> TimeInterval {
        var total = log.seconds(on: now)
        if let start = runningSince {
            let from = max(start, log.calendar.startOfDay(for: now))
            total += max(0, now.timeIntervalSince(from))
        }
        return total
    }

    /// "mm:ss", or "h:mm:ss" from one hour on.
    static func format(_ interval: TimeInterval) -> String {
        let total = Int(max(0, interval))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let seconds = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%02d:%02d", minutes, seconds)
    }
}
