import XCTest

@MainActor
final class ActivityTests: XCTestCase {
    func testProfileDateControlsMonthAndLeapDay() async throws {
        let month = try XCTUnwrap(ActivityMonth(today: "2024-02-29"))
        XCTAssertEqual(month.offset, 3)
        XCTAssertEqual(month.dayCount, 29)
        XCTAssertEqual(month.date(day: 1), "2024-02-01")
        XCTAssertEqual(month.shifted(-2)?.date(day: 31), "2023-12-31")
        XCTAssertEqual(month.shifted(1)?.date(day: 1), "2024-03-01")
        XCTAssertNil(ActivityMonth(today: "2023-02-29"))
    }

    func testMonthGridUsesCompleteMondayFirstWeeks() async throws {
        for (date, rows, offset, count) in [
            ("2021-02-01", 4, 0, 28),
            ("2024-02-29", 5, 3, 29),
            ("2026-12-31", 5, 1, 31),
            ("2026-11-01", 6, 6, 30)
        ] {
            let weeks = try XCTUnwrap(ActivityMonth(today: date)).weeks
            XCTAssertEqual(weeks.count, rows, date)
            XCTAssertTrue(weeks.allSatisfy { $0.count == 7 }, date)
            let cells = weeks.flatMap { $0 }
            XCTAssertEqual(cells.firstIndex(of: 1), offset, date)
            XCTAssertEqual(cells.lastIndex(of: count), offset + count - 1, date)
            XCTAssertEqual(cells.compactMap { $0 }, Array(1...count), date)
        }
    }

    func testSummaryAndCalendarRequests() async throws {
        let summary = """
        {"current_streak":21,"best_streak":32,"today":"2026-02-01","timezone":"Europe/Minsk",
         "active_today":false,"reviews_this_week":9,"reviews_this_month":0}
        """
        let calendar = """
        {"year":2026,"month":1,"today":"2026-02-01","timezone":"Europe/Minsk","active_dates":["2026-01-31"]}
        """
        let f = try Fixture([
            .init("GET", "stats/summary", 200, summary),
            .init("GET", "stats/calendar", 200, calendar) { request in
                XCTAssertEqual(request.url?.query, "year=2026&month=1")
                XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer old")
            },
            .init("GET", "stats/calendar", 200, calendar)
        ])
        let stats = try await f.library.fetchActivity()
        XCTAssertEqual(stats.streakTitle, "21 дзень запар")
        XCTAssertFalse(stats.activeToday)
        XCTAssertEqual(stats.reviewsThisWeek, 9)
        let month = try XCTUnwrap(ActivityMonth(today: stats.today))
        let previous = try XCTUnwrap(month.shifted(-1))
        let days = try await f.library.fetchCalendar(previous)
        XCTAssertEqual(days.activeDates, ["2026-01-31"])
        do {
            _ = try await f.library.fetchCalendar(month)
            XCTFail("Expected a mismatched month to be rejected")
        } catch let error as URLError {
            XCTAssertEqual(error.code, .cannotParseResponse)
        }
        await f.server.verify()
    }
}

extension ActivityTests {
    func testWeekCrossesYearAndUsesBothMonths() async throws {
        let summary = ActivitySummary(currentStreak: 2, activeToday: true, today: "2026-01-01", timezone: "Europe/Minsk",
                                      bestStreak: 2, reviewsThisWeek: 5, reviewsThisMonth: 1)
        XCTAssertEqual(summary.week, ["2025-12-29", "2025-12-30", "2025-12-31", "2026-01-01",
                                      "2026-01-02", "2026-01-03", "2026-01-04"])
        let f = try Fixture([
            .init("GET", "stats/calendar", 200, """
                {"year":2025,"month":12,"today":"2026-01-01","timezone":"Europe/Minsk","active_dates":["2025-12-28","2025-12-31"]}
                """),
            .init("GET", "stats/calendar", 200, """
                {"year":2026,"month":1,"today":"2026-01-01","timezone":"Europe/Minsk","active_dates":["2026-01-01"]}
                """)
        ])
        let active = try await f.library.activeDaysThisWeek(summary)
        XCTAssertEqual(active, ["2025-12-31", "2026-01-01"])
        await f.server.verify()
    }

    func testWeekEndingNextMonthOnlyLoadsPastAndPresent() async throws {
        let summary = ActivitySummary(currentStreak: 0, activeToday: false, today: "2026-01-31", timezone: "UTC",
                                      bestStreak: 1, reviewsThisWeek: 0, reviewsThisMonth: 1)
        XCTAssertEqual(summary.week.last, "2026-02-01")
        let f = try Fixture([.init("GET", "stats/calendar", 200, """
            {"year":2026,"month":1,"today":"2026-01-31","timezone":"UTC","active_dates":["2026-01-01"]}
            """)])
        let active = try await f.library.activeDaysThisWeek(summary)
        XCTAssertTrue(active.isEmpty)
        await f.server.verify()
    }
}

extension ActivityTests {
    private var summaryReply: TestServer.Reply {
        .init("GET", "stats/summary", 200, """
            {"current_streak":2,"best_streak":3,"today":"2026-01-15","timezone":"Europe/Minsk",
             "active_today":true,"reviews_this_week":5,"reviews_this_month":10}
            """)
    }

