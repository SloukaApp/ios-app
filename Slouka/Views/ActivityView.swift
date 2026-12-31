import SwiftUI

@MainActor @Observable
final class ActivityDashboard {
    var summary: ActivitySummary?
    var failure: String?
    var revision = 0
    private(set) var weekRevision = 0
    var showingCalendar = false

    func refresh(_ library: LibraryManager) async {
        failure = nil
        if summary == nil { summary = library.activity.cachedSummary }
        do {
            let fresh = try await library.activitySummary()
            try Task.checkCancellation()
            summary = fresh
            weekRevision += 1
        } catch {
            guard !Task.isCancelled else { return }
            failure = error.userMessage
        }
    }
}

struct ActivityView: View {
    let library: LibraryManager
    let dashboard: ActivityDashboard

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let summary = dashboard.summary {
                Button { dashboard.showingCalendar = true } label: {
                    VStack(alignment: .leading, spacing: 16) {
                        HStack {
                            Label("Актыўнасць", systemImage: "calendar").font(.title3.bold())
                            Spacer()
                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                        }
                        HStack(spacing: 24) {
                            metric("Серыя дзён", summary.currentStreak)
                            Divider().frame(height: 38)
                            metric("Паўторы за тыдзень", summary.reviewsThisWeek)
                        }
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
                let key = "activity/week/\(summary.timezone)/\(summary.today)"
                ActivitySection(cache: library.cache, key: key, revision: dashboard.weekRevision, saveResult: true, load: {
                    try await library.activeDaysThisWeek(summary)
                }) { active in
                    Button { dashboard.showingCalendar = true } label: {
                        HStack(spacing: 2) {
                            ForEach(Array(summary.week.enumerated()), id: \.element) { index, date in
                                let today = date == summary.today
                                let done = active.contains(date)
                                VStack(spacing: 6) {
                                    Text(["Пн", "Аў", "Ср", "Чц", "Пт", "Сб", "Нд"][index])
                                        .font(.caption.weight(.medium)).foregroundStyle(.secondary)
                                    Circle()
                                        .fill(ArcTheme.gradient.opacity(done ? 1 : 0))
                                        .frame(maxWidth: 36)
                                        .overlay {
                                            Text(String(Int(date.suffix(2)) ?? 0))
                                                .font(.subheadline.monospacedDigit().weight(.medium))
                                                .lineLimit(1).minimumScaleFactor(0.55)
                                                .foregroundStyle(done ? ArcTheme.ink : .primary)
                                        }
                                        .overlay { if today { Circle().strokeBorder(ArcTheme.rose, lineWidth: 1.5).padding(-2) } }
                                        .opacity(date > summary.today ? 0.46 : 1)
                                }
                                .frame(maxWidth: .infinity)
                                .accessibilityElement(children: .combine)
                                .accessibilityValue(done ? "Дзень практыкі" : "")
                            }
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityHint("Адкрыць каляндар")
                }.id(key)
                    .task(id: key) {
                        if let current = ActivityMonth(today: summary.today), let previous = current.shifted(-1) {
                            _ = try? await library.calendar(previous, for: summary)
                        }
                    }
            } else if dashboard.failure == nil {
                ProgressView().accessibilityLabel("Загрузка актыўнасці")
            }
            if let failure = dashboard.failure {
                Text(dashboard.summary == nil ? failure : "Паказаны захаваныя даныя. \(failure)").font(.footnote)
                Button("Паўтарыць") { dashboard.revision += 1 }
            }
        }.dashboardCard()
    }

    private func metric(_ title: String, _ count: Int) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(count, format: .number).font(.title2.bold()).foregroundStyle(ArcTheme.plum)
            Text(title).font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct ActivityDetails: View {
    let library: LibraryManager
    let summary: ActivitySummary
    let current: ActivityMonth
    @Environment(\.dismiss) private var dismiss
    @State private var selection: ActivityMonth?
    private var month: ActivityMonth { selection ?? current }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    LabeledContent("Бягучая серыя", value: summary.streakTitle)
                    LabeledContent("Найлепшая серыя (дні)", value: String(summary.bestStreak))
                    LabeledContent("Паўторы за тыдзень", value: String(summary.reviewsThisWeek))
                    LabeledContent("Паўторы за месяц", value: String(summary.reviewsThisMonth))
                }
                Section {
                    HStack {
                        Button { selection = month.shifted(-1) } label: { Image(systemName: "chevron.left") }
                            .accessibilityLabel("Папярэдні месяц").disabled(month.shifted(-1) == nil)
                        Spacer()
                        Text(month.title).font(.headline)
                        Spacer()
                        Button { selection = month.shifted(1) } label: { Image(systemName: "chevron.right") }
                            .accessibilityLabel("Наступны месяц").disabled(month == current)
                    }
                    .buttonStyle(.bordered)
                    let key = summary.monthKey(month)
                    ActivitySection(cache: library.cache, key: key, load: { [month] in
                        try await library.calendar(month, for: summary)
                    }) { calendar in
                        grid(calendar)
                    }
                    .id(key)
                    .task(id: key) {
                        guard month != current else { return }
                        // Avoid speculative requests for months skipped during fast paging.
                        do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
                        await library.prefetchNeighbors(of: month, for: summary)
                    }
                } header: {
                    Text("Дні з паўторамі")
                } footer: {
                    Text("Часавы пояс · \(summary.timezone)")
                }
            }
            .navigationTitle("Актыўнасць")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Гатова") { dismiss() } } }
        }
    }

    private func grid(_ calendar: ActivityCalendar) -> some View {
        // Measure the entire month at once so the List row has a stable height on iOS 18.
        Grid(horizontalSpacing: 3, verticalSpacing: 6) {
            GridRow {
                ForEach(["Пн", "Аў", "Ср", "Чц", "Пт", "Сб", "Нд"], id: \.self) { name in
                    Text(name).font(.caption).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                }
            }
            ForEach(month.weeks, id: \.self) { week in
                GridRow {
                    ForEach(week.indices, id: \.self) { index in
                        if let day = week[index] {
                            dayCell(day, calendar: calendar)
                        } else {
                            Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                        }
                    }
                }
            }
        }
    }

    private func dayCell(_ day: Int, calendar: ActivityCalendar) -> some View {
        let date = month.date(day: day)
        let today = date == summary.today
        let active = today ? summary.activeToday : date < summary.today && calendar.activeDates.contains(date)
        return Text(String(day))
            .font(.callout.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.65)
            .frame(maxWidth: .infinity, minHeight: 34)
            .foregroundStyle(active ? ArcTheme.ink : .primary)
            .background { if active { Circle().fill(ArcTheme.gradient) } }
            .overlay { if today { Circle().strokeBorder(.primary, lineWidth: 2) } }
            .accessibilityLabel(today ? "Сёння, \(day)" : "\(day)")
            .accessibilityValue(active ? "Дзень практыкі" : "")
    }
}

private struct ActivitySection<Value: Codable, Content: View>: View {
    let cache: LibraryCache
    let key: String
    var revision = 0
    var saveResult = false
    let load: @MainActor () async throws -> Value
    @ViewBuilder let content: (Value) -> Content
    @State private var value: Value?
    @State private var failure: String?
    @State private var retry = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let value { content(value) }
            if let failure {
                Text(value == nil ? failure : "Паказаны захаваныя даныя. \(failure)").font(.footnote)
                Button("Паўтарыць") { retry += 1 }.buttonStyle(.borderless)
            } else if value == nil {
                ProgressView().accessibilityLabel("Загрузка актыўнасці")
            }
        }
        .task(id: [retry, revision]) {
            failure = nil
            if value == nil { value = try? cache.read(key) }
            do {
                let fresh = try await load()
                try Task.checkCancellation()
                value = fresh
                if saveResult { try? cache.transaction { try cache.write(fresh, to: key) } }
            } catch {
                guard !Task.isCancelled, !(error is CancellationError) else { return }
                failure = error.userMessage
            }
        }
    }
}
