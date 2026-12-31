import SwiftData
import SwiftUI

struct MonthView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \Job.order) private var jobs: [Job]
    @Query private var entries: [WorkEntry]
    @Query private var absences: [Absence]
    @Query private var expenses: [Expense]
    @State private var month = Date.now
    @State private var shared: Shared?
    @State private var failed = false

    private struct Shared: Identifiable {
        let id = UUID()
        let urls: [URL]
    }

    var body: some View {
        let range = month.monthInterval
        let year = Calendar.current.component(.year, from: month)
        let es = entries.filter { $0.start >= range.start && $0.start < range.end }
        let ab = absences.filter { $0.day >= range.start && $0.day < range.end }
        let xs = expenses.filter { $0.date >= range.start && $0.date < range.end }
        let shown = jobs.filter { j in !j.archived || es.contains { $0.job == j } || ab.contains { $0.job == j } }
        NavigationStack {
            List {
                Section {
                    MonthPicker(month: $month)
                    if !es.isEmpty { MonthChart(range: range, jobs: shown, entries: es) }
                }
                ForEach(shown) { job in
                    let r = job.report(range)
                    Section {
                        LabeledContent("Ore lavorate", value: Logic.hoursText(r.worked))
                        if job.kind == .employee {
                            let current = range.contains(.now)
                            let overtime = job.settledOvertime(range)
                            LabeledContent(current ? "Ore previste nel mese" : "Ore previste",
                                           value: Logic.hoursText(job.expected(from: range.start, to: range.end)))
                            LabeledContent(current ? "Straordinari a ieri" : "Straordinari") {
                                Text(Logic.hoursText(overtime, signed: true))
                                    .foregroundStyle(overtime >= -30 ? .green : .red)
                            }
                            if r.vacationDays > 0 { LabeledContent("Ferie", value: "\(Logic.number(r.vacationDays)) g") }
                            if r.permitHours > 0 { LabeledContent("Permessi", value: "\(Logic.number(r.permitHours)) h") }
                            if r.sickDays > 0 { LabeledContent("Malattia", value: "\(r.sickDays) g") }
                            if r.bankHours > 0 { LabeledContent("Recupero ore", value: "\(Logic.number(r.bankHours)) h") }
                            LabeledContent("Banca ore a ieri") {
                                let bank = job.overtimeBank()
                                Text(Logic.hoursText(bank, signed: true)).foregroundStyle(bank >= -30 ? .green : .red)
                            }
                            let b = job.balances(year: year)
                            LabeledContent("Ferie residue \(String(year))", value: "\(Logic.number(b.vacation)) g")
                            LabeledContent("ROL residui \(String(year))", value: "\(Logic.number(b.rol)) h")
                        } else {
                            LabeledContent("Tariffa", value: "\(Logic.euro(job.rateCents))/h")
                            LabeledContent("Da fatturare") {
                                Text(Logic.euro(job.billable(range))).bold()
                            }
                            let key = Logic.monthKey(range.start)
                            Toggle("Fatturato", isOn: Binding { job.billedMonths.contains(key) } set: { on in
                                job.billedMonths.removeAll { $0 == key }
                                if on { job.billedMonths.append(key) } else { job.paidMonths.removeAll { $0 == key } }
                                try? context.save()
                            })
                            if job.billedMonths.contains(key) {
                                Toggle("Incassato", isOn: Binding { job.paidMonths.contains(key) } set: { on in
                                    job.paidMonths.removeAll { $0 == key }
                                    if on { job.paidMonths.append(key) }
                                    try? context.save()
                                })
                            }
                        }
                    } header: {
                        Label(job.name, systemImage: job.kind.icon)
                    } footer: {
                        if job.kind == .employee {
                            Text("Ore previste di tutto il mese, festivi esclusi. Straordinari e banca ore contano i giorni già finiti: oggi entra domani. Residui a fine anno, contando le assenze già segnate.")
                        }
                    }
                }
                Section("Spese") {
                    LabeledContent("Totale", value: Logic.euro(xs.reduce(0) { $0 + $1.amountCents }))
                    ForEach(ExpenseCategory.allCases.filter { $0 != .km }, id: \.self) { cat in
                        let t = xs.filter { $0.category == cat }.reduce(0) { $0 + $1.amountCents }
                        if t > 0 {
                            LabeledContent { Text(Logic.euro(t)) } label: { Label(cat.label, systemImage: cat.icon) }
                        }
                    }
                    let kms = xs.filter { $0.category == .km }
                    if !kms.isEmpty {
                        LabeledContent {
                            Text("\(Logic.number(kms.reduce(0) { $0 + ($1.km ?? 0) })) km · \(Logic.euro(kms.reduce(0) { $0 + $1.amountCents }))")
                        } label: {
                            Label(ExpenseCategory.km.label, systemImage: ExpenseCategory.km.icon)
                        }
                    }
                    LabeledContent("Da rimborsare",
                                   value: Logic.euro(xs.filter { $0.toReimburse && !$0.reimbursed }.reduce(0) { $0 + $1.amountCents }))
                }
                Section {
                    NavigationLink {
                        YearView(month: $month)
                    } label: {
                        Label("Riepilogo dell'anno \(String(year))", systemImage: "calendar")
                    }
                }
            }
            .navigationTitle("Mese")
            .toolbar {
                Menu("Esporta", systemImage: "square.and.arrow.up") {
                    ShareLink("Riepilogo come testo",
                              item: Export.text(month: range, title: month.formatted(.dateTime.month(.wide).year()), jobs: shown, expenses: xs))
                    Button("PDF con scontrini", systemImage: "doc.richtext") {
                        share { [try Export.pdf(month: range, title: month.formatted(.dateTime.month(.wide).year()),
                                                jobs: shown, entries: es, absences: ab, expenses: xs)] }
                    }
                    Button("CSV per Excel", systemImage: "tablecells") {
                        share { try Export.csv(month: range, entries: es, absences: ab, expenses: xs) }
                    }
                    if shown.count > 1 {
                        // rapportino per un solo cliente o datore: solo le sue ore e le sue spese
                        ForEach(shown) { job in
                            Menu("Solo \(job.name)", systemImage: job.kind.icon) {
                                let mine = (es.filter { $0.job == job }, ab.filter { $0.job == job }, xs.filter { $0.job == job })
                                Button("PDF con scontrini", systemImage: "doc.richtext") {
                                    share { [try Export.pdf(month: range, title: "\(job.name) — " + month.formatted(.dateTime.month(.wide).year()),
                                                            jobs: [job], entries: mine.0, absences: mine.1, expenses: mine.2, job: job.name)] }
                                }
                                Button("CSV per Excel", systemImage: "tablecells") {
                                    share { try Export.csv(month: range, entries: mine.0, absences: mine.1, expenses: mine.2, job: job.name) }
                                }
                            }
                        }
                    }
                }
            }
            .settingsButton()
            .sheet(item: $shared) { ShareSheet(items: $0.urls) }
            .alert("Esportazione non riuscita", isPresented: $failed) {}
        }
    }

    private func share(_ make: () throws -> [URL]) {
        do { shared = Shared(urls: try make()) } catch { failed = true }
    }
}