    private func calendarReply(_ year: Int, _ month: Int) -> TestServer.Reply {
        .init("GET", "stats/calendar", 200, """
            {"year":\(year),"month":\(month),"today":"2026-01-15","timezone":"Europe/Minsk","active_dates":["\(year)-\(String(format: "%02d", month))-15"]}
            """) { request in
                XCTAssertEqual(request.url?.query, "year=\(year)&month=\(month)")
            }
    }

    func testSummaryAndMonthSurviveReopenAndExpireAfterThirtyMinutes() async throws {
        let f = try Fixture([summaryReply, calendarReply(2026, 1), summaryReply, calendarReply(2026, 1)])
        let now = try Date("2026-01-15T10:00:00Z", strategy: .iso8601)
        let summary = try await f.library.activitySummary(at: now)
        let month = try XCTUnwrap(ActivityMonth(today: summary.today))
        _ = try await f.library.calendar(month, for: summary, at: now)
        let reopened = LibraryManager(api: f.api, account: f.account, cache: f.library.cache)
        XCTAssertEqual(reopened.activity.cachedSummary?.currentStreak, 2)
        for seconds in [1799.0, 1800.0] {
            let time = now.addingTimeInterval(seconds)
            let current = try await reopened.activitySummary(at: time)
            _ = try await reopened.calendar(month, for: current, at: time)
        }
        await f.server.verify()
    }

    func testWeekAndCalendarShareTheSameRequest() async throws {
        let f = try Fixture([summaryReply, calendarReply(2026, 1)])
        let summary = try await f.library.activitySummary()
        let month = try XCTUnwrap(ActivityMonth(today: summary.today))
        async let week = f.library.activeDaysThisWeek(summary)
        async let calendar = f.library.calendar(month, for: summary)
        let (days, data) = try await (week, calendar)
        XCTAssertEqual(days, data.activeDates)
        await f.server.verify()
    }

    func testPrefetchDoesNotRequestFutureMonthsOrReloadClosedMonths() async throws {
        let f = try Fixture([summaryReply, calendarReply(2025, 12), calendarReply(2025, 11), calendarReply(2026, 1)])
        let summary = try await f.library.activitySummary()
        let current = try XCTUnwrap(ActivityMonth(today: summary.today))
        let previous = try XCTUnwrap(current.shifted(-1))
        await f.library.prefetchNeighbors(of: current, for: summary)
        _ = try await f.library.calendar(previous, for: summary, at: .now.addingTimeInterval(86400))
        await f.library.prefetchNeighbors(of: previous, for: summary)
        await f.server.verify()
    }

    func testPracticeForcesRefreshAndTimezoneChangeClearsSnapshots() async throws {
        let f = try Fixture([summaryReply, calendarReply(2026, 1), summaryReply, calendarReply(2026, 1)])
        let now = try Date("2026-01-15T10:00:00Z", strategy: .iso8601)
        let summary = try await f.library.activitySummary(at: now)
        let month = try XCTUnwrap(ActivityMonth(today: summary.today))
        _ = try await f.library.calendar(month, for: summary, at: now)
        f.library.activity.invalidate()
        XCTAssertNotNil(f.library.activity.cachedSummary)
        _ = try await f.library.activitySummary(at: now)
        _ = try await f.library.calendar(month, for: summary, at: now)
        f.library.activity.invalidate(timezoneChanged: true)
        XCTAssertNil(f.library.activity.cachedSummary)
        XCTAssertNil(try f.library.cache.read(summary.monthKey(month), as: ActivityCalendar.self))
        await f.server.verify()
    }

    func testLocalMidnightExpiresSummaryAndOfflineRefreshKeepsSnapshot() async throws {
        let f = try Fixture([summaryReply, .init("GET", "stats/summary", 0)])
        let now = try Date("2026-01-15T20:59:59Z", strategy: .iso8601)
        let summary = try await f.library.activitySummary(at: now)
        XCTAssertTrue(summary.isCurrentDay(at: now))
        XCTAssertFalse(summary.isCurrentDay(at: now.addingTimeInterval(1)))
        do {
            _ = try await f.library.activitySummary(at: now.addingTimeInterval(1))
            XCTFail("Expected a refresh at midnight in Minsk")
        } catch is URLError {}
        XCTAssertEqual(f.library.activity.cachedSummary?.today, "2026-01-15")
        await f.server.verify()
    }
}

extension ActivityTests {
    func testInvalidatedMonthCannotBeWrittenByLateResponse() async throws {
        let f = try Fixture([summaryReply])
        let summary = try await f.library.activitySummary()
        let month = try XCTUnwrap(ActivityMonth(today: summary.today))
        let activity = f.library.activity
        do {
            _ = try await activity.calendar(month, summary: summary, at: .now) {
                // Simulate a transport which completes despite cancellation.
                activity.invalidate(timezoneChanged: true)
                return ActivityCalendar(year: month.year, month: month.month, today: summary.today,
                                        timezone: summary.timezone, activeDates: [summary.today])
            }
            XCTFail("An invalidated request must not return stale data")
        } catch is CancellationError {}
        XCTAssertNil(try f.library.cache.read(summary.monthKey(month), as: ActivityCalendar.self))
        await f.server.verify()
    }
}
