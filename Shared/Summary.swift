import Foundation

/// Quello che serve a widget e controllo, scritto dall'app nel contenitore condiviso: il widget non apre il database.
struct WorkSummary: Codable, Equatable {
    static let group = "group.it.mar7yyy.employyyer"
    private static let defaults = UserDefaults(suiteName: group) ?? .standard

    /// Turno in corso: lavoro, inizio vero (per «dalle»), stato del timer.
    var job: String?
    var since: Date?
    var state: WorkAttributes.ContentState?
    /// Turni già chiusi iniziati oggi.
    var doneToday: TimeInterval = 0
    var expectedToday: TimeInterval = 0
    /// Turni chiusi e assenze della settimana.
    var doneWeek: TimeInterval = 0
    var expectedWeek: TimeInterval = 0
    /// Giorno e settimana a cui si riferiscono i totali: passata la mezzanotte non valgono più.
    var day = Date.distantPast
    var week = Date.distantPast

    var running: Bool { state != nil }

    /// Lavorato oggi all'ora `t`, turno in corso compreso (anche passata la mezzanotte, finché l'app non ricalcola);
    /// i turni chiusi solo se i totali sono di oggi.
    func today(at t: Date) -> TimeInterval {
        (Calendar.current.isDate(day, inSameDayAs: t) ? doneToday : 0) + (state?.worked(at: t) ?? 0)
    }

    func thisWeek(at t: Date) -> (done: TimeInterval, expected: TimeInterval) {
        let same = Calendar.current.dateInterval(of: .weekOfYear, for: t)?.start == week
        return ((same ? doneWeek : 0) + (state?.worked(at: t) ?? 0), same ? expectedWeek : 0)
    }

    static func read() -> WorkSummary {
        defaults.data(forKey: "summary").flatMap { try? JSONDecoder().decode(WorkSummary.self, from: $0) } ?? WorkSummary()
    }

    func save() { Self.defaults.set(try? JSONEncoder().encode(self), forKey: "summary") }
}

extension WorkAttributes.ContentState {
    /// Tempo lavorato nel turno all'ora `t` (fermo durante la pausa).
    func worked(at t: Date) -> TimeInterval { max(0, (pausedAt ?? t).timeIntervalSince(start)) }
}
