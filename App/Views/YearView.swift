import Charts
import SwiftData
import SwiftUI

/// L'anno in un colpo d'occhio: ore per mese, totali per lavoro, ferie e permessi usati, spese.
/// Tocca un mese per aprirlo.
struct YearView: View {
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Job.order) private var jobs: [Job]
    @Query private var entries: [WorkEntry]
    @Query private var expenses: [Expense]
    /// Il mese mostrato in «Mese»: toccando una riga ci si torna su quel mese.
    @Binding var month: Date
    @State private var year: Int

    init(month: Binding<Date>) {
        _month = month
        _year = State(initialValue: Calendar.current.component(.year, from: month.wrappedValue))
    }

    private var interval: DateInterval {
        let cal = Calendar.current
        let start = cal.date(from: DateComponents(year: year, month: 1, day: 1)) ?? .now
        return DateInterval(start: start, end: cal.date(byAdding: .year, value: 1, to: start) ?? start)
    }

    private var months: [Date] {
        (0..<12).compactMap { Calendar.current.date(byAdding: .month, value: $0, to: interval.start) }
    }

    var body: some View {
        let range = interval
        let es = entries.filter { $0.start >= range.start && $0.start < range.end } // `contains` include la fine
        let xs = expenses.filter { $0.date >= range.start && $0.date < range.end }
        let shown = jobs.filter { j in !j.archived || es.contains { $0.job == j } }
        List {
            Section {
                HStack {
                    Button("Anno prima", systemImage: "chevron.left") { year -= 1 }
                    Spacer()
                    Text(String(year)).font(.headline)
                    Spacer()
                    Button("Anno dopo", systemImage: "chevron.right") { year += 1 }
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                if !es.isEmpty { chart(es, shown) }
            }
            ForEach(shown) { job in
                let r = job.report(range)
                Section {
                    LabeledContent("Ore lavorate", value: Logic.hoursText(r.worked))
                    let days = Set(es.filter { $0.job == job }.map { Calendar.current.startOfDay(for: $0.start) }).count
                    if days > 0 {
                        LabeledContent("Giorni lavorati", value: "\(days) · media \(Logic.hoursText(r.worked / Double(days)))")
                    }
                    if job.kind == .employee {
                        let overtime = job.settledOvertime(range)
                        LabeledContent("Ore previste", value: Logic.hoursText(job.expected(from: range.start, to: range.end)))
                        LabeledContent(range.contains(.now) ? "Straordinari a ieri" : "Straordinari") {
                            Text(Logic.hoursText(overtime, signed: true)).foregroundStyle(overtime >= -30 ? .green : .red)
                        }
                        LabeledContent("Ferie usate", value: "\(Logic.number(r.vacationDays)) g")
                        LabeledContent("Permessi usati", value: "\(Logic.number(r.permitHours)) h")
                        LabeledContent("Malattia", value: "\(r.sickDays) g")
                        if r.bankHours > 0 { LabeledContent("Recupero ore", value: "\(Logic.number(r.bankHours)) h") }
                    } else {
                        LabeledContent("Fatturabile") { Text(Logic.euro(job.billable(range))).bold() }
                        let open = job.open(year: year)
                        if open.unbilled > 0 { LabeledContent("Ancora da fatturare", value: Logic.euro(open.unbilled)) }
                        if open.unpaid > 0 {
                            LabeledContent("Fatturato, da incassare") { Text(Logic.euro(open.unpaid)).foregroundStyle(.orange) }
                        }
                    }
                } header: {
                    Label(job.name, systemImage: job.kind.icon)
                }
            }
            Section("Spese") {
                LabeledContent("Totale", value: Logic.euro(xs.reduce(0) { $0 + $1.amountCents }))
                let km = xs.compactMap(\.km).reduce(0, +)
                if km > 0 { LabeledContent("Km in auto", value: "\(Logic.number(km)) km") }
                LabeledContent("Ancora da rimborsare",
                               value: Logic.euro(xs.filter { $0.toReimburse && !$0.reimbursed }.reduce(0) { $0 + $1.amountCents }))
            }
            Section("Mesi") {
                ForEach(months, id: \.self) { m in
                    let mi = m.monthInterval
                    let worked = es.filter { $0.start >= mi.start && $0.start < mi.end }.reduce(0) { $0 + Logic.worked($1.shift) }
                    let overtime = shown.filter { $0.kind == .employee }.reduce(0) { $0 + $1.settledOvertime(mi) }
                    Button {
                        month = m
                        dismiss()
                    } label: {
                        LabeledContent {
                            HStack {
                                Text(Logic.hoursText(worked)).monospacedDigit()
                                if overtime != 0, m <= .now {
                                    Text(Logic.hoursText(overtime, signed: true)).monospacedDigit()
                                        .foregroundStyle(overtime >= -30 ? .green : .red).frame(minWidth: 70, alignment: .trailing)
                                }
                            }
                        } label: {
                            Text(m.formatted(.dateTime.month(.wide)).capitalized)
                        }
                    }
                    .tint(.primary)
                }
            }
        }
        .navigationTitle("Anno \(String(year))")
    }

    /// Ore per mese, una pila per lavoro, con le ore di contratto del mese tratteggiate.
    private func chart(_ es: [WorkEntry], _ shown: [Job]) -> some View {
        let cal = Calendar.current
        let names = shown.map(\.name)
        let bars = months.flatMap { m in
            let mi = m.monthInterval
            return shown.map { j in
                (month: m, job: j.name, hours: es.filter { $0.job == j && $0.start >= mi.start && $0.start < mi.end }.reduce(0) { $0 + Logic.worked($1.shift) } / 3600)
            }
        }.filter { $0.hours > 0 }
        let expected = months.map { m in
            let mi = m.monthInterval
            return (m, shown.filter { $0.kind == .employee }.reduce(0) { $0 + $1.expected(from: mi.start, to: mi.end) } / 3600)
        }.filter { $0.1 > 0 }
        return Chart {
            ForEach(bars.indices, id: \.self) { i in
                let b = bars[i]
                BarMark(x: .value("Mese", b.month, unit: .month), y: .value("Ore", b.hours), width: .ratio(0.6))
                    .foregroundStyle(by: .value("Lavoro", b.job))
                    .cornerRadius(3)
            }
            ForEach(expected, id: \.0) { m, hours in
                RuleMark(xStart: .value("Mese", m), xEnd: .value("Mese", cal.date(byAdding: .month, value: 1, to: m) ?? m),
                         y: .value("Previste", hours))
                    .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                    .foregroundStyle(Color.secondary)
            }
        }
        .chartForegroundStyleScale(domain: names, range: Color.series)
        .chartLegend(names.count > 1 ? .visible : .hidden)
        .chartXScale(domain: interval.start...interval.end)
        .chartXAxis {
            AxisMarks(values: .stride(by: .month)) { _ in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                AxisValueLabel(format: .dateTime.month(.narrow), centered: true)
            }
        }
        .chartYAxis {
            AxisMarks { v in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                AxisValueLabel { if let h = v.as(Double.self) { Text("\(Int(h)) h") } }
            }
        }
        .frame(height: 180)
        .padding(.top, 8)
        .accessibilityLabel("Ore lavorate per mese")
    }
}
