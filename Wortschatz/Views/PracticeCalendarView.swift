import Charts
import SwiftData
import SwiftUI

/// „Kalender“: practiced minutes per day, coloured by the daily goal, with a star for a completed Tagestraining.
struct PracticeCalendarView: View {
    @Environment(\.sessionTimer) private var sessionTimer
    /// Any date inside the month on screen.
    @State private var month = Date.now
    @Query(filter: #Predicate<Word> { $0.inCurrentList }) private var words: [Word]

    var body: some View {
        NavigationStack {
            ScrollView {
                if let timer = sessionTimer {
                    // Refreshes so today's minutes and the day change stay current.
                    TimelineView(.periodic(from: .now, by: 30)) { context in
                        CalendarContent(timer: timer, log: timer.log, month: $month, now: context.date,
                                        masteredNow: words.filter(\.isMastered).count)
                    }
                    .padding()
                } else {
                    ContentUnavailableView("Kein Kalender", systemImage: "calendar")
                }
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Kalender")
            .toolbar { SessionTimerToolbar() }
        }
    }
}

private struct CalendarContent: View {
    let timer: SessionTimer
    let log: PracticeLog
    @Binding var month: Date
    let now: Date
    /// Mastered words right now (the value for today in the chart).
    let masteredNow: Int

    /// Same days as the log, weeks starting on Monday.
    private var calendar: Calendar {
        var calendar = log.calendar
        calendar.firstWeekday = 2
        return calendar
    }

    private static let monthStyle = Date.FormatStyle()
        .month(.wide).year()
        .locale(Locale(identifier: "de_DE"))

    private static let weekdays = ["Mo", "Di", "Mi", "Do", "Fr", "Sa", "So"]
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 7)

    var body: some View {
        VStack(spacing: 20) {
            VStack(spacing: 12) {
                monthHeader
                LazyVGrid(columns: columns, spacing: 6) {
                    ForEach(Self.weekdays, id: \.self) { day in
                        Text(day)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    ForEach(Array(cells.enumerated()), id: \.offset) { _, date in
                        if let date {
                            DayCell(date: date, state: state(of: date), minutes: minutes(on: date),
                                    isToday: calendar.isDate(date, inSameDayAs: now),
                                    star: log.trainingDone(on: date))
                        } else {
                            Color.clear.frame(height: 1)
                        }
                    }
                }
            }
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(Color(.secondarySystemGroupedBackground))
            )

            todayCard
            legend
            masteredChart
        }
    }

    // MARK: Month

    private var monthHeader: some View {
        HStack {
            Button { shiftMonth(-1) } label: {
                Image(systemName: "chevron.left")
            }
            .accessibilityLabel("Vorheriger Monat")
            Spacer()
            Text(month.formatted(Self.monthStyle))
                .font(.headline)
            Spacer()
            Button { shiftMonth(1) } label: {
                Image(systemName: "chevron.right")
            }
            .accessibilityLabel("Nächster Monat")
        }
        .font(.headline)
        .padding(.horizontal, 4)
    }

    private func shiftMonth(_ value: Int) {
        if let date = calendar.date(byAdding: .month, value: value, to: month) {
            withAnimation(.snappy) { month = date }
        }
    }

    /// nil = empty slot before the 1st, so the 1st lands on its weekday.
    private var cells: [Date?] {
        guard let interval = calendar.dateInterval(of: .month, for: month),
              let range = calendar.range(of: .day, in: .month, for: month) else { return [] }
        let first = interval.start
        let weekday = calendar.component(.weekday, from: first)
        let offset = (weekday - calendar.firstWeekday + 7) % 7
        let days = range.compactMap { calendar.date(byAdding: .day, value: $0 - 1, to: first) }
        return Array(repeating: nil, count: offset) + days
    }

    // MARK: Day state

    private func minutes(on date: Date) -> Int {
        if calendar.isDate(date, inSameDayAs: now) { return Int(timer.elapsed(at: now) / 60) }
        return log.minutes(on: date)
    }

    private func state(of date: Date) -> DayState {
        let day = calendar.startOfDay(for: date)
        let today = calendar.startOfDay(for: now)
        if day > today { return .future }
        if day < calendar.startOfDay(for: log.firstTrackedDate) { return .untracked }
        let goal = log.goal(on: date, now: now)
        return minutes(on: date) >= goal ? .reached : .missed
    }

    // MARK: Today

    private var todayCard: some View {
        let done = minutes(on: now)
        let goal = log.goalMinutes
        let reached = done >= goal
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Heute", systemImage: reached ? "checkmark.seal.fill" : "timer")
                    .font(.headline)
                    .foregroundStyle(reached ? Genus.das.text : .primary)
                Spacer()
                if log.trainingDone(on: now) {
                    Image(systemName: "star.fill")
                        .foregroundStyle(.yellow)
                        .accessibilityLabel("Tagestraining geschafft")
                }
                Text("\(done) von \(goal) Min.")
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            ProgressView(value: Double(min(done, goal)), total: Double(max(goal, 1)))
                .tint(reached ? Genus.das.color : Genus.die.color)
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    // MARK: Mastered chart

    /// One point per day of the month on screen, up to today.
    private var masteredPoints: [(date: Date, total: Int)] {
        guard let interval = calendar.dateInterval(of: .month, for: month),
              let lastOfMonth = calendar.date(byAdding: .day, value: -1, to: interval.end) else { return [] }
        let end = min(lastOfMonth, calendar.startOfDay(for: now))
        guard end >= interval.start else { return [] }
        return log.masteredSeries(from: interval.start, to: end, todayTotal: masteredNow, now: now)
    }

    private var masteredChart: some View {
        let points = masteredPoints
        return VStack(alignment: .leading, spacing: 10) {
            Label("Gemeisterte Wörter", systemImage: "chart.line.uptrend.xyaxis")
                .font(.headline)
            if points.isEmpty {
                Text("Keine Daten für diesen Monat.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                Chart(points, id: \.date) { point in
                    LineMark(x: .value("Tag", point.date, unit: .day),
                             y: .value("Gemeistert", point.total))
                        .foregroundStyle(Genus.das.color)
                        .interpolationMethod(.monotone)
                    PointMark(x: .value("Tag", point.date, unit: .day),
                              y: .value("Gemeistert", point.total))
                        .foregroundStyle(Genus.das.color)
                        .symbolSize(points.count > 15 ? 14 : 30)
                }
                .chartYScale(domain: .automatic(includesZero: false))
                .chartXAxis {
                    AxisMarks(values: .stride(by: .day, count: 7)) { _ in
                        AxisGridLine()
                        AxisValueLabel(format: .dateTime.day())
                    }
                }
                .frame(height: 180)
                .accessibilityLabel("Gemeisterte Wörter pro Tag, aktuell \(points.last?.total ?? 0)")
            }
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    private var legend: some View {
        HStack(spacing: 14) {
            legendItem(color: Genus.das.color, text: "Ziel erreicht")
            legendItem(color: Genus.die.color, text: "Ziel verpasst")
            HStack(spacing: 4) {
                Image(systemName: "star.fill").foregroundStyle(.yellow)
                Text("Tagestraining")
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity)
    }

    private func legendItem(color: Color, text: String) -> some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 3).fill(color).frame(width: 12, height: 12)
            Text(text)
        }
    }
}

private enum DayState {
    /// Before 15.12.2026: not judged.
    case untracked
    case future
    case reached
    case missed
}

private struct DayCell: View {
    let date: Date
    let state: DayState
    let minutes: Int
    let isToday: Bool
    let star: Bool

    private var fill: Color {
        switch state {
        case .reached: Genus.das.color
        case .missed: Genus.die.color
        case .future, .untracked: Color(.systemGroupedBackground)
        }
    }

    private var foreground: Color {
        switch state {
        case .reached, .missed: .white
        case .future: .primary
        case .untracked: .secondary
        }
    }

    private var showsMinutes: Bool { state == .reached || state == .missed }

    var body: some View {
        VStack(spacing: 1) {
            Text(date.formatted(.dateTime.day()))
                .font(.subheadline.weight(isToday ? .bold : .semibold))
            if showsMinutes {
                Text("\(minutes)′")
                    .font(.caption2.monospacedDigit())
                    .opacity(0.9)
            }
        }
        .foregroundStyle(foreground)
        .frame(maxWidth: .infinity, minHeight: 44)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(fill))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(isToday ? Color.primary.opacity(0.55) : .clear, lineWidth: 2)
        )
        .overlay(alignment: .topTrailing) {
            if star {
                Image(systemName: "star.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(.yellow)
                    .shadow(color: .black.opacity(0.25), radius: 1)
                    .offset(x: 3, y: -3)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    private var accessibilityText: String {
        var text = date.formatted(Date.FormatStyle(date: .long).locale(Locale(identifier: "de_DE")))
        switch state {
        case .reached: text += ", \(minutes) Minuten, Ziel erreicht"
        case .missed: text += ", \(minutes) Minuten, Ziel verpasst"
        case .future, .untracked: break
        }
        if star { text += ", Tagestraining geschafft" }
        return text
    }
}

#Preview {
    PracticeCalendarView()
        .environment(\.sessionTimer, SessionTimer())
}
