import SwiftData
import SwiftUI

extension JobKind: Identifiable { var id: String { rawValue } }

/// I dati di un lavoro mentre si modificano: si scrivono sul `Job` solo con «Salva».
struct JobDraft {
    var name = ""
    var kind: JobKind
    /// Ore di contratto, indice = `Calendar.weekday - 1` (0 = domenica).
    var hours: [Double] = [0, 8, 8, 8, 8, 8, 0]
    var vacationPerYear = 22.0
    var rolPerYear = 72.0
    var balanceStart = Calendar.current.startOfDay(for: .now)
    var vacationCarry = 0.0
    var rolCarry = 0.0
    var overtimeCarry = 0.0
    var rate = 0.0
    var archived = false

    init(kind: JobKind) { self.kind = kind }

    init(_ j: Job) {
        name = j.name
        kind = j.kind
        hours = j.contractMinutes.map { Double($0) / 60 }
        vacationPerYear = j.vacationDaysPerYear
        rolPerYear = j.rolHoursPerYear
        balanceStart = j.balanceStart
        vacationCarry = j.vacationCarry
        rolCarry = j.rolCarry
        overtimeCarry = j.overtimeCarry
        rate = Double(j.rateCents) / 100
        archived = j.archived
    }

    var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    func apply(to j: Job) {
        j.name = trimmedName
        j.contractMinutes = hours.map { Int(($0 * 60).rounded()) }
        j.vacationDaysPerYear = vacationPerYear
        j.rolHoursPerYear = rolPerYear
        j.balanceStart = Calendar.current.startOfDay(for: balanceStart)
        j.vacationCarry = vacationCarry
        j.rolCarry = rolCarry
        j.overtimeCarry = overtimeCarry
        j.rateCents = Int((rate * 100).rounded())
        j.archived = archived
    }
}

/// Le sezioni di un lavoro, uguali nella configurazione iniziale e nelle impostazioni.
struct JobFields: View {
    @Binding var d: JobDraft
    /// Lunedì primo, domenica ultima.
    private let week = [1, 2, 3, 4, 5, 6, 0]

    var body: some View {
        Section(d.kind == .employee ? "Datore di lavoro" : "Cliente") {
            TextField(d.kind == .employee ? "Nome dell'azienda" : "Nome del cliente", text: $d.name)
        }
        if d.kind == .employee {
            Section {
                ForEach(week, id: \.self) { i in
                    NumberField(title: Calendar.current.weekdaySymbols[i].capitalized, value: $d.hours[i], unit: "h")
                }
            } header: {
                Text("Ore di contratto")
            } footer: {
                Text("Servono per gli straordinari. Nei festivi nazionali le ore previste sono zero.")
            }
            Section("Ferie e permessi") {
                NumberField(title: "Ferie all'anno", value: $d.vacationPerYear, unit: "giorni")
                NumberField(title: "Permessi ROL all'anno", value: $d.rolPerYear, unit: "ore")
            }
            Section {
                DatePicker("Alla data", selection: $d.balanceStart, displayedComponents: .date)
                NumberField(title: "Ferie disponibili", value: $d.vacationCarry, unit: "giorni")
                NumberField(title: "ROL disponibili", value: $d.rolCarry, unit: "ore")
                NumberField(title: "Banca ore", value: $d.overtimeCarry, unit: "ore", signed: true)
            } header: {
                Text("Saldo di partenza")
            } footer: {
                Text("Quelli che hai a quella data (li trovi in busta paga). Ogni 1° gennaio si aggiunge la quota annua. La banca ore sono gli straordinari accumulati: col meno se sono ore da recuperare.")
            }
        } else {
            Section {
                NumberField(title: "Tariffa oraria", value: $d.rate, unit: "€/h")
            } footer: {
                Text("Per il totale da fatturare. Ogni turno tiene la tariffa del giorno in cui l'hai segnato.")
            }
        }
    }
}

/// Primo avvio: che lavoro fai. Dipendente, freelance o tutti e due.
struct OnboardingView: View {
    @Environment(\.modelContext) private var context
    @State private var employee = true
    @State private var freelance = false
    @State private var emp = JobDraft(kind: .employee)
    @State private var free = JobDraft(kind: .freelance)
    @State private var importing = false
    @State private var problem: String?

    private var valid: Bool {
        (employee || freelance) && (!employee || !emp.trimmedName.isEmpty) && (!freelance || !free.trimmedName.isEmpty)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("Dipendente", isOn: $employee)
                    Toggle("Freelance / P.IVA", isOn: $freelance)
                } header: {
                    Text("Come lavori?")
                } footer: {
                    Text("Puoi scegliere tutti e due. Altri lavori e clienti si aggiungono dopo, dalle impostazioni.")
                }
                if employee { JobFields(d: $emp) }
                if freelance { JobFields(d: $free) }
                Section {
                    Button("Ripristina da un backup su file…", systemImage: "square.and.arrow.down") { importing = true }
                } footer: {
                    Text("Se avevi già employyyer: il file si crea da Impostazioni › Esporta su file.")
                }
            }
            .navigationTitle("Benvenuto")
            .toolbar {
                Button("Inizia") { save() }.disabled(!valid)
            }
            // qui non c'è niente da sostituire: si ripristina senza chiedere
            .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
                guard case .success(let url) = result else { return }
                guard let snap = Backup.read(url) else { return problem = "Il file non è un backup di employyyer, o è vuoto." }
                Backup.shared.restore(snap)
                problem = Backup.shared.error
            }
            .alert("Ripristino non riuscito", isPresented: Binding { problem != nil } set: { if !$0 { problem = nil } }) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(problem ?? "")
            }
        }
    }

    private func save() {
        for (on, draft) in [(employee, emp), (freelance, free)] where on {
            let j = Job(name: draft.trimmedName, kind: draft.kind, order: draft.kind == .employee ? 0 : 1)
            draft.apply(to: j)
            context.insert(j)
        }
        try? context.save()
        Store.changed()
    }
}

