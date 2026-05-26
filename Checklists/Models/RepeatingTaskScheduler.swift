//
//  RepeatingTaskScheduler.swift
//  Checklists
//

import Foundation
import CoreData

/// Lazy / on-open scheduler for `RepeatingTaskList`. Apple apps can't
/// reliably wake at a scheduled time, so we catch up whenever the app
/// launches or comes to the foreground.
///
/// Per the user spec: at most one instance is created per list per
/// catch-up pass — the most-recent missed fire. No backfill flood.
@MainActor
enum RepeatingTaskScheduler {

    enum Frequency: String {
        case daily
        case workdays
        case weekly
        case monthly
    }

    /// Mon–Sat as a weekday bitmask (Mon=1 .. Sat=32 → 63).
    private static let workdaysMask: Int16 = 1 | 2 | 4 | 8 | 16 | 32

    /// Weekday bitmask: Mon=1, Tue=2, Wed=4, Thu=8, Fri=16, Sat=32, Sun=64.
    /// `127` = every day; useful when frequencyKind == .daily.
    enum Weekday: Int16, CaseIterable {
        case mon = 1, tue = 2, wed = 4, thu = 8, fri = 16, sat = 32, sun = 64

        /// `Calendar.component(.weekday, …)` returns 1=Sun, 2=Mon, … 7=Sat.
        static func from(calendarWeekday w: Int) -> Weekday {
            switch w {
            case 1: return .sun
            case 2: return .mon
            case 3: return .tue
            case 4: return .wed
            case 5: return .thu
            case 6: return .fri
            case 7: return .sat
            default: return .mon
            }
        }
    }

    /// Walk every active `RepeatingTaskList`. For each, find the most
    /// recent scheduled fire-time strictly between `lastFiredAt` and
    /// `now`. If one exists, spawn a `Checklist` via `ChecklistFactory`
    /// and stamp `lastFiredAt` to that fire-time (NOT `now` — so a
    /// repeat catch-up within the same period doesn't double-fire).
    /// Returns the number of newly-created instances.
    @discardableResult
    static func catchUp(now: Date = .now,
                        in context: NSManagedObjectContext) -> Int {
        let request = RepeatingTaskList.fetchRequest()
        request.predicate = NSPredicate(format: "isActive == YES")
        guard let lists = try? context.fetch(request) else { return 0 }

        var created = 0
        for list in lists {
            guard let template = list.template else { continue }
            guard let fireDate = mostRecentMissedFire(now: now,
                                                       since: list.lastFiredAt,
                                                       list: list) else { continue }
            let title = "\(list.name ?? "") – \(fireDate.formatted(date: .abbreviated, time: .omitted))"
                .trimmingCharacters(in: .whitespaces)
            let checklist = ChecklistFactory.makeChecklist(
                from: template,
                responsible: list.responsible,
                vendor: nil,
                title: title,
                notes: "",
                in: context)
            checklist.repeatingTaskList = list
            list.lastFiredAt = fireDate
            list.updatedAt = now
            created += 1
        }

        if created > 0 {
            try? context.save()
        }
        return created
    }

    /// Creates a single Checklist instance for the given list and date
    /// without touching `lastFiredAt`. Use this for backdated entries
    /// (e.g. recording cleaning shifts that happened before the app was
    /// installed). Title mirrors the auto-fired format. Returns nil if
    /// the list has no template.
    @discardableResult
    static func createManual(for list: RepeatingTaskList,
                              at date: Date,
                              in context: NSManagedObjectContext) -> Checklist? {
        guard let template = list.template else { return nil }
        let title = "\(list.name ?? "") – \(date.formatted(date: .abbreviated, time: .omitted))"
            .trimmingCharacters(in: .whitespaces)
        let checklist = ChecklistFactory.makeChecklist(
            from: template,
            responsible: list.responsible,
            vendor: nil,
            title: title,
            notes: "",
            in: context)
        checklist.repeatingTaskList = list
        checklist.createdAt = date  // honour the chosen (possibly backdated) date
        list.updatedAt = Date()
        return checklist
    }

    /// The most-recent scheduled fire-time strictly before `now` and
    /// strictly after `since`. Nil if no fire is due. Catch-up policy:
    /// only goes back **one period** — daily looks at today, weekly walks
    /// back up to 6 days, monthly looks at this month's `monthDay`.
    static func mostRecentMissedFire(now: Date,
                                      since: Date?,
                                      list: RepeatingTaskList) -> Date? {
        let kind = Frequency(rawValue: list.frequencyKind ?? "") ?? .daily
        guard let timeOfDay = parseTimeOfDay(list.timeOfDay) else { return nil }
        let cal = Calendar(identifier: .gregorian)

        switch kind {
        case .daily:
            return fireForDay(now, time: timeOfDay, cal: cal)
                .flatMap { isInWindow($0, now: now, since: since) ? $0 : nil }

        case .workdays, .weekly:
            let mask: Int16 = (kind == .workdays) ? Self.workdaysMask : list.weekdayMask
            // Walk back up to 7 days (today + 6 prior).
            for delta in 0..<7 {
                guard let candidateDay = cal.date(byAdding: .day, value: -delta, to: now) else { continue }
                let cwd = cal.component(.weekday, from: candidateDay)
                let weekdayBit = Weekday.from(calendarWeekday: cwd).rawValue
                if (mask & weekdayBit) == 0 { continue }
                guard let fire = fireForDay(candidateDay, time: timeOfDay, cal: cal) else { continue }
                if isInWindow(fire, now: now, since: since) { return fire }
            }
            return nil

        case .monthly:
            let monthDay = Int(list.monthDay)
            var components = cal.dateComponents([.year, .month], from: now)
            components.day = monthDay
            components.hour = timeOfDay.hour
            components.minute = timeOfDay.minute
            guard let fire = cal.date(from: components) else { return nil }
            return isInWindow(fire, now: now, since: since) ? fire : nil
        }
    }

    // MARK: - Helpers

    private static func fireForDay(_ day: Date,
                                    time: (hour: Int, minute: Int),
                                    cal: Calendar) -> Date? {
        cal.date(bySettingHour: time.hour, minute: time.minute, second: 0, of: day)
    }

    private static func isInWindow(_ fire: Date, now: Date, since: Date?) -> Bool {
        guard fire <= now else { return false }
        if let since, fire <= since { return false }
        return true
    }

    private static func parseTimeOfDay(_ raw: String?) -> (hour: Int, minute: Int)? {
        guard let raw, let colon = raw.firstIndex(of: ":") else { return nil }
        guard let hour = Int(raw[..<colon]),
              let minute = Int(raw[raw.index(after: colon)...]) else { return nil }
        guard (0...23).contains(hour), (0...59).contains(minute) else { return nil }
        return (hour, minute)
    }
}
