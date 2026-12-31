import Foundation

struct ActivitySummary: Codable {
    let currentStreak: Int
    let activeToday: Bool
    let today: String
    let timezone: String
    let bestStreak: Int
    let reviewsThisWeek: Int
    let reviewsThisMonth: Int

    var streakTitle: String {
        let unit: String
        switch (currentStreak % 100, currentStreak % 10) {
        case (11...14, _): unit = "дзён"
        case (_, 1): unit = "дзень"
        case (_, 2...4): unit = "дні"
        default: unit = "дзён"
        }
        return "\(currentStreak) \(unit) запар"
    }
}

// Server dates are already local to the profile. UTC keeps them independent of the device's zone.
struct ActivityMonth: Hashable {
    static let calendar: Calendar = {
        var value = Calendar(identifier: .iso8601)
        value.timeZone = .gmt
        value.locale = Locale(identifier: "be_BY")
        value.firstWeekday = 2
        return value
    }()
    static let iso = Date.ISO8601FormatStyle().year().month().day()
    let start: Date

    init?(today: String) {
        guard let date = try? Self.iso.parse(today), Self.iso.format(date) == today,
              let start = Self.calendar.dateInterval(of: .month, for: date)?.start else { return nil }
        self.start = start
    }

    var year: Int { Self.calendar.component(.year, from: start) }
    var month: Int { Self.calendar.component(.month, from: start) }
    var title: String { "\(Self.calendar.standaloneMonthSymbols[month - 1].capitalized) \(year)" }
    var offset: Int { (Self.calendar.component(.weekday, from: start) + 5) % 7 }
    var dayCount: Int { Self.calendar.range(of: .day, in: .month, for: start)!.count }

    var weeks: [[Int?]] {
        let days = 1...dayCount
        return stride(from: 1 - offset, through: days.upperBound, by: 7).map { monday in
            (monday..<(monday + 7)).map { days.contains($0) ? $0 : nil }
        }
    }

    func date(day: Int) -> String { String(format: "%04d-%02d-%02d", year, month, day) }

    func shifted(_ delta: Int) -> Self? {
        guard let date = Self.calendar.date(byAdding: .month, value: delta, to: start),
              Self.calendar.component(.era, from: date) == 1 else { return nil }
        return ActivityMonth(today: Self.iso.format(date))
    }
}

struct ActivityCalendar: Codable {
    let year: Int
    let month: Int
    let today: String
    let timezone: String
    let activeDates: Set<String>
}

extension LibraryManager {
    func fetchActivity() async throws -> ActivitySummary {
        let summary: ActivitySummary = try await api.request("GET", "stats/summary", owner: account.sessionId)
        guard ActivityMonth(today: summary.today) != nil else { throw URLError(.cannotParseResponse) }
        return summary
    }

    func fetchCalendar(_ month: ActivityMonth) async throws -> ActivityCalendar {
        let result: ActivityCalendar = try await api.request("GET", "stats/calendar", owner: account.sessionId,
            query: [.init(name: "year", value: String(month.year)), .init(name: "month", value: String(month.month))])
        guard result.year == month.year, result.month == month.month else { throw URLError(.cannotParseResponse) }
        return result
    }
}

extension ActivitySummary {
    var week: [String] {
        let calendar = ActivityMonth.calendar
        guard let date = try? ActivityMonth.iso.parse(today),
              let start = calendar.dateInterval(of: .weekOfYear, for: date)?.start else { return [] }
        return (0..<7).compactMap { offset in
            calendar.date(byAdding: .day, value: offset, to: start).map { ActivityMonth.iso.format($0) }
        }
    }
}

extension LibraryManager {
    func activeDaysThisWeek(_ summary: ActivitySummary) async throws -> Set<String> {
        let week = summary.week
        guard let first = week.first, let start = ActivityMonth(today: first),
              let current = ActivityMonth(today: summary.today) else { throw URLError(.cannotParseResponse) }
        var active = Set<String>()
        for month in start == current ? [current] : [start, current] {
            try Task.checkCancellation()
            let data = try await calendar(month, for: summary)
            active.formUnion(data.activeDates)
        }
        if summary.activeToday { active.insert(summary.today) }
        return active.intersection(week.filter { $0 <= summary.today })
    }
}

extension ActivitySummary {
    func isCurrentDay(at date: Date) -> Bool {
        guard let zone = TimeZone(identifier: timezone) else { return false }
        var format = ActivityMonth.iso
        format.timeZone = zone
        return today == format.format(date)
    }

