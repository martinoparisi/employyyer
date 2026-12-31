import Foundation

/// Un turno senza SwiftData, per i calcoli.
struct Shift: Equatable {
    var start: Date
    var end: Date?
    var breaks: [Break]
}

/// Un'assenza senza SwiftData. `minutes == nil` = giornata intera.
struct Leave: Equatable {
    var day: Date
    var kind: AbsenceKind
    var minutes: Int?
}

/// Ore di contratto che valevano prima di `until` (escluso): lo storico di un lavoro, dopo l'ultimo vale quello attuale.
struct ContractPeriod: Codable, Equatable {
    var until: Date
    var minutes: [Int]
}

/// Totali di un periodo per un lavoro.
struct Report: Equatable {
    var worked: TimeInterval = 0
    /// Ore di contratto fino a oggi (i giorni futuri non contano).
    var expected: TimeInterval = 0
    /// Ore di contratto coperte da assenze, fino a oggi.
    var covered: TimeInterval = 0
    var vacationDays: Double = 0
    var permitHours: Double = 0
    /// Ore prese dalla banca ore: non coprono le previste, quindi scalano gli straordinari.
    var bankHours: Double = 0
    var sickDays = 0

    var overtime: TimeInterval { worked + covered - expected }
}

/// Calcoli puri: niente database, niente data di sistema se non passata.
enum Logic {
    static func breakTime(_ breaks: [Break], until: Date) -> TimeInterval {
        breaks.reduce(0) { $0 + max(0, min($1.end ?? until, until).timeIntervalSince($1.start)) }
    }

    /// Tempo lavorato: dall'inizio alla fine (o ad adesso, se in corso) meno le pause.
    static func worked(_ s: Shift, now: Date = .now) -> TimeInterval {
        let end = s.end ?? now
        return max(0, end.timeIntervalSince(s.start) - breakTime(s.breaks, until: end))
    }

    /// Di quanti giorni di calendario si è spostato un orario (0 = stesso giorno, ora cambiata).
    static func daysMoved(from old: Date, to new: Date, calendar cal: Calendar = .current) -> Int? {
        cal.dateComponents([.day], from: cal.startOfDay(for: old), to: cal.startOfDay(for: new)).day
    }

    /// Pause spostate di `days` giorni, stessi orari (anche col cambio dell'ora).
    static func shift(_ breaks: [Break], days: Int, calendar cal: Calendar = .current) -> [Break] {
        breaks.map { b in
            Break(start: cal.date(byAdding: .day, value: days, to: b.start) ?? b.start,
                  end: b.end.map { cal.date(byAdding: .day, value: days, to: $0) ?? $0 })
        }
    }

    /// Il turno chiuso `t` rifatto nel giorno `day`: stessa ora d'inizio, stessa durata, pause spostate con lui.
    static func copy(_ t: Shift, to day: Date, calendar cal: Calendar = .current) -> Shift? {
        guard let end = t.end, let moved = daysMoved(from: t.start, to: day, calendar: cal),
              let start = cal.date(byAdding: .day, value: moved, to: t.start) else { return nil }
        return Shift(start: start, end: start.addingTimeInterval(end.timeIntervalSince(t.start)), breaks: shift(t.breaks, days: moved, calendar: cal))
    }

    /// Chiude un turno all'ora `at`, mai prima dell'inizio né della pausa aperta (che si chiude lì).
    /// Le pause cominciate dopo la fine spariscono, quelle a cavallo si accorciano.
    static func close(_ s: Shift, at: Date) -> Shift {
        var end = max(at, s.start)
        if let open = s.breaks.last, open.end == nil { end = max(end, open.start) }
        let breaks = s.breaks.compactMap { b in b.start >= end ? nil : Break(start: b.start, end: min(b.end ?? end, end)) }
        return Shift(start: s.start, end: end, breaks: breaks)
    }

    /// Ultimo giorno del mese con ore in almeno un contratto (senza contratti: ultimo feriale non festivo).
    static func lastWorkday(of month: DateInterval, contracts: [[Int]], calendar cal: Calendar = .current) -> Date? {
        sequence(first: cal.date(byAdding: .day, value: -1, to: month.end) ?? month.start) { cal.date(byAdding: .day, value: -1, to: $0) }
            .prefix { $0 >= month.start }
            .first { day in
                contracts.isEmpty ? !isHoliday(day, calendar: cal) && !cal.isDateInWeekend(day)
                    : contracts.contains { expected($0, on: day, calendar: cal) > 0 }
            }
    }

    /// Il contratto che valeva il giorno `day`: il primo periodo dello storico che finisce dopo, se no quello attuale.
    static func contract(on day: Date, current: [Int], history: [ContractPeriod]) -> [Int] {
        history.filter { day < $0.until }.min { $0.until < $1.until }?.minutes ?? current
    }

