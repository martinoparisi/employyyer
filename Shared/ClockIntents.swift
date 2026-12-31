import AppIntents
#if APP
import SwiftData
#endif

// Pausa, ripresa e fine turno: da Siri, Comandi rapidi e dai pulsanti della Live Activity. Essendo
// LiveActivityIntent, iOS li esegue nel processo dell'app anche quando partono dalla Live Activity:
// il database lo tocca solo l'app. Il codice vero è in App/Intents.swift (`ClockActions`).

struct PauseIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Pausa"
    static let description = IntentDescription("Mette in pausa il turno in corso.")

    func perform() async throws -> some IntentResult & ProvidesDialog {
        #if APP
        return .result(dialog: "\(await ClockActions.pause())")
        #else
        return .result(dialog: "")
        #endif
    }
}

struct ResumeIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Riprendi il lavoro"
    static let description = IntentDescription("Chiude la pausa del turno in corso.")

    func perform() async throws -> some IntentResult & ProvidesDialog {
        #if APP
        return .result(dialog: "\(await ClockActions.resume())")
        #else
        return .result(dialog: "")
        #endif
    }
}

struct StopIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Fine turno"
    static let description = IntentDescription("Timbra la fine del turno in corso.")

    func perform() async throws -> some IntentResult & ProvidesDialog {
        #if APP
        return .result(dialog: "\(await ClockActions.stop())")
        #else
        return .result(dialog: "")
        #endif
    }
}

/// Un lavoro per Siri e Comandi rapidi.
struct JobEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Lavoro"
    static let defaultQuery = JobQuery()

    let id: UUID
    let name: String

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

struct JobQuery: EntityQuery {
    // il widget non apre il database: i lavori li elenca solo l'app (Siri, Comandi rapidi)
    #if APP
    @MainActor private func jobs() -> [Job] {
        (try? Store.container.mainContext.fetch(FetchDescriptor<Job>(sortBy: [SortDescriptor(\.order)]))) ?? []
    }

    @MainActor func entities(for identifiers: [UUID]) async throws -> [JobEntity] {
        jobs().filter { identifiers.contains($0.id) }.map { JobEntity(id: $0.id, name: $0.name) }
    }

    @MainActor func suggestedEntities() async throws -> [JobEntity] {
        jobs().filter { !$0.archived }.map { JobEntity(id: $0.id, name: $0.name) }
    }
    #else
    func entities(for identifiers: [UUID]) async throws -> [JobEntity] { [] }
    func suggestedEntities() async throws -> [JobEntity] { [] }
    #endif
}

/// «Inizia a lavorare»: anche da un'automazione di Comandi rapidi («quando arrivo in ufficio»).
/// LiveActivityIntent: così può aprire la Live Activity anche ad app chiusa.
struct StartIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Inizia a lavorare"
    static let description = IntentDescription("Timbra l'inizio di un turno. Senza lavoro scelto usa l'ultimo timbrato.")

    @Parameter(title: "Lavoro") var job: JobEntity?

    func perform() async throws -> some IntentResult & ProvidesDialog {
        #if APP
        return .result(dialog: "\(await ClockActions.start(job?.id))")
        #else
        return .result(dialog: "")
        #endif
    }
}

/// Il controllo «Timbra» (Centro di Controllo, schermata di blocco, tasto Azione): acceso = inizia, spento = fine.
struct ToggleClockIntent: SetValueIntent, LiveActivityIntent {
    static let title: LocalizedStringResource = "Timbra"
    static let isDiscoverable = false

    @Parameter(title: "Al lavoro") var value: Bool

    func perform() async throws -> some IntentResult {
        #if APP
        _ = value ? await ClockActions.start(nil) : await ClockActions.stop()
        #endif
        return .result()
    }
}
