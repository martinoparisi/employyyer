import SwiftData
import UserNotifications

/// Notifiche locali: «non hai ancora timbrato», «turno aperto da troppo», «pausa lunga».
/// Si ricalcolano da zero a ogni cambio (timbratura, app aperta o chiusa, impostazioni).
@MainActor enum Reminders {
    static let clockInKey = "remindClockIn", clockInMinuteKey = "remindClockInMinute"
    static let longShiftKey = "remindLongShift", longShiftHoursKey = "remindLongShiftHours"
    static let longPauseKey = "remindLongPause", longPauseMinutesKey = "remindLongPauseMinutes"
    static let monthEndKey = "remindMonthEnd"

    private static let center = UNUserNotificationCenter.current()
    private static var queue: Task<Void, Never>?

    /// All'avvio dell'app: azioni delle notifiche e chi le riceve.
    static func setUp() {
        center.delegate = NotificationHandler.shared
        center.setNotificationCategories([
            UNNotificationCategory(identifier: "clockin", actions: [UNNotificationAction(identifier: "start", title: "Inizia ora")],
                                   intentIdentifiers: []),
            UNNotificationCategory(identifier: "longshift", actions: [UNNotificationAction(identifier: "stop", title: "Fine turno adesso")],
                                   intentIdentifiers: []),
            UNNotificationCategory(identifier: "longpause", actions: [UNNotificationAction(identifier: "resume", title: "Riprendi")],
                                   intentIdentifiers: []),
        ])
    }

    /// Chiede il permesso; `false` se le notifiche sono spente.
    static func authorize() async -> Bool {
        (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
    }

    static func denied() async -> Bool {
        await center.notificationSettings().authorizationStatus == .denied
    }

    /// In coda: due ricalcoli insieme potrebbero rimettere un promemoria appena tolto.
    static func refresh() {
        queue = Task { [previous = queue] in
            await previous?.value
            await reschedule()
        }
    }

    private static func reschedule() async {
        let d = UserDefaults.standard
        let old = await center.pendingNotificationRequests().map(\.identifier)
        center.removePendingNotificationRequests(withIdentifiers: old)
        let c = Store.container.mainContext
        let now = Date.now
        var requests: [UNNotificationRequest] = []

        if d.bool(forKey: clockInKey) {
            let cal = Calendar.current
            let today = cal.startOfDay(for: now)
            let jobs = ((try? c.fetch(FetchDescriptor<Job>())) ?? []).filter { $0.kind == .employee && !$0.archived }
            let worked = (try? c.fetch(FetchDescriptor<WorkEntry>(predicate: #Predicate { $0.start >= today }))) ?? []
            let away = (try? c.fetch(FetchDescriptor<Absence>(predicate: #Predicate { $0.day >= today }))) ?? []
            // un'assenza anche di poche ore salta il promemoria: meglio uno in meno che uno sbagliato
            let skip = Set(worked.map { cal.startOfDay(for: $0.start) } + away.map(\.day))
            let minute = d.object(forKey: clockInMinuteKey) as? Int ?? 9 * 60
            for fire in Logic.clockInReminders(now: now, days: 14, minute: minute, contracts: jobs.map(\.contractMinutes), skip: skip) {
                requests.append(request("clockin-\(Int(fire.timeIntervalSince1970))", at: fire, category: "clockin",
                                        title: "Non hai ancora timbrato",
                                        body: "Se sei al lavoro, tieni premuto per timbrare adesso."))
            }
        }

        if d.bool(forKey: monthEndKey) {
            let cal = Calendar.current
            let contracts = ((try? c.fetch(FetchDescriptor<Job>())) ?? []).filter { $0.kind == .employee && !$0.archived }.map(\.contractMinutes)
            for i in 0..<2 { // questo mese e il prossimo: l'app si riapre prima
                guard let month = cal.date(byAdding: .month, value: i, to: now)?.monthInterval,
                      let day = Logic.lastWorkday(of: month, contracts: contracts),
                      let fire = cal.date(bySettingHour: 17, minute: 0, second: 0, of: day), fire > now else { continue }
                requests.append(request("monthend-\(i)", at: fire, category: "",
                                        title: "Fine \(month.start.formatted(.dateTime.month(.wide)))",
                                        body: "Controlla ore, assenze e spese, poi manda il riepilogo da «Mese»."))
            }
        }

        if let e = Clock.running(c) {
            let hours = d.object(forKey: longShiftHoursKey) as? Double ?? 10
            let fire = e.start.addingTimeInterval(hours * 3600)
            if d.bool(forKey: longShiftKey), fire > now {
                requests.append(request("longshift", at: fire, category: "longshift",
                                        title: "Turno aperto da \(Logic.number(hours)) ore",
                                        body: "Hai dimenticato di timbrare la fine? Tocca per correggere l'orario."))
            }
            let minutes = d.object(forKey: longPauseMinutesKey) as? Int ?? 60
            if d.bool(forKey: longPauseKey), e.isPaused, let b = e.breaks.last {
                let fire = b.start.addingTimeInterval(TimeInterval(minutes * 60))
                if fire > now {
                    requests.append(request("longpause", at: fire, category: "longpause",
                                            title: "In pausa da \(minutes) minuti", body: "Pausa finita? Tieni premuto per riprendere."))
                }
            }
        }
        for r in requests { try? await center.add(r) }
    }

    private static func request(_ id: String, at fire: Date, category: String, title: String, body: String) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.categoryIdentifier = category
        let when = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: fire)
        return UNNotificationRequest(identifier: id, content: content, trigger: UNCalendarNotificationTrigger(dateMatching: when, repeats: false))
    }
}

/// Azioni dalle notifiche (anche ad app chiusa) e banner con l'app aperta.
final class NotificationHandler: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationHandler()

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent n: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    // shortcut: da un'azione ad app chiusa iOS può rifiutare la Live Activity; il turno si salva lo stesso e la
    // Live Activity arriva alla prossima apertura (`Clock.restore`).
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive r: UNNotificationResponse) async {
        switch r.actionIdentifier {
        case "start": _ = await ClockActions.start(nil)
        case "stop": _ = await ClockActions.stop()
        case "resume": _ = await ClockActions.resume()
        case UNNotificationDefaultActionIdentifier: // tocco sulla notifica: la scheda giusta
            let tab = r.notification.request.identifier.hasPrefix("monthend") ? "mese" : "oggi"
            await MainActor.run { UserDefaults.standard.set(tab, forKey: "openTab") }
        default: break
        }
    }
}
