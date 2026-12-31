import AppIntents
import SwiftUI
import WidgetKit

struct TodayEntry: TimelineEntry {
    let date: Date
    let s: WorkSummary
}

/// Legge il riepilogo che scrive l'app. Mentre si lavora, una voce ogni 15 minuti per la settimana;
/// a mezzanotte i totali di oggi si azzerano. Il resto lo ricarica l'app quando cambia qualcosa.
struct TodayProvider: TimelineProvider {
    func placeholder(in context: Context) -> TodayEntry { TodayEntry(date: .now, s: .sample) }

    func getSnapshot(in context: Context, completion: @escaping (TodayEntry) -> Void) {
        completion(TodayEntry(date: .now, s: context.isPreview ? .sample : .read()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<TodayEntry>) -> Void) {
        let s = WorkSummary.read()
        let now = Date.now
        let cal = Calendar.current
        let midnight = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: now)) ?? now.addingTimeInterval(86400)
        var dates = [now]
        if s.running && s.state?.pausedAt == nil {
            dates += (1...40).map { now.addingTimeInterval(Double($0) * 900) }.filter { $0 < midnight }
        }
        dates.append(midnight)
        completion(Timeline(entries: dates.map { TodayEntry(date: $0, s: s) }, policy: .never))
    }
}

extension WorkSummary {
    static var sample: WorkSummary {
        var s = WorkSummary(doneToday: 3 * 3600, expectedToday: 8 * 3600, doneWeek: 27 * 3600, expectedWeek: 40 * 3600,
                            day: Calendar.current.startOfDay(for: .now),
                            week: Calendar.current.dateInterval(of: .weekOfYear, for: .now)?.start ?? .now)
        s.job = "Lavoro"
        s.since = Date.now.addingTimeInterval(-2 * 3600)
        s.state = .init(start: Date.now.addingTimeInterval(-2 * 3600), pausedAt: nil)
        return s
    }
}

struct TodayWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "today", provider: TodayProvider()) { entry in
            TodayWidgetView(entry: entry).containerBackground(.background, for: .widget)
                .widgetURL(URL(string: "employyyer://oggi")) // tocco: l'app su «Oggi»
        }
        .configurationDisplayName("Lavoro di oggi")
        .description("Turno in corso con Pausa e Fine, ore di oggi e della settimana.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryInline, .accessoryCircular])
    }
}

