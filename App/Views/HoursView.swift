import SwiftData
import SwiftUI
import TipKit

struct HoursView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \Job.order) private var jobs: [Job]
    @Query(sort: \WorkEntry.start, order: .reverse) private var entries: [WorkEntry]
    @Query(sort: \Absence.day, order: .reverse) private var absences: [Absence]
    @State private var month = Date.now
    @State private var editing: WorkEntry?
    @State private var editingAbsence: Absence?
    @State private var copying: WorkEntry?
    @State private var newOn: Day?
    @State private var awayOn: Day?
    @State private var confirmFill = false

    /// Un giorno da aprire in un foglio.
    private struct Day: Identifiable {
        let id: Date
    }
    @State private var newEntry = false
    @State private var newAbsence = false

    var body: some View {
        let range = month.monthInterval
        let es = entries.filter { $0.start >= range.start && $0.start < range.end }
        let ab = absences.filter { $0.day >= range.start && $0.day < range.end }
        let cal = Calendar.current
        let days = Set(es.map { cal.startOfDay(for: $0.start) } + ab.map(\.day)).sorted(by: >)
        let employees = jobs.filter { $0.kind == .employee && !$0.archived }
        let missing = Logic.missingDays(from: range.start, to: range.end, now: .now,
                                        contracts: employees.map { $0.contract(on:) }, marked: Set(days))
        NavigationStack {
            ScrollViewReader { proxy in
            List {
                Section {
                    MonthPicker(month: $month)
                    LabeledContent("Ore lavorate", value: Logic.hoursText(es.reduce(0) { $0 + Logic.worked($1.shift) }))
                    MonthGrid(range: range,
                              worked: Dictionary(grouping: es) { cal.startOfDay(for: $0.start) }.mapValues { $0.reduce(0) { $0 + Logic.worked($1.shift) } },
                              away: Dictionary(ab.map { ($0.day, $0.kind.icon) }) { a, _ in a },
                              missing: Set(missing),
                              // solo freelance: niente contratto, grigi weekend e festivi
                              off: { d in employees.isEmpty ? Logic.isHoliday(d) || cal.isDateInWeekend(d)
                                                            : !employees.contains { $0.expected(on: d) > 0 } },
                              absences: !employees.isEmpty) { day in
                        // giorno con qualcosa: ci si va; giorno vuoto: turno nuovo lì
                        if days.contains(day) { withAnimation { proxy.scrollTo(day, anchor: .top) } } else { newOn = Day(id: day) }
                    } add: { day, absence in
                        if absence { awayOn = Day(id: day) } else { newOn = Day(id: day) }
                    }
                    if !missing.isEmpty { TipView(MissingDaysTip()) }
                    let plan = fillPlan(missing, employees)
                    if let first = plan.first {
                        Button(plan.count == 1 ? "Segna il giorno rosso con l'orario solito" : "Segna i \(plan.count) giorni rossi con l'orario solito",
                               systemImage: "wand.and.stars") { confirmFill = true }
                            .confirmationDialog("Segnare \(plan.count) turn\(plan.count == 1 ? "o" : "i")?", isPresented: $confirmFill,
                                                titleVisibility: .visible) {
                                Button("Segna") { fill(plan) }
                            } message: {
                                let pause = Int((Logic.breakTime(first.1.breaks, until: first.1.end ?? first.1.start) / 60).rounded())
                                Text("Come l'ultimo turno segnato: \(first.1.start.formatted(date: .omitted, time: .shortened))–\(first.1.end?.formatted(date: .omitted, time: .shortened) ?? "")" + (pause > 0 ? ", pausa \(pause) min." : ".") + " Ferie, permessi e malattia segnali prima come assenze.")
                            }
                    }
                } footer: {
                    if !missing.isEmpty {
                        Text(missing.count == 1 ? "Un giorno lavorativo senza niente segnato: toccalo per aggiungere il turno."
                                                : "\(missing.count) giorni lavorativi senza niente segnato: toccali per aggiungere il turno.")
                    }
                }
                ForEach(days, id: \.self) { day in
                    let shifts = es.filter { cal.isDate($0.start, inSameDayAs: day) }
                    Section {
                        ForEach(shifts) { e in
                            Button { editing = e } label: { EntryRow(e: e) }
                                .tint(.primary)
                                .swipeActions(allowsFullSwipe: false) { // eliminare vuole il tocco sul pulsante, non basta lo swipe lungo
                                    Button("Elimina", systemImage: "trash", role: .destructive) {
                                        if e.end == nil { Clock.stop(e) }
                                        context.delete(e)
                                        try? context.save()
                                        Store.changed()
                                    }
                                }
                                .swipeActions(edge: .leading) {
                                    if e.end != nil {
                                        Button("Copia", systemImage: "doc.on.doc") { copying = e }.tint(.indigo)
                                    }
                                }
                        }
                        ForEach(ab.filter { $0.day == day }) { a in
                            Button { editingAbsence = a } label: { AbsenceRow(a: a) }
                                .tint(.primary)
                                .swipeActions(allowsFullSwipe: false) { // eliminare vuole il tocco sul pulsante, non basta lo swipe lungo
                                    Button("Elimina", systemImage: "trash", role: .destructive) {
                                        context.delete(a)
                                        try? context.save()
                                        Store.changed()
                                    }
                                }
                        }
                    } header: {
                        HStack {
                            Text(day.formatted(.dateTime.weekday(.wide).day().month(.wide)).capitalized)
                            Spacer()
                            if !shifts.isEmpty {
                                Text(Logic.hoursText(shifts.reduce(0) { $0 + Logic.worked($1.shift) })).monospacedDigit()
                            }
                        }
                    }
                    .id(day)
                }
                if days.isEmpty {
                    ContentUnavailableView("Niente in questo mese", systemImage: "calendar",
                                           description: Text("Timbra da Oggi o aggiungi un turno con +."))
                }
            }
            }
            .navigationTitle("Ore")
            .toolbar {
                Menu("Aggiungi", systemImage: "plus") {
                    Button("Turno", systemImage: "clock") { newEntry = true }
                    if jobs.contains(where: { $0.kind == .employee }) {
                        Button("Ferie, permesso, malattia", systemImage: "beach.umbrella") { newAbsence = true }
                    }
                }
            }
            .settingsButton()
            .sheet(item: $editing) { EntryEditor(entry: $0) }
            .sheet(item: $copying) { EntryEditor(entry: nil, day: defaultDay(range), template: $0) }
            .sheet(item: $editingAbsence) { AbsenceEditor(absence: $0) }
            .sheet(isPresented: $newEntry) { EntryEditor(entry: nil, day: defaultDay(range)) }
            .sheet(item: $newOn) { EntryEditor(entry: nil, day: $0.id) }
            .sheet(item: $awayOn) { AbsenceEditor(absence: nil, day: $0.id) }
            .sheet(isPresented: $newAbsence) { AbsenceEditor(absence: nil, day: defaultDay(range)) }
        }
    }

    /// Oggi se si guarda il mese corrente, se no il primo del mese.
    /// Per ogni giorno rosso: il lavoro con ore quel giorno e il suo ultimo turno chiuso rifatto lì.
    private func fillPlan(_ missing: [Date], _ employees: [Job]) -> [(Job, Shift)] {
        let last = Dictionary(uniqueKeysWithValues: employees.compactMap { j in
            j.entries.filter { $0.end != nil }.max { $0.start < $1.start }.map { (j.id, $0.shift) }
        })
        return missing.compactMap { day in
            guard let job = employees.first(where: { $0.expected(on: day) > 0 }), let t = last[job.id],
                  let s = Logic.copy(t, to: day) else { return nil }
            return (job, s)
        }
    }

    private func fill(_ plan: [(Job, Shift)]) {
        for (job, s) in plan {
            let e = WorkEntry(job: nil, start: s.start, end: s.end)
            context.insert(e)
            e.job = job
            e.breaks = s.breaks
        }
        try? context.save()
        Store.changed()
    }

    private func defaultDay(_ range: DateInterval) -> Date {
        range.contains(.now) ? .now : range.start
    }
}

