import Foundation
import SwiftData

enum JobKind: String, Codable, CaseIterable {
    case employee = "dipendente"
    case freelance

    var label: String { self == .employee ? "Dipendente" : "Freelance" }
    var icon: String { self == .employee ? "building.2.fill" : "person.crop.square.fill" }
}

/// Un lavoro: un datore di lavoro (dipendente) o un cliente (freelance).
@Model final class Job {
    var id = UUID()
    var name: String
    var kindRaw: String
    var order: Int
    var archived = false
    /// Minuti di contratto per giorno, indice = `Calendar.weekday - 1` (0 = domenica). Quello attuale: i precedenti
    /// stanno in `contractHistory`.
    var contractMinutes: [Int] = [0, 480, 480, 480, 480, 480, 0]
    /// Storico dei contratti in JSON (vedi `contractHistory`).
    var contractHistoryData = Data()
    var vacationDaysPerYear: Double = 22
    var rolHoursPerYear: Double = 72
    /// Ferie (giorni) e ROL (ore) disponibili al giorno `balanceStart`; da lì si sottraggono quelli usati.
    var vacationCarry: Double = 0
    var rolCarry: Double = 0
    /// Straordinari accumulati (banca ore) a `balanceStart`, in ore; negativi = ore da recuperare.
    var overtimeCarry: Double = 0
    var balanceStart = Calendar.current.startOfDay(for: .now)
    var rateCents = 0
    /// Freelance: mesi già fatturati e già incassati, `anno * 100 + mese` (202612 = dicembre 2026).
    var billedMonths: [Int] = []
    var paidMonths: [Int] = []
    @Relationship(deleteRule: .cascade, inverse: \WorkEntry.job) var entries: [WorkEntry] = []
    @Relationship(deleteRule: .cascade, inverse: \Absence.job) var absences: [Absence] = []
    @Relationship(deleteRule: .nullify, inverse: \Expense.job) var expenses: [Expense] = []

    init(name: String, kind: JobKind, order: Int) {
        self.name = name
        kindRaw = kind.rawValue
        self.order = order
    }

    var kind: JobKind { JobKind(rawValue: kindRaw) ?? .employee }

    var contractHistory: [ContractPeriod] {
        get { (try? JSONDecoder().decode([ContractPeriod].self, from: contractHistoryData)) ?? [] }
        set { contractHistoryData = (try? JSONEncoder().encode(newValue)) ?? Data() }
    }

    /// Il contratto di quel giorno: cambiare le ore oggi non riscrive i mesi passati.
    func contract(on day: Date) -> [Int] {
        Logic.contract(on: day, current: contractMinutes, history: contractHistory)
    }

    func expected(on day: Date) -> TimeInterval { Logic.expected(contract(on: day), on: day) }

    func expected(from: Date, to: Date) -> TimeInterval {
        let history = contractHistory // decodificato una volta, non a ogni giorno
        return Logic.expected({ Logic.contract(on: $0, current: contractMinutes, history: history) }, from: from, to: to)
    }
}

/// Un turno. `end == nil` = timbratura in corso.
@Model final class WorkEntry {
    var id = UUID()
    var job: Job?
    var start: Date
    var end: Date?
    /// Pause in JSON (vedi `breaks`).
    var breaksData = Data()
    var note = ""
    /// Tariffa oraria del freelance quando il turno è stato segnato: cambiarla dopo non riscrive i conti vecchi.
    /// `nil` per i dipendenti e per i turni di prima (vale quella del lavoro).
    var rateCents: Int?

    init(job: Job?, start: Date, end: Date? = nil) {
        self.job = job
        self.start = start
        self.end = end
    }

    var breaks: [Break] {
        get { (try? JSONDecoder().decode([Break].self, from: breaksData)) ?? [] }
        set { breaksData = (try? JSONEncoder().encode(newValue)) ?? Data() }
    }

    var shift: Shift { Shift(start: start, end: end, breaks: breaks) }
    var isPaused: Bool { end == nil && breaks.last.map { $0.end == nil } == true }
}

struct Break: Codable, Hashable {
    var start: Date
    var end: Date?
}

enum AbsenceKind: String, Codable, CaseIterable {
    case vacation = "ferie", permit = "permesso", sick = "malattia", bank = "recupero", other = "altro"

    var label: String {
        switch self {
        case .vacation: "Ferie"
        case .permit: "Permesso (ROL)"
        case .sick: "Malattia"
        case .bank: "Recupero ore (banca ore)"
        case .other: "Altro (festa, patrono…)"
        }
    }
    var icon: String {
        switch self {
        case .vacation: "beach.umbrella.fill"
        case .permit: "clock.badge.checkmark.fill"
        case .sick: "cross.case.fill"
        case .bank: "hourglass"
        case .other: "calendar.badge.checkmark"
        }
    }
}

/// Assenza di un giorno. `minutes == nil` = giornata intera.
@Model final class Absence {
    var id = UUID()
    var job: Job?
    var day: Date
    var kindRaw: String
    var minutes: Int?
    var note = ""

