import AppIntents
import SwiftData
import SwiftUI

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Query(sort: \Job.order) private var jobs: [Job]
    @AppStorage("kmRate") private var kmRate = defaultKmRate
    @AppStorage("patron") private var patron = 0
    @AppStorage("lock") private var lock = false
    @State private var backup = Backup.shared
    @State private var newKind: JobKind?
    @AppStorage(Reminders.clockInKey) private var remindIn = false
    @AppStorage(Reminders.clockInMinuteKey) private var remindInMinute = 9 * 60
    @AppStorage(Reminders.longShiftKey) private var remindLong = false
    @AppStorage(Reminders.longShiftHoursKey) private var longHours = 10.0
    @AppStorage(Reminders.longPauseKey) private var remindPause = false
    @AppStorage(Reminders.longPauseMinutesKey) private var pauseMinutes = 60
    @AppStorage(Reminders.monthEndKey) private var remindMonthEnd = false
    @State private var notificationsOff = false
    @State private var exported: [URL] = []
    @State private var importing = false
    /// Cosa sceglie il selettore: una cartella per la copia automatica o un file da ripristinare.
    @State private var wantFolder = false
    @State private var pending: Snapshot?
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("Lavori") {
                    ForEach(jobs) { job in
                        NavigationLink {
                            JobEditView(job: job)
                        } label: {
                            LabeledContent {
                                if job.archived { Text("archiviato") }
                            } label: {
                                Label(job.name, systemImage: job.kind.icon)
                            }
                        }
                    }
                    .onMove { from, to in
                        // tieni premuto e trascina: l'ordine vale per Oggi, Mese ed export
                        var list = jobs
                        list.move(fromOffsets: from, toOffset: to)
                        for (i, j) in list.enumerated() { j.order = i }
                        try? context.save()
                    }
                    Menu {
                        ForEach(JobKind.allCases) { k in Button(k.label, systemImage: k.icon) { newKind = k } }
                    } label: {
                        Label("Aggiungi lavoro o cliente", systemImage: "plus")
                    }
                }
                if jobs.contains(where: { $0.kind == .employee }) {
                    Section {
                        Toggle("Festa del patrono", isOn: Binding { patron > 0 } set: { patron = $0 ? 629 : 0 })
                        if patron > 0 {
                            DatePicker("Giorno", selection: patronDay, displayedComponents: .date)
                        }
                    } footer: {
                        Text("Ogni anno quel giorno conta come festivo: zero ore previste. Per esempio Roma, Santi Pietro e Paolo, 29 giugno. L'anno non conta.")
                    }
                    .onChange(of: patron) { Store.changed() }
                }
                Section {
                    NumberField(title: "Rimborso km", value: $kmRate, unit: "€/km")
                } footer: {
                    Text("Vale per le nuove spese in km; quelle già segnate tengono la tariffa di allora. Le tabelle ACI danno il costo al km della tua auto.")
                }
                Section {
                    if jobs.contains(where: { $0.kind == .employee && !$0.archived }) {
                        Toggle("Se non hai ancora timbrato", isOn: $remindIn)
                        if remindIn {
                            DatePicker("Alle", selection: clockInTime, displayedComponents: .hourAndMinute)
                        }
                    }
                    Toggle("Turno aperto da troppo", isOn: $remindLong)
                    if remindLong {
                        Stepper("Dopo \(Logic.number(longHours)) ore", value: $longHours, in: 4...16, step: 0.5)
                    }
                    Toggle("Pausa lunga", isOn: $remindPause)
                    if remindPause {
                        Stepper("Dopo \(pauseMinutes) minuti", value: $pauseMinutes, in: 15...180, step: 15)
                    }
                    Toggle("Fine mese: manda il riepilogo", isOn: $remindMonthEnd)
                } header: {
                    Text("Promemoria")
                } footer: {
                    if notificationsOff && (remindIn || remindLong || remindPause || remindMonthEnd) {
                        Text("Le notifiche di employyyer sono spente: attivale in Impostazioni › Notifiche.").foregroundStyle(.red)
                    } else {
                        Text("«Non hai ancora timbrato» arriva solo nei giorni con ore di contratto, saltando festivi, assenze e giorni già timbrati.")
                    }
                }
                .onChange(of: [remindIn, remindLong, remindPause, remindMonthEnd]) { _, on in
                    Task {
                        if on.contains(true) { notificationsOff = !(await Reminders.authorize()) }
                        Reminders.refresh()
                    }
                }
                .onChange(of: remindInMinute) { Reminders.refresh() }
                .onChange(of: longHours) { Reminders.refresh() }
                .onChange(of: pauseMinutes) { Reminders.refresh() }
                Section {
                    Toggle("Blocca con Face ID", isOn: $lock)
                } footer: {
                    Text("Quando torni nell'app chiede Face ID o il codice del telefono. Widget e Live Activity restano visibili.")
                }
                Section {
                    ShortcutsLink()
                } header: {
                    Text("Siri e automazioni")
                } footer: {
                    Text("«Ehi Siri, inizia a lavorare con employyyer», «Pausa su employyyer», «Fine turno su employyyer». In Comandi rapidi › Automazione puoi timbrare da solo quando arrivi al lavoro o te ne vai (Inizia a lavorare / Fine turno). C'è anche il controllo «Timbra» per Centro di Controllo e tasto Azione.")
                }
                Section {
                    LabeledContent("Stato", value: backup.statusText)
                    Button("Fai il backup adesso") { Task { await backup.upload() } }
                        .disabled(!backup.configured)
                } header: {
                    Text("Backup sul server")
                } footer: {
                    Text("Parte da solo quando esci dall'app. Una copia al giorno resta sul server per 30 giorni.")
                }
                Section {
                    Button("Esporta su file", systemImage: "square.and.arrow.up") {
                        do { exported = [try backup.exportFile()] } catch { problem = "Esportazione non riuscita." }
                    }
                    Button("Ripristina da file…", systemImage: "square.and.arrow.down") {
                        wantFolder = false
                        importing = true
                    }
                    if backup.folderOn {
                        LabeledContent("Copia automatica",
                                       value: backup.folderDate.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "mai")
                        Button("Cambia cartella…", systemImage: "folder") {
                            wantFolder = true
                            importing = true
                        }
                        Button("Smetti di copiare", role: .destructive) { backup.setFolder(nil) }
                    } else {
                        Button("Copia automatica in una cartella…", systemImage: "folder.badge.plus") {
                            wantFolder = true
                            importing = true
                        }
                    }
                } header: {
                    Text("Backup su file")
                } footer: {
                    if let error = backup.folderError {
                        Text(error).foregroundStyle(.red)
                    } else {
                        Text("Un file JSON con tutto, foto degli scontrini comprese. Con la copia automatica, ogni volta che esci dall'app «employyyer-backup.json» si aggiorna nella cartella scelta (meglio in iCloud Drive).")
                    }
                }
            }
            .navigationTitle("Impostazioni")
            .task { notificationsOff = await Reminders.denied() }
            .toolbar {
                Button("Fine") { dismiss() }
            }
            .sheet(item: $newKind) { k in
                NavigationStack { JobEditView(job: nil, kind: k) }
            }
            .sheet(isPresented: Binding { !exported.isEmpty } set: { if !$0 { exported = [] } }) { ShareSheet(items: exported) }
            // un solo fileImporter per vista (due non vanno): file da ripristinare o cartella per la copia
            .fileImporter(isPresented: $importing, allowedContentTypes: wantFolder ? [.folder] : [.json]) { result in
                guard case .success(let url) = result else { return }
                if wantFolder {
                    backup.setFolder(url)
                } else if let snap = Backup.read(url) {
                    pending = snap
                } else {
                    problem = "Il file non è un backup di employyyer, o è vuoto."
                }
            }
            .confirmationDialog("Ripristinare il backup?", isPresented: Binding { pending != nil } set: { if !$0 { pending = nil } },
                                titleVisibility: .visible, presenting: pending) { snap in
                Button("Sostituisci tutto", role: .destructive) {
                    backup.restore(snap)
                    if let error = backup.error { problem = error }
                }
            } message: { snap in
                Text("Backup del \(snap.exportedAt.formatted(date: .long, time: .shortened)): \(snap.entries.count) turni, \(snap.absences.count) assenze, \(snap.expenses.count) spese. Quello che c'è adesso sul telefono si cancella.")
            }
            .alert(problem ?? "", isPresented: Binding { problem != nil } set: { if !$0 { problem = nil } }) {}
        }
    }

    /// Il patrono come data di quest'anno (dell'anno conta solo giorno e mese).
    private var patronDay: Binding<Date> {
        Binding {
            let y = Calendar.current.component(.year, from: .now)
            return Calendar.current.date(from: DateComponents(year: y, month: patron / 100, day: patron % 100)) ?? .now
        } set: {
            let c = Calendar.current.dateComponents([.month, .day], from: $0)
            patron = (c.month ?? 6) * 100 + (c.day ?? 29)
        }
    }

    /// L'ora del promemoria salvata come minuti dalla mezzanotte.
    private var clockInTime: Binding<Date> {
        Binding {
            Calendar.current.date(bySettingHour: remindInMinute / 60, minute: remindInMinute % 60, second: 0, of: .now) ?? .now
        } set: {
            let c = Calendar.current.dateComponents([.hour, .minute], from: $0)
            remindInMinute = (c.hour ?? 9) * 60 + (c.minute ?? 0)
        }
    }
}