struct AbsenceRow: View {
    let a: Absence

    var body: some View {
        HStack {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(a.kind.label).font(.subheadline.weight(.semibold))
                    Text(a.job?.name ?? "").font(.caption).foregroundStyle(.secondary)
                    if !a.note.isEmpty { Text(a.note).font(.caption).lineLimit(1) }
                }
            } icon: {
                Image(systemName: a.kind.icon).foregroundStyle(.orange).accessibilityHidden(true)
            }
            Spacer()
            Text(a.minutes.map { Logic.hoursText(TimeInterval($0 * 60)) } ?? "giornata").monospacedDigit()
        }
    }
}

struct EntryEditor: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Job.order) private var jobs: [Job]
    @Query(sort: \WorkEntry.start, order: .reverse) private var all: [WorkEntry]
    @AppStorage("lastJob") private var lastJob = ""
    let entry: WorkEntry?
    /// Turno da cui copiare orari e pausa; senza, si usa l'ultimo dello stesso lavoro.
    let template: WorkEntry?
    @State private var jobID: UUID?
    @State private var start: Date
    @State private var end: Date
    @State private var pause: Double
    @State private var note: String
    @State private var prepared = false
    private let initialPause: Double
    private let initialStart: Date

    init(entry: WorkEntry?, day: Date = .now, template: WorkEntry? = nil) {
        self.entry = entry
        self.template = template
        let s = entry?.start ?? Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: day) ?? day
        let p = entry.map { (Logic.breakTime($0.breaks, until: $0.end ?? .now) / 60).rounded() } ?? 60
        initialPause = p
        initialStart = s
        _jobID = State(initialValue: entry?.job?.id)
        _start = State(initialValue: s)
        _end = State(initialValue: entry?.end ?? s.addingTimeInterval(9 * 3600))
        _pause = State(initialValue: p)
        _note = State(initialValue: entry?.note ?? "")
    }

    private var running: Bool { entry != nil && entry?.end == nil }
    private var duration: TimeInterval { end.timeIntervalSince(start) - pause * 60 }
    private var valid: Bool {
        jobID != nil && (running ? start <= .now : end > start && pause >= 0 && duration > 0)
    }

    var body: some View {
        NavigationStack {
            Form {
                Picker("Lavoro", selection: $jobID) {
                    ForEach(jobs.filter { !$0.archived || $0.id == jobID }) { Text($0.name).tag(Optional($0.id)) }
                }
                DatePicker("Inizio", selection: $start)
                if running {
                    Text("Turno in corso: la fine si mette da Oggi.").foregroundStyle(.secondary)
                } else {
                    DatePicker("Fine", selection: $end)
                    NumberField(title: "Pausa", value: $pause, unit: "min")
                    LabeledContent("Ore lavorate", value: Logic.hoursText(max(0, duration)))
                }
                if let other = overlap {
                    Label("Si sovrappone al turno \(other.start.formatted(date: .abbreviated, time: .shortened)) – \(other.end?.formatted(date: .omitted, time: .shortened) ?? "in corso")",
                          systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote).foregroundStyle(.orange)
                }
                TextField("Nota", text: $note, axis: .vertical)
            }
            .navigationTitle(entry == nil ? "Nuovo turno" : "Turno")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annulla") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Salva") { save() }.disabled(!valid) }
            }
            .onChange(of: start) { old, new in
                // altro giorno: la fine lo segue; cambiato solo l'orario, la fine resta dov'è
                if let days = Logic.daysMoved(from: old, to: new), days != 0, !running {
                    end = Calendar.current.date(byAdding: .day, value: days, to: end) ?? end
                }
            }
            .onAppear {
                guard !prepared else { return } // una volta sola: non riscrivere quello che si è già cambiato
                prepared = true
                if jobID == nil {
                    let active = jobs.filter { !$0.archived }
                    jobID = (template?.job ?? active.first { $0.id.uuidString == lastJob } ?? active.first)?.id
                }
                if entry == nil { copyTimes() }
            }
        }
    }

    /// Turno nuovo: stessi orari e stessa pausa del modello (o dell'ultimo turno chiuso di quel lavoro), nel giorno scelto.
    private func copyTimes() {
        guard let t = template ?? all.first(where: { $0.end != nil && $0.job?.id == jobID }),
              let c = Logic.copy(t.shift, to: start), let cEnd = c.end else { return }
        start = c.start
        end = cEnd // anche un turno di notte resta della sua durata
        pause = (Logic.breakTime(c.breaks, until: cEnd) / 60).rounded()
    }

    /// Un altro turno che si accavalla con questo, se c'è: avviso, non blocco.
    private var overlap: WorkEntry? {
        let to = running ? Date.now : end
        return all.first { $0.id != entry?.id && $0.start < to && ($0.end ?? .now) > start }
    }

    private func save() {
        let e = entry ?? WorkEntry(job: nil, start: start)
        if entry == nil { context.insert(e) }
        let job = jobs.first { $0.id == jobID }
        if entry == nil || e.job != job { e.rateCents = job?.kind == .freelance ? job?.rateCents : nil } // tariffa di adesso
        e.job = job
        e.start = start
        e.note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        if !running {
            e.end = end
            // le pause timbrate restano com'erano se la pausa non è stata cambiata (turno spostato di giorno: con lui)
            if entry == nil || pause != initialPause {
                e.breaks = pause > 0 ? [Break(start: start, end: start.addingTimeInterval(pause * 60))] : []
            } else if let moved = Logic.daysMoved(from: initialStart, to: start), moved != 0 {
                e.breaks = Logic.shift(e.breaks, days: moved)
            }
        }
        try? context.save()
        Store.changed()
        if running { Clock.refresh(e) }
        dismiss()
    }
}