    /// Storico dopo un cambio di contratto che vale da `from` (`nil` = da sempre, era sbagliato):
    /// prima di `from` resta quello che valeva allora, i periodi dopo `from` spariscono.
    static func changeContract(history: [ContractPeriod], current: [Int], from: Date?) -> [ContractPeriod] {
        guard let from else { return [] }
        let before = contract(on: from.addingTimeInterval(-1), current: current, history: history)
        return history.filter { $0.until < from } + [ContractPeriod(until: from, minutes: before)]
    }

    /// Domenica di Pasqua (algoritmo gregoriano anonimo).
    static func easter(_ y: Int) -> DateComponents {
        let a = y % 19, b = y / 100, c = y % 100, d = b / 4, e = b % 4
        let f = (b + 8) / 25, g = (b - f + 1) / 3
        let h = (19 * a + b - d - g + 15) % 30
        let i = c / 4, k = c % 4
        let l = (32 + 2 * e + 2 * i - h - k) % 7
        let m = (a + 11 * h + 22 * l) / 451
        let n = h + l - 7 * m + 114
        return DateComponents(year: y, month: n / 31, day: n % 31 + 1)
    }

    /// `anno * 100 + mese` del mese di `day` (chiave dei mesi fatturati).
    static func monthKey(_ day: Date, calendar cal: Calendar = .current) -> Int {
        cal.component(.year, from: day) * 100 + cal.component(.month, from: day)
    }

    /// Festa del patrono della propria città, `mese * 100 + giorno` (629 = 29 giugno); 0 = nessuna. Dalle impostazioni.
    static var patron: Int { UserDefaults.standard.integer(forKey: "patron") }

    /// Festività nazionali italiane più il patrono, se impostato.
    static func isHoliday(_ day: Date, calendar cal: Calendar = .current) -> Bool {
        let c = cal.dateComponents([.year, .month, .day], from: day)
        guard let y = c.year, let m = c.month, let d = c.day else { return false }
        let fixed = [(1, 1), (1, 6), (4, 25), (5, 1), (6, 2), (8, 15), (11, 1), (12, 8), (12, 25), (12, 26)]
        if fixed.contains(where: { $0 == (m, d) }) || m * 100 + d == patron { return true }
        if y >= 2026 && (m, d) == (10, 4) { return true } // San Francesco, di nuovo festa nazionale dal 2026
        guard let sunday = cal.date(from: easter(y)),
              let monday = cal.date(byAdding: .day, value: 1, to: sunday) else { return false }
        return cal.isDate(day, inSameDayAs: monday)
    }

    /// Ore di contratto di un giorno: zero nei festivi.
    static func expected(_ contract: [Int], on day: Date, calendar cal: Calendar = .current) -> TimeInterval {
        guard contract.count == 7, !isHoliday(day, calendar: cal) else { return 0 }
        return TimeInterval(contract[cal.component(.weekday, from: day) - 1] * 60)
    }

    /// Ore di contratto tra `from` e `to` (escluso).
    static func expected(_ contract: [Int], from: Date, to: Date, calendar cal: Calendar = .current) -> TimeInterval {
        expected({ _ in contract }, from: from, to: to, calendar: cal)
    }

