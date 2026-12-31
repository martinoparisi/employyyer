import SwiftUI

/// Il mese a calendario: ore per giorno, assenze, e in rosso i giorni lavorativi passati senza niente segnato.
struct MonthGrid: View {
    let range: DateInterval
    /// Ore lavorate per giorno (inizio del giorno → secondi).
    let worked: [Date: TimeInterval]
    /// Icona dell'assenza per giorno.
    let away: [Date: String]
    let missing: Set<Date>
    /// Giorno senza ore di contratto (weekend, festivi, giorno libero del part-time): numero in grigio.
    let off: (Date) -> Bool
    /// Le assenze valgono solo per i dipendenti.
    var absences = true
    let select: (Date) -> Void
    /// Tenendo premuto un giorno: turno nuovo o assenza in quel giorno.
    var add: ((Date, Bool) -> Void)?

    private let cal = Calendar.current
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 2), count: 8)

    /// Una casella: un giorno, un buco prima del giorno 1 o dopo l'ultimo, il totale della settimana.
    private enum Cell: Hashable {
        case day(Date), blank(Int), total(Int, TimeInterval)
    }

    var body: some View {
        let first = cal.component(.weekday, from: range.start)
        let lead = (first - cal.firstWeekday + 7) % 7 // caselle vuote prima del giorno 1
        let days: [Date?] = Array(repeating: nil, count: lead)
            + sequence(first: range.start) { cal.date(byAdding: .day, value: 1, to: $0) }.prefix { $0 < range.end }.map { $0 }
        let cells = stride(from: 0, to: days.count, by: 7).flatMap { w -> [Cell] in
            let row = (0..<7).map { w + $0 < days.count ? days[w + $0] : nil }
            let sum = row.compactMap { $0.flatMap { worked[$0] } }.reduce(0, +)
            return row.enumerated().map { i, d in d.map(Cell.day) ?? .blank(w + i) } + [.total(w, sum)]
        }
        let symbols = cal.veryShortStandaloneWeekdaySymbols
        LazyVGrid(columns: columns, spacing: 4) {
            ForEach(0..<7, id: \.self) { i in
                Text(symbols[(i + cal.firstWeekday - 1) % 7]).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
            }
            Text("Sett.").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
            ForEach(cells, id: \.self) { c in
                switch c {
                case .day(let day): cell(day)
                case .blank: Color.clear.frame(height: 40)
                case .total(_, let t):
                    Text(t > 0 ? Logic.clockText(t) : "").font(.caption2.weight(.semibold)).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.6)
                        .foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 40)
                        .accessibilityLabel(t > 0 ? "Settimana: \(Logic.hoursText(t))" : "")
                }
            }
        }
        .padding(.vertical, 4)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge) // 8 colonne: oltre non ci stanno; VoiceOver legge le etichette
    }

    private func cell(_ day: Date) -> some View {
        let today = cal.isDateInToday(day)
        let off = off(day)
        let lost = missing.contains(day)
        return Button { select(day) } label: {
            VStack(spacing: 1) {
                Text("\(cal.component(.day, from: day))")
                    .font(.callout.weight(today ? .bold : .regular))
                    .foregroundStyle(off ? .secondary : .primary)
                Group {
                    if let t = worked[day] {
                        Text(Logic.clockText(t)).monospacedDigit()
                    } else if let icon = away[day] {
                        Image(systemName: icon).foregroundStyle(.orange)
                    } else if lost {
                        Image(systemName: "exclamationmark").foregroundStyle(.red)
                    } else {
                        Text(" ")
                    }
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            }
            .frame(maxWidth: .infinity, minHeight: 40)
            .background(lost ? Color.red.opacity(0.12) : today ? Color.accentColor.opacity(0.12) : .clear, in: .rect(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .contextMenu {
            if let add {
                Button("Nuovo turno", systemImage: "plus") { add(day, false) }
                if absences { Button("Segna assenza", systemImage: "beach.umbrella") { add(day, true) } }
            }
        }
        .accessibilityLabel(label(day, lost: lost))
    }

    private func label(_ day: Date, lost: Bool) -> String {
        var parts = [day.formatted(.dateTime.weekday(.wide).day().month(.wide))]
        if let t = worked[day] { parts.append(Logic.hoursText(t)) }
        if away[day] != nil { parts.append("assenza") }
        if lost { parts.append("niente segnato") }
        return parts.joined(separator: ", ")
    }
}