struct AbsenceEditor: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Job.order) private var jobs: [Job]
    let absence: Absence?
    @State private var jobID: UUID?
    @State private var kind: AbsenceKind
    @State private var from: Date
    @State private var to: Date
    @State private var fullDay: Bool
    @State private var hours: Double
    @State private var note: String

    init(absence: Absence?, day: Date = .now) {
        self.absence = absence
        _jobID = State(initialValue: absence?.job?.id)
        _kind = State(initialValue: absence?.kind ?? .vacation)
        _from = State(initialValue: absence?.day ?? day)
        _to = State(initialValue: absence?.day ?? day)
        _fullDay = State(initialValue: absence?.minutes == nil)
        _hours = State(initialValue: absence?.minutes.map { Double($0) / 60 } ?? 0)
        _note = State(initialValue: absence?.note ?? "")
    }

    private var employers: [Job] { jobs.filter { $0.kind == .employee && (!$0.archived || $0.id == jobID) } }
    private var job: Job? { jobs.first { $0.id == jobID } }
    private var valid: Bool { job != nil && (fullDay || hours > 0) }
    /// Un'altra assenza dello stesso lavoro nel giorno scelto (un giorno solo): avviso, non blocco.
    private var existing: Absence? {
        let day = Calendar.current.startOfDay(for: from)
        guard absence != nil || !fullDay || Calendar.current.isDate(from, inSameDayAs: to) else { return nil }
        return job?.absences.first { $0.day == day && $0.id != absence?.id }
    }

    var body: some View {
        NavigationStack {
            Form {
                if employers.count > 1 {
                    Picker("Lavoro", selection: $jobID) {
                        ForEach(employers) { Text($0.name).tag(Optional($0.id)) }
                    }
                }
                Picker("Tipo", selection: $kind) {
                    ForEach(AbsenceKind.allCases, id: \.self) { Label($0.label, systemImage: $0.icon).tag($0) }
                }
                Section {
                    DatePicker(absence == nil && fullDay ? "Dal" : "Giorno", selection: $from, displayedComponents: .date)
                    if absence == nil && fullDay {
                        DatePicker("Al", selection: $to, in: from..., displayedComponents: .date)
                    }
                    Toggle("Giornata intera", isOn: $fullDay)
                    if !fullDay { NumberField(title: "Ore", value: $hours, unit: "h") }
                } footer: {
                    VStack(alignment: .leading, spacing: 4) {
                        if absence == nil && fullDay {
                            Text("Su più giorni si segnano solo quelli lavorativi e non già segnati: weekend, festivi e giorni con un'assenza si saltano.")
                        }
                        if kind == .bank { Text("Il recupero non è coperto: le ore si scalano dalla banca ore.") }
                        if let other = existing {
                            Label("Il \(other.day.formatted(.dateTime.day().month(.wide))) c'è già: \(other.kind.label.lowercased())",
                                  systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        }
                    }
                }
                TextField("Nota", text: $note, axis: .vertical)
            }
            .navigationTitle(absence == nil ? "Nuova assenza" : "Assenza")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annulla") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Salva") { save() }.disabled(!valid) }
            }
            .onAppear { if jobID == nil { jobID = employers.first(where: { !$0.archived })?.id } }
            .onChange(of: from) { if to < from { to = from } }
        }
    }

    private func save() {
        guard let job else { return }
        let minutes = fullDay ? nil : Int((hours * 60).rounded())
        let text = note.trimmingCharacters(in: .whitespacesAndNewlines)
        if let absence {
            absence.job = job
            absence.kindRaw = kind.rawValue
            absence.day = Calendar.current.startOfDay(for: from)
            absence.minutes = minutes
            absence.note = text
        } else {
            let cal = Calendar.current
            var days: [Date] = []
            var d = cal.startOfDay(for: from)
            let last = fullDay ? cal.startOfDay(for: max(to, from)) : d
            while d <= last {
                days.append(d)
                d = cal.date(byAdding: .day, value: 1, to: d) ?? last.addingTimeInterval(1)
            }
            if days.count > 1 {
                // su più giorni: solo quelli lavorativi e non già segnati (niente ferie contate due volte)
                let taken = Set(job.absences.map(\.day))
                days = days.filter { job.expected(on: $0) > 0 && !taken.contains($0) }
            }
            for day in days {
                let a = Absence(job: nil, day: day, kind: kind, minutes: minutes)
                a.note = text
                context.insert(a)
                a.job = job
            }
        }
        try? context.save()
        Store.changed()
        dismiss()
    }
}