    /// Come sopra, con un contratto che può cambiare da un giorno all'altro (storico).
    static func expected(_ contract: (Date) -> [Int], from: Date, to: Date, calendar cal: Calendar = .current) -> TimeInterval {
        var total: TimeInterval = 0
        var day = cal.startOfDay(for: from)
        while day < to {
            total += expected(contract(day), on: day, calendar: cal)
            guard let next = cal.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        return total
    }

    /// Totali tra `from` e `to` (escluso). `contract == nil` = freelance, niente ore previste.
    /// Ore previste e assenze coperte contano solo fino a oggi: un mese a metà non dà straordinari negativi.
    static func report(shifts: [Shift], leaves: [Leave], contract: ((Date) -> [Int])?, from: Date, to: Date,
                       now: Date = .now, calendar cal: Calendar = .current) -> Report {
        var r = Report()
        for s in shifts where s.start >= from && s.start < to { r.worked += worked(s, now: now) }
        let tomorrow = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: now)) ?? now
        let limit = min(to, tomorrow)
        if let contract { r.expected = expected(contract, from: from, to: limit, calendar: cal) }
        for l in leaves where l.day >= from && l.day < to {
            let full = contract.map { expected($0(l.day), on: l.day, calendar: cal) } ?? 0
            let time = l.minutes.map { TimeInterval($0 * 60) } ?? full
            if l.day < limit, l.kind != .bank { r.covered += time }
            switch l.kind {
            case .vacation: if full > 0 { r.vacationDays += min(1, time / full) }
            case .permit: r.permitHours += time / 3600
            case .sick: r.sickDays += 1
            case .bank: r.bankHours += time / 3600
            case .other: break
            }
        }
        return r
    }

    /// Ferie (giorni) o ROL (ore) che restano a fine `year`: i disponibili a `start`, più la quota annua
    /// a ogni 1° gennaio dopo `start`, meno quelli usati da `start` a fine `year` (`used`).
    static func balance(carry: Double, perYear: Double, start: Date, year: Int, used: Double,
                        calendar cal: Calendar = .current) -> Double {
        carry + perYear * Double(max(0, year - cal.component(.year, from: start))) - used
    }

    /// Quando ricordare di timbrare nei prossimi `days` giorni: alle `minute` (minuti dalla mezzanotte) dei giorni
    /// in cui almeno un contratto ha ore, saltando festivi, i giorni in `skip` (già timbrati, assenze) e le ore passate.
    static func clockInReminders(now: Date, days: Int, minute: Int, contracts: [[Int]], skip: Set<Date>,
                                 calendar cal: Calendar = .current) -> [Date] {
        let today = cal.startOfDay(for: now)
        return (0..<days).compactMap { i in
            guard let day = cal.date(byAdding: .day, value: i, to: today), !skip.contains(day),
                  contracts.contains(where: { expected($0, on: day, calendar: cal) > 0 }),
                  // bySettingHour e non +minuti: nei giorni del cambio d'ora le 9 restano le 9
                  let fire = cal.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: day), fire > now
            else { return nil }
            return fire
        }
    }

    /// Giorni lavorativi passati senza niente segnato: né turni né assenze. Oggi non conta, non è ancora finito.
    static func missingDays(from: Date, to: Date, now: Date, contracts: [(Date) -> [Int]], marked: Set<Date>,
                            calendar cal: Calendar = .current) -> [Date] {
        let end = min(to, cal.startOfDay(for: now))
        return sequence(first: cal.startOfDay(for: from)) { cal.date(byAdding: .day, value: 1, to: $0) }
            .prefix { $0 < end }
            .filter { day in !marked.contains(day) && contracts.contains { expected($0(day), on: day, calendar: cal) > 0 } }
    }

    /// «8:05», per le celle piccole.
    static func clockText(_ t: TimeInterval) -> String {
        let m = Int((t / 60).rounded())
        return "\(m / 60):" + String(format: "%02d", m % 60)
    }

    /// Compenso in centesimi per un tempo a tariffa oraria, arrotondato al centesimo.
    static func billable(_ t: TimeInterval, rateCents: Int) -> Int {
        Int((t / 3600 * Double(rateCents)).rounded())
    }

    /// Somma di tempi a tariffe diverse: tempo sommato per tariffa, poi arrotondato una volta per tariffa.
    static func billable(_ parts: [(TimeInterval, Int)]) -> Int {
        Dictionary(grouping: parts, by: \.1).reduce(0) { $0 + billable($1.value.reduce(0) { $0 + $1.0 }, rateCents: $1.key) }
    }

    static func kmCents(_ km: Double, rate: Double) -> Int { Int((km * rate * 100).rounded()) }

    /// Numero scritto a mano: «12,5», «12.5», «1.234,50».
    static func parseNumber(_ s: String) -> Double? {
        var t = s.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: " ", with: "")
        if t.contains(",") { t = t.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: ".") }
        return Double(t)
    }

    /// «7h 05m», con segno se richiesto («+1h 30m», «−0h 45m»).
    static func hoursText(_ t: TimeInterval, signed: Bool = false) -> String {
        let total = Int((abs(t) / 60).rounded())
        let text = "\(total / 60)h \(String(format: "%02d", total % 60))m"
        guard signed else { return text }
        return (t < -30 ? "−" : "+") + text
    }

    /// «7 ore e 5 minuti», per Siri.
    static func spoken(_ t: TimeInterval) -> String {
        Duration.seconds(Int((max(0, t) / 60).rounded()) * 60)
            .formatted(.units(allowed: [.hours, .minutes], width: .wide).locale(it))
    }

    static let it = Locale(identifier: "it_IT")

    static func euro(_ cents: Int) -> String {
        (Decimal(cents) / 100).formatted(.currency(code: "EUR").locale(it))
    }

    /// «12,5» senza zeri inutili, per i campi da modificare e il CSV.
    static func number(_ x: Double, digits: Int = 2) -> String {
        x.formatted(.number.precision(.fractionLength(0...digits)).grouping(.never).locale(it))
    }

    /// Una riga CSV per Excel italiano: `;` come separatore, virgolette solo dove servono.
    static func csvLine(_ fields: [String]) -> String {
        fields.map { f in
            f.contains(where: { ";\"\n\r".contains($0) }) ? "\"" + f.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : f
        }.joined(separator: ";")
    }
}

extension Date {
    var monthInterval: DateInterval {
        Calendar.current.dateInterval(of: .month, for: self) ?? DateInterval(start: self, duration: 0)
    }
}
