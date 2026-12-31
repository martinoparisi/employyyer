import AppIntents
import SwiftData

/// «Quanto ho lavorato oggi».
struct StatusIntent: AppIntent {
    static let title: LocalizedStringResource = "Ore di oggi"
    static let description = IntentDescription("Dice quanto hai lavorato oggi e se c'è un turno in corso.")

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        .result(dialog: "\(ClockActions.status())")
    }
}

struct Shortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: StartIntent(),
                    phrases: ["Inizia a lavorare con \(.applicationName)", "Timbra l'entrata su \(.applicationName)",
                              "Inizia il turno su \(.applicationName)"],
                    shortTitle: "Inizia", systemImageName: "play.fill")
        AppShortcut(intent: PauseIntent(),
                    phrases: ["Pausa su \(.applicationName)", "Metti in pausa \(.applicationName)"],
                    shortTitle: "Pausa", systemImageName: "pause.fill")
        AppShortcut(intent: ResumeIntent(),
                    phrases: ["Riprendi il lavoro su \(.applicationName)", "Fine pausa su \(.applicationName)"],
                    shortTitle: "Riprendi", systemImageName: "play.circle")
        AppShortcut(intent: StopIntent(),
                    phrases: ["Fine turno su \(.applicationName)", "Timbra l'uscita su \(.applicationName)",
                              "Ho finito di lavorare su \(.applicationName)"],
                    shortTitle: "Fine turno", systemImageName: "stop.fill")
        AppShortcut(intent: StatusIntent(),
                    phrases: ["Quanto ho lavorato oggi su \(.applicationName)", "Ore di oggi su \(.applicationName)"],
                    shortTitle: "Ore di oggi", systemImageName: "clock")
    }
}

/// Quello che fanno gli intent, con la frase che Siri dice dopo.
@MainActor enum ClockActions {
    private static var context: ModelContext { Store.container.mainContext }
    private static func time(_ d: Date) -> String { d.formatted(date: .omitted, time: .shortened) }

    static func start(_ id: UUID?) -> String {
        if let e = Clock.running(context) {
            return "Stai già lavorando per \(e.job?.name ?? "un lavoro") dalle \(time(e.start))."
        }
        let all = (try? context.fetch(FetchDescriptor<Job>(sortBy: [SortDescriptor(\.order)]))) ?? []
        let active = all.filter { !$0.archived }
        let last = UserDefaults.standard.string(forKey: "lastJob")
        guard let job = all.first(where: { $0.id == id }) ?? active.first(where: { $0.id.uuidString == last }) ?? active.first else {
            return "Non c'è nessun lavoro attivo: aggiungine uno nell'app."
        }
        UserDefaults.standard.set(job.id.uuidString, forKey: "lastJob")
        Clock.start(job, in: context)
        return "Buon lavoro: \(job.name), dalle \(time(.now))."
    }

    static func pause() -> String {
        guard let e = Clock.running(context) else { return "Non c'è nessun turno in corso." }
        guard !e.isPaused else { return "Sei già in pausa dalle \(time(e.breaks.last?.start ?? .now))." }
        Clock.pause(e)
        return "In pausa. Finora \(Logic.spoken(Logic.worked(e.shift)))."
    }

    static func resume() -> String {
        guard let e = Clock.running(context) else { return "Non c'è nessun turno in corso." }
        guard e.isPaused, let b = e.breaks.last else { return "Non sei in pausa." }
        Clock.resume(e)
        return "Si riparte, dopo una pausa di \(Logic.spoken(Date.now.timeIntervalSince(b.start)))."
    }

    static func stop() -> String {
        guard let e = Clock.running(context) else { return "Non c'è nessun turno in corso." }
        Clock.stop(e)
        return "Fine turno: \(Logic.spoken(Logic.worked(e.shift))) per \(e.job?.name ?? "il lavoro")."
    }

    static func status() -> String {
        let now = Date.now
        let today = Calendar.current.startOfDay(for: now)
        var list = (try? context.fetch(FetchDescriptor<WorkEntry>(predicate: #Predicate { $0.start >= today }))) ?? []
        let running = Clock.running(context)
        if let running, running.start < today { list.append(running) } // turno iniziato ieri sera
        let worked = list.reduce(0) { $0 + Logic.worked($1.shift, now: now) }
        let jobs = (try? context.fetch(FetchDescriptor<Job>())) ?? []
        let expected = jobs.filter { $0.kind == .employee && !$0.archived }
            .reduce(0) { $0 + $1.expected(on: now) }
        var parts: [String] = []
        if let running {
            parts.append("Stai lavorando per \(running.job?.name ?? "un lavoro") dalle \(time(running.start))"
                         + (running.isPaused ? ", ora in pausa." : "."))
        }
        if worked > 0 {
            parts.append("Oggi hai lavorato \(Logic.spoken(worked))" + (expected > 0 ? " su \(Logic.spoken(expected)) previste." : "."))
        } else {
            parts.append("Oggi non hai ancora lavorato.")
        }
        // settimana: ore fatte (assenze comprese) sulle ore di contratto della settimana intera
        if let week = Calendar.current.dateInterval(of: .weekOfYear, for: now), Calendar.current.startOfDay(for: now) > week.start {
            let active = jobs.filter { !$0.archived }
            let done = active.reduce(0) { let r = $1.report(week, now: now); return $0 + r.worked + r.covered }
            let due = active.filter { $0.kind == .employee }.reduce(0) { $0 + $1.expected(from: week.start, to: week.end) }
            parts.append("In settimana \(Logic.spoken(done))" + (due > 0 ? " su \(Logic.spoken(due))." : "."))
        }
        return parts.joined(separator: " ")
    }
}