struct TodayWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: TodayEntry
    private var s: WorkSummary { entry.s }

    var body: some View {
        switch family {
        case .accessoryInline: inline
        case .accessoryCircular: circular
        case .accessoryRectangular: rectangular
        case .systemMedium:
            HStack(alignment: .top, spacing: 16) {
                main
                Divider()
                weekColumn
            }
        default: main
        }
    }

    // MARK: pezzi

    /// Tempo che scorre da solo, fermo in pausa. `before`: lavorato prima di questo turno, per il totale di oggi.
    private func timer(_ st: WorkAttributes.ContentState, before: TimeInterval = 0) -> Text {
        let start = st.start.addingTimeInterval(-before)
        return Text(timerInterval: start...start.addingTimeInterval(7 * 24 * 3600), pauseTime: st.pausedAt, countsDown: false)
    }

    @ViewBuilder private var main: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let st = s.state {
                Label(s.job ?? "Lavoro", systemImage: st.pausedAt == nil ? "briefcase.fill" : "pause.fill")
                    .font(.caption.weight(.semibold)).foregroundStyle(.indigo).lineLimit(1)
                timer(st).font(.system(.title, design: .rounded).weight(.bold)).monospacedDigit()
                    .minimumScaleFactor(0.6).lineLimit(1)
                Group {
                    if st.pausedAt != nil { Text("In pausa") }
                    else if let since = s.since { Text("dalle \(since.formatted(date: .omitted, time: .shortened))") }
                }
                .font(.caption).foregroundStyle(.secondary)
                if Calendar.current.isDate(s.day, inSameDayAs: entry.date), s.doneToday > 0 {
                    Text("Oggi \(timer(st, before: s.doneToday))").font(.caption2).foregroundStyle(.secondary).monospacedDigit()
                }
                Spacer(minLength: 0)
                HStack(spacing: 6) {
                    if st.pausedAt == nil {
                        Button(intent: PauseIntent()) { Label("Pausa", systemImage: "pause.fill").labelStyle(.iconOnly).frame(maxWidth: .infinity) }.tint(.indigo)
                    } else {
                        Button(intent: ResumeIntent()) { Label("Riprendi", systemImage: "play.fill").labelStyle(.iconOnly).frame(maxWidth: .infinity) }.tint(.indigo)
                    }
                    Button(intent: StopIntent()) { Label("Fine turno", systemImage: "stop.fill").labelStyle(.iconOnly).frame(maxWidth: .infinity) }.tint(.red)
                }
                .accessibilityElement(children: .contain)
            } else {
                Text("Oggi").font(.caption.weight(.semibold)).foregroundStyle(.indigo)
                Text(Logic.hoursText(s.today(at: entry.date))).font(.system(.title, design: .rounded).weight(.bold))
                    .monospacedDigit().minimumScaleFactor(0.6).lineLimit(1)
                if s.expectedToday > 0, Calendar.current.isDate(s.day, inSameDayAs: entry.date) {
                    Text("di \(Logic.hoursText(s.expectedToday))").font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Button(intent: StartIntent()) {
                    Label("Inizia", systemImage: "play.fill").frame(maxWidth: .infinity)
                }
                .tint(.indigo)
            }
        }
        .buttonStyle(.borderedProminent)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var weekColumn: some View {
        let w = s.thisWeek(at: entry.date)
        VStack(alignment: .leading, spacing: 6) {
            Text("Settimana").font(.caption.weight(.semibold)).foregroundStyle(.indigo)
            Text(Logic.hoursText(w.done)).font(.system(.title2, design: .rounded).weight(.bold)).monospacedDigit()
            if w.expected > 0 {
                ProgressView(value: min(1, w.done / w.expected)).tint(w.done >= w.expected ? .green : .indigo)
                Text("di \(Logic.hoursText(w.expected))").font(.caption).foregroundStyle(.secondary)
                Text("\(Logic.hoursText(w.done - w.expected, signed: true))").font(.caption2).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var rectangular: some View {
        if let st = s.state {
            VStack(alignment: .leading) {
                Label(s.job ?? "Lavoro", systemImage: st.pausedAt == nil ? "briefcase.fill" : "pause.fill").font(.headline).lineLimit(1)
                timer(st).font(.title3.weight(.semibold)).monospacedDigit()
                Text(st.pausedAt == nil ? "al lavoro" : "in pausa").font(.caption)
            }
        } else {
            VStack(alignment: .leading) {
                Label("Oggi", systemImage: "briefcase").font(.headline)
                Text(Logic.hoursText(s.today(at: entry.date))).font(.title3.weight(.semibold)).monospacedDigit()
                let w = s.thisWeek(at: entry.date)
                Text("settimana \(Logic.hoursText(w.done))" + (w.expected > 0 ? " di \(Logic.hoursText(w.expected))" : "")).font(.caption)
            }
        }
    }

    @ViewBuilder private var inline: some View {
        if let st = s.state {
            Label { timer(st) } icon: { Image(systemName: st.pausedAt == nil ? "briefcase.fill" : "pause.fill") }
        } else {
            Label("Oggi \(Logic.hoursText(s.today(at: entry.date)))", systemImage: "briefcase")
        }
    }

    @ViewBuilder private var circular: some View {
        let w = s.thisWeek(at: entry.date)
        if w.expected > 0 {
            Gauge(value: min(1, w.done / w.expected)) {
                Image(systemName: s.running ? "briefcase.fill" : "briefcase")
            } currentValueLabel: {
                Text("\(Int(w.done / 3600))")
            }
            .gaugeStyle(.accessoryCircularCapacity)
        } else {
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: 0) {
                    Image(systemName: s.running ? "briefcase.fill" : "briefcase")
                    Text("\(Int(s.today(at: entry.date) / 3600))h").font(.caption.weight(.semibold))
                }
            }
        }
    }
}

/// «Timbra» nel Centro di Controllo, in schermata di blocco o sul tasto Azione.
struct ClockControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "it.mar7yyy.employyyer.clock", provider: ClockValue()) { working in
            ControlWidgetToggle("Al lavoro", isOn: working, action: ToggleClockIntent()) { on in
                Label(on ? "Al lavoro" : "Timbra", systemImage: on ? "briefcase.fill" : "briefcase")
            }
            .tint(.indigo)
        }
        .displayName("Timbra")
        .description("Inizia o chiude il turno.")
    }
}

struct ClockValue: ControlValueProvider {
    var previewValue: Bool { false }
    func currentValue() async throws -> Bool { WorkSummary.read().running }
}