    init(job: Job?, day: Date, kind: AbsenceKind, minutes: Int? = nil) {
        self.job = job
        self.day = Calendar.current.startOfDay(for: day)
        kindRaw = kind.rawValue
        self.minutes = minutes
    }

    var kind: AbsenceKind { AbsenceKind(rawValue: kindRaw) ?? .other }
    var leave: Leave { Leave(day: day, kind: kind, minutes: minutes) }
}

enum ExpenseCategory: String, Codable, CaseIterable {
    case transport = "trasporti", meals = "pasti", lodging = "alloggio", material = "materiale", km, other = "altro"

    var label: String {
        switch self {
        case .transport: "Trasporti"
        case .meals: "Pasti"
        case .lodging: "Alloggio"
        case .material: "Materiale"
        case .km: "Km in auto"
        case .other: "Altro"
        }
    }
    var icon: String {
        switch self {
        case .transport: "tram.fill"
        case .meals: "fork.knife"
        case .lodging: "bed.double.fill"
        case .material: "shippingbox.fill"
        case .km: "car.fill"
        case .other: "tag.fill"
        }
    }
}

@Model final class Expense {
    var id = UUID()
    var job: Job?
    var date: Date
    var amountCents: Int
    var categoryRaw: String
    /// Solo per i km in auto: l'importo è già calcolato con la tariffa di quel momento.
    var km: Double?
    var note = ""
    @Attribute(.externalStorage) var photo: Data?
    /// Nuovo a ogni foto cambiata: sul server le foto non si sovrascrivono.
    var photoID: UUID?
    var toReimburse = true
    var reimbursed = false

    init(job: Job?, date: Date, amountCents: Int, category: ExpenseCategory) {
        self.job = job
        self.date = date
        self.amountCents = amountCents
        categoryRaw = category.rawValue
    }

    var category: ExpenseCategory { ExpenseCategory(rawValue: categoryRaw) ?? .other }
}

let allModels: [any PersistentModel.Type] = [Job.self, WorkEntry.self, Absence.self, Expense.self]

extension Job {
    /// Totali del periodo; il freelance non ha ore previste.
    func report(_ i: DateInterval, now: Date = .now) -> Report {
        let history = contractHistory
        return Logic.report(shifts: entries.map(\.shift), leaves: absences.map(\.leave),
                            contract: kind == .employee ? { Logic.contract(on: $0, current: self.contractMinutes, history: history) } : nil,
                            from: i.start, to: i.end, now: now)
    }

    /// Da fatturare nel periodo: ogni turno con la sua tariffa.
    func billable(_ i: DateInterval, now: Date = .now) -> Int {
        Logic.billable(entries.filter { $0.start >= i.start && $0.start < i.end }.map { (Logic.worked($0.shift, now: now), $0.rateCents ?? rateCents) })
    }

    /// Da fatturare e fatturato ma non incassato nei mesi dell'anno `year` (fino al mese di `now`).
    func open(year: Int, now: Date = .now) -> (unbilled: Int, unpaid: Int) {
        let cal = Calendar.current
        return (1...12).reduce((0, 0)) { sum, m in
            guard let start = cal.date(from: DateComponents(year: year, month: m)), start <= now else { return sum }
            let key = year * 100 + m, amount = billable(start.monthInterval, now: now)
            if !billedMonths.contains(key) { return (sum.0 + amount, sum.1) }
            return paidMonths.contains(key) ? sum : (sum.0, sum.1 + amount)
        }
    }

    /// Straordinari dei soli giorni già finiti del periodo (fino a ieri): a metà giornata oggi sembrerebbe in negativo.
    func settledOvertime(_ i: DateInterval, now: Date = .now) -> TimeInterval {
        let end = min(i.end, Calendar.current.startOfDay(for: now))
        return end > i.start ? report(DateInterval(start: i.start, end: end), now: now).overtime : 0
    }

    /// Banca ore: quelle di partenza più gli straordinari da `balanceStart` a ieri.
    func overtimeBank(now: Date = .now) -> TimeInterval {
        overtimeCarry * 3600 + settledOvertime(DateInterval(start: balanceStart, end: .distantFuture), now: now)
    }

    /// Ferie (giorni) e ROL (ore) che restano a fine `year`, contando anche quelli già segnati per i mesi dopo.
    func balances(year: Int) -> (vacation: Double, rol: Double) {
        let end = Calendar.current.date(from: DateComponents(year: year + 1, month: 1, day: 1)) ?? .distantFuture
        let history = contractHistory
        let used = Logic.report(shifts: [], leaves: absences.map(\.leave),
                                contract: { Logic.contract(on: $0, current: self.contractMinutes, history: history) }, from: balanceStart, to: end)
        return (Logic.balance(carry: vacationCarry, perYear: vacationDaysPerYear, start: balanceStart, year: year, used: used.vacationDays),
                Logic.balance(carry: rolCarry, perYear: rolHoursPerYear, start: balanceStart, year: year, used: used.permitHours))
    }
}
