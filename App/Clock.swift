import ActivityKit
import SwiftData
import SwiftUI

/// Timbratura: ogni tocco finisce subito nel database, così se l'app muore il turno in corso resta.
@MainActor enum Clock {
    private static var activity: Activity<WorkAttributes>?

    /// `at` prima di adesso: «ho iniziato un quarto d'ora fa».
    static func start(_ job: Job, in c: ModelContext, at: Date = .now) {
        let e = WorkEntry(job: nil, start: min(at, .now))
        c.insert(e)
        e.job = job // relazioni dopo l'insert: prima SwiftData può non collegarle
        if job.kind == .freelance { e.rateCents = job.rateCents }
        save(c)
        live(e, fresh: true)
    }

    static func pause(_ e: WorkEntry) {
        guard e.end == nil, !e.isPaused else { return }
        e.breaks.append(Break(start: .now))
        save(e.modelContext)
        live(e)
    }

    static func resume(_ e: WorkEntry) {
        guard e.isPaused else { return }
        var b = e.breaks
        b[b.count - 1].end = .now
        e.breaks = b
        save(e.modelContext)
        live(e)
    }

    /// `at` prima di adesso: «ho finito un quarto d'ora fa» (vedi `Logic.close`).
    static func stop(_ e: WorkEntry, at: Date = .now) {
        let s = Logic.close(e.shift, at: min(at, .now))
        e.breaks = s.breaks
        e.end = s.end
        save(e.modelContext)
        live(nil)
    }

    /// Fine toccata per sbaglio: il turno torna aperto, come se non si fosse mai fermato.
    static func reopen(_ e: WorkEntry) {
        guard e.end != nil else { return }
        e.end = nil
        save(e.modelContext)
        live(e, fresh: true)
    }

    /// Dopo una modifica a mano dell'inizio di un turno in corso.
    static func refresh(_ e: WorkEntry) {
        live(e)
        Store.changed()
    }

    static func state(_ e: WorkEntry) -> WorkAttributes.ContentState {
        let done = e.breaks.filter { $0.end != nil }
        return .init(start: e.start.addingTimeInterval(Logic.breakTime(done, until: .distantFuture)),
                     pausedAt: e.isPaused ? e.breaks.last?.start : nil)
    }

    /// Il turno aperto, se c'è.
    static func running(_ c: ModelContext) -> WorkEntry? {
        try? c.fetch(FetchDescriptor<WorkEntry>(predicate: #Predicate { $0.end == nil })).first
    }

    /// All'avvio: la Live Activity del turno aperto resta (o ne nasce una), le altre si chiudono.
    static func restore(_ c: ModelContext) {
        if let e = running(c) { live(e) } else { live(nil) }
    }

    private static func save(_ c: ModelContext?) {
        try? c?.save()
        Store.changed()
    }

    /// shortcut: iOS chiude da sé una Live Activity dopo 8 h; il turno resta aperto e la Live Activity torna
    /// alla prossima apertura dell'app (`Clock.restore`) o al prossimo tasto (Pausa, Siri).
    /// `fresh`: turno nuovo, si chiude quella che c'era. Senza, si aggiorna quella viva, anche se l'ha aperta
    /// un'altra esecuzione dell'app (Siri e i pulsanti della Live Activity possono partire ad app chiusa).
    private static func live(_ e: WorkEntry?, fresh: Bool = false) {
        let all = Activity<WorkAttributes>.activities
        // quella chiusa da iOS (dopo 8 h) non conta: alla prossima pausa ne nasce una nuova
        let alive = ([activity].compactMap { $0 } + all).first { [.active, .stale, .pending].contains($0.activityState) }
        // il nome del lavoro è fisso nella Live Activity: cambiato il lavoro del turno, ne serve una nuova
        let keep = e == nil || fresh || alive?.attributes.jobName != (e?.job?.name ?? "Lavoro") ? nil : alive
        for a in all where a.id != keep?.id {
            Task { await a.end(nil, dismissalPolicy: .immediate) }
        }
        activity = keep
        guard let e else { return }
        let content = ActivityContent(state: state(e), staleDate: nil)
        if let keep {
            Task { await keep.update(content) }
        } else {
            // se le Live Activity sono spente nelle Impostazioni la timbratura va avanti lo stesso
            activity = try? Activity.request(attributes: WorkAttributes(jobName: e.job?.name ?? "Lavoro"), content: content)
        }
    }
}

/// Tempo lavorato che scorre da solo, fermo in pausa.
struct WorkTimer: View {
    let state: WorkAttributes.ContentState

    var body: some View {
        Text(timerInterval: state.interval, pauseTime: state.pausedAt, countsDown: false)
            .monospacedDigit()
    }
}
