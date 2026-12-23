import Foundation
import Testing
@testable import Wortschatz

struct SessionTimerTests {
    private static let berlin: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }()

    /// 16.12.2026 10:00 Berlin.
    private let t0 = berlin.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: 10))!

    private func makeLog() -> PracticeLog {
        let defaults = UserDefaults(suiteName: "SessionTimerTests-\(UUID().uuidString)")!
        return PracticeLog(defaults: defaults, calendar: Self.berlin)
    }

    private func makeTimer(_ log: PracticeLog? = nil) -> SessionTimer {
        SessionTimer(log: log ?? makeLog())
    }

    @Test func startsAtZeroAndPaused() {
        let timer = makeTimer()
        #expect(timer.elapsed(at: t0) == 0)
        #expect(!timer.isRunning)
    }

    @Test func runsOnlyWhilePracticingInTheForeground() {
        let timer = makeTimer()
        timer.setAppActive(true, at: t0)
        #expect(!timer.isRunning) // home screen: not practice
        timer.beginPractice(at: t0)
        #expect(timer.elapsed(at: t0.addingTimeInterval(90)) == 90)
        timer.setAppActive(false, at: t0.addingTimeInterval(60))
        // 10 minutes in another app
        timer.setAppActive(true, at: t0.addingTimeInterval(660))
        #expect(timer.elapsed(at: t0.addingTimeInterval(690)) == 90)
        timer.endPractice(at: t0.addingTimeInterval(700))
        #expect(!timer.isRunning)
        #expect(timer.elapsed(at: t0.addingTimeInterval(2000)) == 100)
    }

    @Test func doubleResumeDoesNotResetInterval() {
        let timer = makeTimer()
        timer.resume(at: t0)
        timer.resume(at: t0.addingTimeInterval(30))
        #expect(timer.elapsed(at: t0.addingTimeInterval(60)) == 60)
    }

    @Test func dailyTotalSurvivesARelaunch() {
        let log = makeLog()
        let first = makeTimer(log)
        first.resume(at: t0)
        first.pause(at: t0.addingTimeInterval(300))
        let second = makeTimer(log)
        second.resume(at: t0.addingTimeInterval(1000))
        #expect(second.elapsed(at: t0.addingTimeInterval(1060)) == 360)
    }

    @Test func intervalIsSplitAtMidnight() {
        let log = makeLog()
        let timer = makeTimer(log)
        let late = Self.berlin.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: 23, minute: 55))!
        timer.resume(at: late)
        timer.pause(at: late.addingTimeInterval(600))
        #expect(log.seconds(on: late) == 300)
        #expect(log.seconds(on: late.addingTimeInterval(600)) == 300)
        // The new day only shows its own part, even while running.
        timer.resume(at: late)
        #expect(timer.elapsed(at: late.addingTimeInterval(600)) == 600)
    }

    @Test func flushSavesWithoutStopping() {
        let log = makeLog()
        let timer = makeTimer(log)
        timer.resume(at: t0)
        timer.flush(at: t0.addingTimeInterval(120))
        #expect(log.seconds(on: t0) == 120)
        #expect(timer.isRunning)
        #expect(timer.elapsed(at: t0.addingTimeInterval(180)) == 180)
    }

    @Test func goalUsesTheValueSavedWithEachDay() {
        let log = makeLog()
        log.goalMinutes = 10
        log.add(seconds: 600, on: t0)
        #expect(log.goal(on: t0, now: t0) == 10)
        let tomorrow = t0.addingTimeInterval(86_400)
        log.goalMinutes = 30
        // Yesterday keeps its goal of 10, today uses the new 30.
        #expect(log.goal(on: t0, now: tomorrow) == 10)
        #expect(log.goal(on: t0, now: t0) == 30)
        #expect(log.goal(on: tomorrow, now: tomorrow) == 30)
    }

    @Test func formatsMinutesAndHours() {
        #expect(SessionTimer.format(0) == "00:00")
        #expect(SessionTimer.format(75) == "01:15")
        #expect(SessionTimer.format(3599) == "59:59")
        #expect(SessionTimer.format(3661) == "1:01:01")
    }

    @Test func masteredSeriesCarriesValuesForwardAndUsesLiveTotalToday() {
        let log = makeLog()
        let day1 = t0
        let day3 = t0.addingTimeInterval(2 * 86_400)
        let day4 = t0.addingTimeInterval(3 * 86_400)
        log.recordMastered(total: 4, on: day1)
        log.recordMastered(total: 7, on: day3)
        // day2 has no value of its own (carries 4); day4 is "today" and uses the live total.
        let series = log.masteredSeries(from: day1, to: day4, todayTotal: 9, now: day4)
        #expect(series.map(\.total) == [4, 4, 7, 9])
        // Days before the first value are left out.
        let early = log.masteredSeries(from: day1.addingTimeInterval(-86_400), to: day1, todayTotal: 0, now: day4)
        #expect(early.map(\.total) == [4])
    }
}