    func monthKey(_ month: ActivityMonth) -> String {
        "activity/\(timezone)/\(month.year)/\(month.month)"
    }
}

// One store per signed-in library. Keep the existing SwiftData keys readable after upgrades.
@MainActor
final class ActivityStore {
    private let cache: LibraryCache
    private var summaryTask: Task<ActivitySummary, Error>?
    private var requests: [String: Task<ActivityCalendar, Error>] = [:]
    private let summaryKey = "activity/summary"
    private let freshness: TimeInterval = 30 * 60

    init(cache: LibraryCache) { self.cache = cache }

    var cachedSummary: ActivitySummary? { try? cache.read(summaryKey) }

    private func recent(_ key: String, at now: Date) -> Bool {
        guard let date = try? cache.read(key + "/updated", as: Date.self) else { return false }
        return (0..<freshness).contains(now.timeIntervalSince(date))
    }

    private func save(_ value: some Encodable, key: String, at now: Date) {
        try? cache.transaction {
            try cache.write(value, to: key)
            try cache.write(now, to: key + "/updated")
        }
    }

    private func cancelMonths() {
        for task in requests.values { task.cancel() }
        requests.removeAll()
    }

    func invalidate(timezoneChanged: Bool = false) {
        summaryTask?.cancel()
        summaryTask = nil
        cancelMonths()
        try? cache.transaction {
            if timezoneChanged {
                try cache.removeTree("activity")
            } else {
                // Retain the last snapshot while refreshing the affected month.
                try cache.removeTree(summaryKey + "/updated")
                if let summary = cachedSummary, let month = ActivityMonth(today: summary.today) {
                    try cache.removeTree(summary.monthKey(month) + "/updated")
                }
            }
        }
    }

    func summary(at now: Date, load: @escaping @MainActor () async throws -> ActivitySummary) async throws -> ActivitySummary {
        try Task.checkCancellation()
        if let saved = cachedSummary, saved.isCurrentDay(at: now), recent(summaryKey, at: now) { return saved }
        if let summaryTask { return try await summaryTask.value }
        let task = Task {
            defer { if !Task.isCancelled { summaryTask = nil } }
            let data = try await load()
            try Task.checkCancellation()
            if let previous = cachedSummary, previous.timezone != data.timezone {
                cancelMonths()
                try? cache.transaction { try cache.removeTree("activity") }
            }
            save(data, key: summaryKey, at: now)
            return data
        }
        summaryTask = task
        return try await task.value
    }

    func calendar(_ month: ActivityMonth, summary: ActivitySummary, at now: Date,
                  load: @escaping @MainActor () async throws -> ActivityCalendar) async throws -> ActivityCalendar {
        try Task.checkCancellation()
        let key = summary.monthKey(month)
        if let saved = try? cache.read(key, as: ActivityCalendar.self), saved.timezone == summary.timezone {
            // A month first loaded while still in progress needs one final refresh after rollover.
            let lastDay = month.date(day: month.dayCount)
            let complete = summary.today > lastDay && saved.today > lastDay
            let current = summary.today <= lastDay && saved.today == summary.today && recent(key, at: now)
                && saved.activeDates.contains(summary.today) == summary.activeToday
            if complete || current { return saved }
        }
        if let pending = requests[key] { return try await pending.value }
        let task = Task {
            defer { if !Task.isCancelled { requests[key] = nil } }
            let data = try await load()
            try Task.checkCancellation()
            guard data.timezone == summary.timezone else { throw URLError(.cannotParseResponse) }
            save(data, key: key, at: now)
            return data
        }
        requests[key] = task
        return try await task.value
    }
}

extension LibraryManager {
    func activitySummary(at now: Date = .now) async throws -> ActivitySummary {
        try await activity.summary(at: now) { try await self.fetchActivity() }
    }

    func calendar(_ month: ActivityMonth, for summary: ActivitySummary, at now: Date = .now) async throws -> ActivityCalendar {
        try await activity.calendar(month, summary: summary, at: now) { try await self.fetchCalendar(month) }
    }

    func prefetchNeighbors(of month: ActivityMonth, for summary: ActivitySummary) async {
        guard let current = ActivityMonth(today: summary.today) else { return }
        for offset in [-1, 1] {
            guard !Task.isCancelled else { return }
            guard let neighbor = month.shifted(offset), neighbor.start <= current.start else { continue }
            _ = try? await calendar(neighbor, for: summary)
        }
    }
}
