import SwiftData
import WidgetKit

extension WorkSummary {
    /// Ricalcola dal database e, se è cambiato, avvisa widget e controllo. Dopo ogni timbratura e quando l'app
    /// si apre o si chiude.
    @MainActor static func update(_ c: ModelContext, now: Date = .now) {
        let cal = Calendar.current
        let today = cal.startOfDay(for: now)
        let week = cal.dateInterval(of: .weekOfYear, for: now) ?? DateInterval(start: today, duration: 7 * 86400)
        var s = WorkSummary(day: today, week: week.start)
        if let e = Clock.running(c) {
            s.job = e.job?.name
            s.since = e.start
            s.state = Clock.state(e)
        }
        for j in (try? c.fetch(FetchDescriptor<Job>())) ?? [] where !j.archived {
            let closed = j.entries.filter { $0.end != nil }
            s.doneToday += closed.filter { $0.start >= today }.reduce(0) { $0 + Logic.worked($1.shift) }
            let r = Logic.report(shifts: closed.map(\.shift), leaves: j.absences.map(\.leave),
                                 contract: j.kind == .employee ? j.contract(on:) : nil, from: week.start, to: week.end, now: now)
            s.doneWeek += r.worked + r.covered
            if j.kind == .employee {
                s.expectedToday += j.expected(on: now)
                s.expectedWeek += j.expected(from: week.start, to: week.end)
            }
        }
        guard s != read() else { return }
        s.save()
        WidgetCenter.shared.reloadAllTimelines()
        ControlCenter.shared.reloadAllControls()
    }
}