struct JobEditView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query private var jobs: [Job]
    let job: Job?
    @State private var d: JobDraft
    @State private var confirmDelete = false
    @State private var askRate = false
    @State private var askContract = false

    init(job: Job?, kind: JobKind = .employee) {
        self.job = job
        _d = State(initialValue: job.map(JobDraft.init) ?? JobDraft(kind: kind))
    }

    var body: some View {
        Form {
            JobFields(d: $d)
            if let history = job?.contractHistory, !history.isEmpty {
                Section("Contratti di prima") {
                    ForEach(history.sorted { $0.until > $1.until }, id: \.until) { p in
                        LabeledContent("Fino al \(p.until.addingTimeInterval(-1).formatted(date: .abbreviated, time: .omitted))",
                                       value: "\(Logic.hoursText(TimeInterval(p.minutes.reduce(0, +) * 60))) a settimana")
                    }
                }
            }
            if job != nil {
                Section {
                    Toggle("Archiviato", isOn: $d.archived)
                } footer: {
                    Text("Un lavoro archiviato non compare più tra quelli da timbrare; ore e spese restano.")
                }
                Section {
                    Button("Elimina lavoro", role: .destructive) { confirmDelete = true }
                }
            }
        }
        .navigationTitle(job == nil ? "Nuovo lavoro" : d.name)
        .toolbar {
            if job == nil {
                ToolbarItem(placement: .cancellationAction) { Button("Annulla") { dismiss() } }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Salva") {
                    // tariffa cambiata con turni già segnati: si chiede se vale anche per quelli
                    if let job, job.kind == .freelance, !job.entries.isEmpty, Int((d.rate * 100).rounded()) != job.rateCents {
                        askRate = true
                    } else if let job, job.kind == .employee, !(job.entries.isEmpty && job.absences.isEmpty),
                              d.hours.map({ Int(($0 * 60).rounded()) }) != job.contractMinutes {
                        askContract = true // ore di contratto cambiate: da quando?
                    } else {
                        save()
                    }
                }
                .disabled(d.trimmedName.isEmpty)
            }
        }
        .confirmationDialog("Nuova tariffa: \(Logic.euro(Int((d.rate * 100).rounded())))/h", isPresented: $askRate,
                            titleVisibility: .visible) {
            Button("Solo per i turni nuovi") { save() }
            Button("Anche per i turni già segnati") { save(everyShift: true) }
        } message: {
            Text("I turni già segnati hanno la tariffa di quando li hai fatti. Se la vecchia era sbagliata, cambiala anche per loro.")
        }
        .confirmationDialog("Da quando valgono le nuove ore?", isPresented: $askContract, titleVisibility: .visible) {
            let cal = Calendar.current
            Button("Da oggi") { saveContract(from: cal.startOfDay(for: .now)) }
            if let first = cal.dateInterval(of: .month, for: .now)?.start, !cal.isDateInToday(first) {
                Button("Dal 1° \(first.formatted(.dateTime.month(.wide)))") { saveContract(from: first) }
            }
            Button("Da sempre: erano sbagliate") { saveContract(from: nil) }
        } message: {
            Text("Prima di quel giorno straordinari e banca ore restano calcolati con le ore di prima.")
        }
        .confirmationDialog("Eliminare \(d.name)?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Elimina lavoro, turni e assenze", role: .destructive) { delete() }
        } message: {
            Text("Si cancellano anche tutti i suoi turni e le sue assenze. Le spese restano, senza lavoro.")
        }
    }

    /// Il contratto di prima resta nello storico fino a `from` (`nil`: niente storico, valgono le nuove da sempre).
    private func saveContract(from: Date?) {
        if let job { job.contractHistory = Logic.changeContract(history: job.contractHistory, current: job.contractMinutes, from: from) }
        save()
    }

    private func save(everyShift: Bool = false) {
        let j = job ?? Job(name: d.trimmedName, kind: d.kind, order: (jobs.map(\.order).max() ?? -1) + 1)
        if job == nil { context.insert(j) }
        let oldRate = j.rateCents
        d.apply(to: j)
        // turni senza tariffa propria (di prima) tengono quella vecchia, salvo scelta diversa
        if j.kind == .freelance {
            for e in j.entries where everyShift || e.rateCents == nil { e.rateCents = everyShift ? j.rateCents : oldRate }
        }
        try? context.save()
        Store.changed()
        dismiss()
    }

    private func delete() {
        guard let job else { return }
        if let open = job.entries.first(where: { $0.end == nil }) { Clock.stop(open) }
        context.delete(job)
        try? context.save()
        Store.changed()
        dismiss()
    }
}
