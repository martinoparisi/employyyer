import Charts
import SwiftUI

/// Ore lavorate per giorno nel mese, una pila per lavoro, con le ore di contratto tratteggiate.
/// Tocca o trascina per leggere il giorno.
struct MonthChart: View {
    let range: DateInterval
    let jobs: [Job]
    let entries: [WorkEntry]
    @State private var selected: Date?

    private struct Key: Hashable { let day: Date, job: String }

    private struct Bar: Identifiable {
        let id: Key, hours: Double
        var day: Date { id.day }
        var job: String { id.job }
    }

    var body: some View {
        let cal = Calendar.current
        let bars = Dictionary(grouping: entries) { Key(day: cal.startOfDay(for: $0.start), job: $0.job?.name ?? "Senza lavoro") }
            .map { Bar(id: $0.key, hours: $0.value.reduce(0) { $0 + Logic.worked($1.shift) } / 3600) }
        // colore fisso per lavoro, nell'ordine dei lavori: un mese senza un lavoro non ricolora gli altri
        let names = jobs.map(\.name) + Set(bars.map(\.job)).subtracting(jobs.map(\.name)).sorted()
        let employees = jobs.filter { $0.kind == .employee }
        let days = sequence(first: range.start) { cal.date(byAdding: .day, value: 1, to: $0) }.prefix { $0 < range.end }
        let expected = days.map { d in (d, employees.reduce(0) { $0 + $1.expected(on: d) } / 3600) }
            .filter { $0.1 > 0 }
        let pick = selected.map { cal.startOfDay(for: $0) }

        Chart {
            ForEach(bars) { b in
                BarMark(x: .value("Giorno", b.day, unit: .day), y: .value("Ore", b.hours), width: .ratio(0.7))
                    .foregroundStyle(by: .value("Lavoro", b.job))
                    .cornerRadius(3)
            }
            ForEach(expected, id: \.0) { day, hours in
                RuleMark(xStart: .value("Giorno", day), xEnd: .value("Giorno", cal.date(byAdding: .day, value: 1, to: day) ?? day),
                         y: .value("Previste", hours))
                    .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                    .foregroundStyle(Color.secondary)
            }
            if let pick {
                let worked = bars.filter { $0.day == pick }.reduce(0) { $0 + $1.hours }
                let due = expected.first { $0.0 == pick }?.1 ?? 0
                RuleMark(x: .value("Giorno", pick, unit: .day))
                    .foregroundStyle(Color.secondary.opacity(0.25))
                    .annotation(position: .top, overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                        VStack(spacing: 2) {
                            Text(pick.formatted(.dateTime.weekday(.wide).day())).font(.caption.weight(.semibold))
                            Text(Logic.hoursText(worked * 3600) + (due > 0 ? " di \(Logic.hoursText(due * 3600))" : ""))
                                .font(.caption).monospacedDigit()
                        }
                        .padding(6)
                        .background(.regularMaterial, in: .rect(cornerRadius: 6))
                    }
            }
        }
        .chartForegroundStyleScale(domain: names, range: Color.series)
        .chartLegend(names.count > 1 ? .visible : .hidden)
        .chartXScale(domain: range.start...range.end)
        .chartXAxis {
            AxisMarks(values: .stride(by: .day, count: 7)) { _ in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                AxisValueLabel(format: .dateTime.day())
            }
        }
        .chartYAxis {
            AxisMarks { v in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                AxisValueLabel { if let h = v.as(Double.self) { Text("\(Int(h)) h") } }
            }
        }
        .chartXSelection(value: $selected)
        .frame(height: 180)
        .padding(.top, 8)
        .accessibilityLabel("Ore lavorate per giorno")
    }
}

extension Color {
    /// Colori delle serie, in ordine fisso (palette dataviz validata per daltonismo, chiaro e scuro).
    static let series: [Color] = [("257de0", "338ced"), ("f47230", "e76624"), ("00b894", "00a888"), ("f2a600", "d28e05"),
                                  ("ee7fac", "e24d8b"), ("008a17", "0aac23"), ("6a4ce2", "9887ef"), ("ec4647", "eb6263")]
        .map { light, dark in
            Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: dark) : UIColor(hex: light) })
        }
}

private extension UIColor {
    convenience init(hex: String) {
        let v = Int(hex, radix: 16) ?? 0
        self.init(red: CGFloat(v >> 16 & 0xff) / 255, green: CGFloat(v >> 8 & 0xff) / 255, blue: CGFloat(v & 0xff) / 255, alpha: 1)
    }
}
