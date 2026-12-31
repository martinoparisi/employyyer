import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

@main struct WorkWidgets: WidgetBundle {
    var body: some Widget {
        WorkLiveActivity()
        TodayWidget()
        ClockControl()
    }
}

struct WorkLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: WorkAttributes.self) { ctx in
            VStack(spacing: 12) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Label(ctx.attributes.jobName, systemImage: "briefcase.fill").font(.headline)
                        Text(ctx.state.pausedAt == nil ? "Al lavoro" : "In pausa").font(.subheadline).foregroundStyle(.secondary)
                    }
                    Spacer()
                    timer(ctx.state).font(.largeTitle.bold()).multilineTextAlignment(.trailing)
                }
                buttons(ctx.state)
            }
            .padding(16)
            .widgetURL(URL(string: "employyyer://oggi"))
        } dynamicIsland: { ctx in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label(ctx.attributes.jobName, systemImage: "briefcase.fill").font(.headline).lineLimit(1)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    timer(ctx.state).font(.title2.bold()).multilineTextAlignment(.trailing)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    buttons(ctx.state)
                }
            } compactLeading: {
                Image(systemName: ctx.state.pausedAt == nil ? "briefcase.fill" : "pause.fill").foregroundStyle(.indigo)
            } compactTrailing: {
                timer(ctx.state).frame(maxWidth: 64).multilineTextAlignment(.trailing)
            } minimal: {
                Image(systemName: ctx.state.pausedAt == nil ? "briefcase.fill" : "pause.fill").foregroundStyle(.indigo)
            }
            .widgetURL(URL(string: "employyyer://oggi"))
        }
    }

    private func timer(_ s: WorkAttributes.ContentState) -> some View {
        Text(timerInterval: s.interval, pauseTime: s.pausedAt, countsDown: false).monospacedDigit()
    }

    /// Pausa/Riprendi e Fine: gli intent girano nell'app, che aggiorna o chiude la Live Activity.
    private func buttons(_ s: WorkAttributes.ContentState) -> some View {
        HStack {
            Group {
                if s.pausedAt == nil {
                    Button(intent: PauseIntent()) { Label("Pausa", systemImage: "pause.fill").frame(maxWidth: .infinity) }
                } else {
                    Button(intent: ResumeIntent()) { Label("Riprendi", systemImage: "play.fill").frame(maxWidth: .infinity) }
                }
            }
            .tint(.indigo)
            Button(intent: StopIntent()) { Label("Fine", systemImage: "stop.fill").frame(maxWidth: .infinity) }
                .tint(.red)
        }
        .buttonStyle(.borderedProminent)
        .font(.subheadline.weight(.semibold))
    }
}
