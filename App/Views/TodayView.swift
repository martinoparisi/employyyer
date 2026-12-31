import AppIntents
import SwiftData
import SwiftUI
import TipKit

struct TodayView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \Job.order) private var jobs: [Job]
    @Query(sort: \WorkEntry.start, order: .reverse) private var entries: [WorkEntry]
    /// Ultimo lavoro timbrato: proposto la volta dopo.
    @AppStorage("lastJob") private var lastJob = ""
    @State private var editing: WorkEntry?
    @State private var choosing: Choice?
    @AppStorage("siriTip") private var siriTip = true

    /// «Altro orario…» per l'inizio o per la fine.
    private enum Choice: Identifiable {
        case start, stop
        var id: Self { self }
    }

    /// Le scorciatoie di «tieni premuto» su Inizia e Fine.
    private static let ago: [(String, TimeInterval)] = [("5 minuti fa", 300), ("15 minuti fa", 900), ("30 minuti fa", 1800), ("Un'ora fa", 3600)]

    private var active: [Job] { jobs.filter { !$0.archived } }
    private var running: WorkEntry? { entries.first { $0.end == nil } }
    private var picked: Job? { active.first { $0.id.uuidString == lastJob } ?? active.first }

    var body: some View {
        NavigationStack {
            List {
                Section { clock }
                Section("Oggi") {
                    ForEach(active) { job in
                        TimelineView(.everyMinute) { t in today(job, now: t.date) }
                    }
                }
                Section("Questa settimana") {
                    ForEach(active) { job in
                        TimelineView(.everyMinute) { t in week(job, now: t.date) }
                    }
                }
                if running == nil {
                    // una volta sola, poi si chiude: «Ehi Siri, inizia a lavorare con employyyer»
                    SiriTipView(intent: StartIntent(), isVisible: $siriTip)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
                if !entries.isEmpty {
                    Section("Ultimi turni") {
                        ForEach(entries.prefix(5)) { e in
                            Button { editing = e } label: { EntryRow(e: e, showDate: true) }.tint(.primary)
                        }
                    }
                }
            }
            .navigationTitle("Oggi")
            .settingsButton()
            .sensoryFeedback(.success, trigger: running?.id) // inizio e fine turno
            .sheet(item: $editing) { EntryEditor(entry: $0) }
            .sheet(item: $choosing) { c in
                TimeChoice(title: c == .start ? "Ho iniziato alle" : "Ho finito alle",
                           from: c == .stop ? running?.start : lastEnd) { t in
                    if c == .start, let job = picked { begin(job, at: t) }
                    if c == .stop, let e = running { Clock.stop(e, at: t) }
                }
                .presentationDetents([.medium])
            }
        }
    }

    @ViewBuilder private var clock: some View {
        if let e = running {
            VStack(spacing: 10) {
                Text(e.job?.name ?? "Lavoro").font(.headline)
                WorkTimer(state: Clock.state(e))
                    .font(.system(size: 56, weight: .bold, design: .rounded))
                    .foregroundStyle(e.isPaused ? .secondary : .primary)
                if e.isPaused {
                    Text("In pausa").foregroundStyle(.secondary)
                } else {
                    // tocca per correggere l'inizio
                    Button("Dalle \(e.start.formatted(date: .omitted, time: .shortened))", systemImage: "pencil") { editing = e }
                        .buttonStyle(.borderless).tint(.secondary)
                }
                HStack {
                    Button(e.isPaused ? "Riprendi" : "Pausa", systemImage: e.isPaused ? "play.fill" : "pause.fill") {
                        e.isPaused ? Clock.resume(e) : Clock.pause(e)
                    }
                    .buttonStyle(.bordered)
                    Menu {
                        ForEach(Self.ago, id: \.0) { label, t in
                            Button("Finito \(label.lowercased())") { Clock.stop(e, at: .now - t) }
                        }
                        Button("Altro orario…", systemImage: "clock") { choosing = .stop }
                    } label: {
                        Label("Fine", systemImage: "stop.fill")
                    } primaryAction: {
                        Clock.stop(e)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                }
                .controlSize(.large)
                .sensoryFeedback(.impact, trigger: e.isPaused)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
        } else if let job = picked {
            VStack(spacing: 12) {
                // per 10 minuti dopo «Fine»: se era sbagliato, il turno si riapre
                if let last = entries.first, let end = last.end {
                    TimelineView(.periodic(from: end, by: 60)) { t in
                        if (0..<600).contains(t.date.timeIntervalSince(end)) {
                            Button("Riapri il turno finito alle \(end.formatted(date: .omitted, time: .shortened))",
                                   systemImage: "arrow.uturn.backward") { Clock.reopen(last) }
                                .font(.subheadline)
                        }
                    }
                }
                if active.count > 1 {
                    Picker("Lavoro", selection: Binding { job.id.uuidString } set: { lastJob = $0 }) {
                        ForEach(active) { Text($0.name).tag($0.id.uuidString) }
                    }
                }
                Menu {
                    ForEach(Self.ago, id: \.0) { label, t in
                        Button("Iniziato \(label.lowercased())") { begin(job, at: .now - t) }
                    }
                    Button("Altro orario…", systemImage: "clock") { choosing = .start }
                } label: {
                    Label("Inizia a lavorare", systemImage: "play.fill").frame(maxWidth: .infinity)
                } primaryAction: {
                    begin(job, at: .now)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .popoverTip(StartLaterTip())
            }
            .padding(.vertical, 8)
        } else {
            Text("Tutti i lavori sono archiviati: riattivane uno dalle impostazioni.").foregroundStyle(.secondary)
        }
    }

    /// Fine dell'ultimo turno già chiuso: un turno nuovo non comincia prima.
    private var lastEnd: Date? { entries.compactMap(\.end).filter { $0 <= .now }.max() }

    private func begin(_ job: Job, at t: Date) {
        lastJob = job.id.uuidString
        Clock.start(job, in: context, at: max(t, lastEnd ?? .distantPast))
    }

    private func today(_ job: Job, now: Date) -> some View {
        let cal = Calendar.current
        let worked = job.entries.filter { cal.isDate($0.start, inSameDayAs: now) }
            .reduce(0) { $0 + Logic.worked($1.shift, now: now) }
        let expected = job.kind == .employee ? job.expected(on: now) : 0
        return LabeledContent {
            Text(expected > 0 ? "\(Logic.hoursText(worked)) / \(Logic.hoursText(expected))" : Logic.hoursText(worked))
                .monospacedDigit()
        } label: {
            Label(job.name, systemImage: job.kind.icon)
        }
    }
}

extension TodayView {
    /// Dipendente: ore fatte (assenze comprese) sulle ore di contratto della settimana intera. Freelance: ore e compenso.
    fileprivate func week(_ job: Job, now: Date) -> some View {
        let i = Calendar.current.dateInterval(of: .weekOfYear, for: now) ?? DateInterval(start: now, duration: 0)
        let r = job.report(i, now: now)
        let full = job.kind == .employee ? job.expected(from: i.start, to: i.end) : 0
        let done = r.worked + r.covered
        // fino a ieri: a metà giornata oggi non è ancora finito, sembrerebbe tutto in negativo
        let past = Calendar.current.startOfDay(for: now) > i.start ? job.settledOvertime(i, now: now) : nil
        return VStack(alignment: .leading, spacing: 6) {
            LabeledContent {
                Text(full > 0 ? "\(Logic.hoursText(done)) / \(Logic.hoursText(full))"
                     : job.kind == .freelance ? "\(Logic.hoursText(r.worked)) · \(Logic.euro(job.billable(i, now: now)))"
                     : Logic.hoursText(r.worked))
                    .monospacedDigit()
            } label: {
                Label(job.name, systemImage: job.kind.icon)
            }
            if full > 0 {
                ProgressView(value: min(1, done / full)).tint(done >= full ? .green : .accentColor)
            }
            if full > 0 {
                let bank = job.overtimeBank(now: now)
                let sofar: String = past.map { "Settimana fino a ieri \(Logic.hoursText($0, signed: true)) · " } ?? ""
                Text("\(sofar)Banca ore \(Logic.hoursText(bank, signed: true))")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

/// Un turno in elenco: orari, pausa, ore.
struct EntryRow: View {
    let e: WorkEntry
    var showDate = false

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(e.job?.name ?? "Senza lavoro").font(.subheadline.weight(.semibold))
                Text(detail).font(.caption).foregroundStyle(.secondary)
                if !e.note.isEmpty { Text(e.note).font(.caption).lineLimit(1) }
            }
            Spacer()
            Text(Logic.hoursText(Logic.worked(e.shift))).monospacedDigit()
                .foregroundStyle(e.end == nil ? Color.accentColor : .primary)
        }
    }

    /// A pezzi: in un'espressione sola il compilatore di Xcode 26.6 si arrende.
    private var detail: String {
        let pause = Int((Logic.breakTime(e.breaks, until: e.end ?? .now) / 60).rounded())
        let day: String = showDate ? e.start.formatted(.dateTime.weekday().day().month()) + " · " : ""
        let start: String = e.start.formatted(date: .omitted, time: .shortened)
        let end: String = e.end?.formatted(date: .omitted, time: .shortened) ?? "in corso"
        let rest: String = pause > 0 ? " · pausa \(pause)m" : ""
        return "\(day)\(start) – \(end)\(rest)"
    }
}

/// Scegli un orario di oggi (o di ieri, per un turno di notte) tra `from` e adesso.
struct TimeChoice: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    let from: Date?
    let done: (Date) -> Void
    @State private var time = Date.now

    var body: some View {
        NavigationStack {
            Form {
                DatePicker(title, selection: $time, in: min(from ?? .now.addingTimeInterval(-86400), .now)...Date.now)
                    .datePickerStyle(.wheel)
                    .labelsHidden()
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annulla") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fatto") {
                        done(time)
                        dismiss()
                    }
                }
            }
        }
    }
}
