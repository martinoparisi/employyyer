import ActivityKit
import Foundation

struct WorkAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        /// Inizio spostato in avanti delle pause finite: il tempo lavorato è `adesso − start`.
        var start: Date
        /// In pausa da questo momento; `nil` = si lavora.
        var pausedAt: Date?

        /// Per `Text(timerInterval:pauseTime:)`: in app e in Live Activity scorre da solo.
        var interval: ClosedRange<Date> { start...start.addingTimeInterval(7 * 24 * 3600) }
    }

    var jobName: String
}
