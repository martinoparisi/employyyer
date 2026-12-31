import SwiftData
import XCTest
@testable import employyyer

final class LogicTests: XCTestCase {
    private let cal = Calendar.current

    private func d(_ y: Int, _ m: Int, _ day: Int, _ h: Int = 0, _ min: Int = 0) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: day, hour: h, minute: min))!
    }

    private let contract = [0, 480, 480, 480, 480, 480, 0] // 8 h lun–ven

    func testWorkedWithBreaks() {
        let s = Shift(start: d(2026, 12, 9, 9), end: d(2026, 12, 9, 18),
                      breaks: [Break(start: d(2026, 12, 9, 13), end: d(2026, 12, 9, 14))])
        XCTAssertEqual(Logic.worked(s), 8 * 3600)
        // in corso e in pausa: la pausa aperta conta fino ad adesso
        let open = Shift(start: d(2026, 12, 9, 9), end: nil, breaks: [Break(start: d(2026, 12, 9, 12), end: nil)])
        XCTAssertEqual(Logic.worked(open, now: d(2026, 12, 9, 12, 30)), 3 * 3600)
    }

    func testClose() {
        let lunch = Break(start: d(2026, 12, 9, 13), end: d(2026, 12, 9, 14))
        let s = Shift(start: d(2026, 12, 9, 9), end: nil, breaks: [lunch])
        // «finito un quarto d'ora fa»
        XCTAssertEqual(Logic.close(s, at: d(2026, 12, 9, 17, 45)), Shift(start: s.start, end: d(2026, 12, 9, 17, 45), breaks: [lunch]))
        // fine durante la pausa pranzo: la pausa si accorcia
        XCTAssertEqual(Logic.close(s, at: d(2026, 12, 9, 13, 30)).breaks, [Break(start: lunch.start, end: d(2026, 12, 9, 13, 30))])
        // fine prima della pausa: la pausa sparisce
        XCTAssertEqual(Logic.close(s, at: d(2026, 12, 9, 12)).breaks, [])
        // in pausa dalle 13: la fine non può essere prima, la pausa aperta si chiude alla fine
        let paused = Shift(start: s.start, end: nil, breaks: [Break(start: d(2026, 12, 9, 13), end: nil)])
        XCTAssertEqual(Logic.close(paused, at: d(2026, 12, 9, 12)), Shift(start: s.start, end: d(2026, 12, 9, 13), breaks: []))
        XCTAssertEqual(Logic.close(paused, at: d(2026, 12, 9, 13, 20)).breaks, [Break(start: d(2026, 12, 9, 13), end: d(2026, 12, 9, 13, 20))])
        // mai prima dell'inizio
        XCTAssertEqual(Logic.close(s, at: d(2026, 12, 9, 8)).end, s.start)
    }

    func testHolidays() {
        XCTAssertTrue(Logic.isHoliday(d(2026, 12, 25)))
        XCTAssertTrue(Logic.isHoliday(d(2027, 3, 29)))  // Pasquetta 2027
        XCTAssertTrue(Logic.isHoliday(d(2026, 4, 6)))   // Pasquetta 2026
        XCTAssertTrue(Logic.isHoliday(d(2026, 10, 4)))
        XCTAssertFalse(Logic.isHoliday(d(2025, 10, 4)))
        XCTAssertFalse(Logic.isHoliday(d(2026, 12, 9)))
        XCTAssertEqual(Logic.expected(contract, on: d(2026, 12, 8)), 0)        // Immacolata, martedì
        XCTAssertEqual(Logic.expected(contract, on: d(2026, 12, 9)), 8 * 3600) // mercoledì
        XCTAssertEqual(Logic.expected(contract, on: d(2026, 12, 12)), 0)       // sabato
        // patrono impostato: Santi Pietro e Paolo a Roma, 29 giugno (lunedì nel 2026)
        UserDefaults.standard.set(629, forKey: "patron")
        defer { UserDefaults.standard.removeObject(forKey: "patron") }
        XCTAssertTrue(Logic.isHoliday(d(2026, 6, 29)))
        XCTAssertEqual(Logic.expected(contract, on: d(2026, 6, 29)), 0)
        XCTAssertFalse(Logic.isHoliday(d(2026, 6, 26)))
        // settimana dal 7 al 13 dicembre 2026: l'8 è festa → 4 giorni
        XCTAssertEqual(Logic.expected(contract, from: d(2026, 12, 7), to: d(2026, 12, 14)), 32 * 3600)
    }

    func testMonthReport() {
        // dicembre 2026 visto il 10: lavorativi 1–10 = 1,2,3,4,7,9,10 (l'8 è festa) = 7 giorni = 56 h
        let month = d(2026, 12, 1).monthInterval
        let shifts = [
            Shift(start: d(2026, 12, 1, 9), end: d(2026, 12, 1, 19), breaks: []), // 10 h
            Shift(start: d(2026, 11, 30, 9), end: d(2026, 11, 30, 17), breaks: []), // fuori dal mese
        ]
        let leaves = [
            Leave(day: d(2026, 12, 2), kind: .vacation, minutes: nil),
            Leave(day: d(2026, 12, 3), kind: .permit, minutes: 120),
            Leave(day: d(2026, 12, 4), kind: .sick, minutes: nil),
            Leave(day: d(2026, 12, 28), kind: .vacation, minutes: nil), // futura: conta tra le ferie, non nelle coperte
        ]
        let r = Logic.report(shifts: shifts, leaves: leaves, contract: { _ in self.contract }, from: month.start, to: month.end,
                             now: d(2026, 12, 10, 12))
        XCTAssertEqual(r.worked, 10 * 3600)
        XCTAssertEqual(r.expected, 56 * 3600)
        XCTAssertEqual(r.covered, (8 + 2 + 8) * 3600)
        XCTAssertEqual(r.vacationDays, 2)
        XCTAssertEqual(r.permitHours, 2)
        XCTAssertEqual(r.sickDays, 1)
        XCTAssertEqual(r.overtime, (10 + 18 - 56) * 3600)
        // freelance: niente ore previste
        XCTAssertEqual(Logic.report(shifts: shifts, leaves: [], contract: nil, from: month.start, to: month.end).expected, 0)
        // recupero: il giorno è segnato ma non coperto, scala gli straordinari
        let bank = Logic.report(shifts: [], leaves: [Leave(day: d(2026, 12, 9), kind: .bank, minutes: nil)],
                                contract: { _ in self.contract }, from: month.start, to: month.end, now: d(2026, 12, 10, 12))
        XCTAssertEqual(bank.covered, 0)
        XCTAssertEqual(bank.bankHours, 8)
        XCTAssertEqual(bank.overtime, -56 * 3600)
    }

    func testMoveBreaks() {
        XCTAssertEqual(Logic.daysMoved(from: d(2026, 12, 9, 23), to: d(2026, 12, 11, 1)), 2)
        XCTAssertEqual(Logic.daysMoved(from: d(2026, 12, 9, 9), to: d(2026, 12, 9, 8)), 0)
        // dal 26 al 30 marzo 2027 si passa il cambio dell'ora (28): la pausa resta 13–14
        let moved = Logic.shift([Break(start: d(2027, 3, 26, 13), end: d(2027, 3, 26, 14))], days: 4)
        XCTAssertEqual(moved, [Break(start: d(2027, 3, 30, 13), end: d(2027, 3, 30, 14))])
    }

    func testCopyShift() {
        let t = Shift(start: d(2026, 12, 9, 9), end: d(2026, 12, 9, 18), breaks: [Break(start: d(2026, 12, 9, 13), end: d(2026, 12, 9, 14))])
        let c = Logic.copy(t, to: d(2026, 12, 3))
        XCTAssertEqual(c?.start, d(2026, 12, 3, 9))
        XCTAssertEqual(c?.end, d(2026, 12, 3, 18))
        XCTAssertEqual(c?.breaks, [Break(start: d(2026, 12, 3, 13), end: d(2026, 12, 3, 14))])
        XCTAssertEqual(c.map { Logic.worked($0) }, 8 * 3600)
        // turno di notte: stessa durata, finisce il giorno dopo
        let night = Logic.copy(Shift(start: d(2026, 12, 9, 22), end: d(2026, 12, 10, 6), breaks: []), to: d(2026, 12, 1))
        XCTAssertEqual(night?.end, d(2026, 12, 2, 6))
        // turno aperto: niente copia
        XCTAssertNil(Logic.copy(Shift(start: d(2026, 12, 9, 9), end: nil, breaks: []), to: d(2026, 12, 1)))
    }

    func testLastWorkday() {
        // dicembre 2026: il 31 è giovedì → 31; gennaio 2027: il 31 è domenica → venerdì 29
        XCTAssertEqual(Logic.lastWorkday(of: d(2026, 12, 1).monthInterval, contracts: [contract]), d(2026, 12, 31))
        XCTAssertEqual(Logic.lastWorkday(of: d(2027, 1, 1).monthInterval, contracts: [contract]), d(2027, 1, 29))
        // part-time senza venerdì → giovedì 28; nessun contratto → ultimo feriale
        XCTAssertEqual(Logic.lastWorkday(of: d(2027, 1, 1).monthInterval, contracts: [[0, 480, 480, 480, 480, 0, 0]]), d(2027, 1, 28))
        XCTAssertEqual(Logic.lastWorkday(of: d(2027, 1, 1).monthInterval, contracts: []), d(2027, 1, 29))
        XCTAssertNil(Logic.lastWorkday(of: d(2027, 1, 1).monthInterval, contracts: [[0, 0, 0, 0, 0, 0, 0]]))
    }

    func testContractHistory() {
        let full = contract, part = [0, 240, 240, 240, 240, 240, 0], other = [0, 360, 360, 360, 360, 360, 0]
        // part-time dal 1° marzo 2027: prima pieno
        var h = Logic.changeContract(history: [], current: full, from: d(2027, 3, 1))
        XCTAssertEqual(h, [ContractPeriod(until: d(2027, 3, 1), minutes: full)])
        XCTAssertEqual(Logic.contract(on: d(2027, 2, 26), current: part, history: h), full)
        XCTAssertEqual(Logic.contract(on: d(2027, 3, 1), current: part, history: h), part)
        // poi 6 h dal 1° giugno: marzo–maggio restano part-time, prima pieno
        h = Logic.changeContract(history: h, current: part, from: d(2027, 6, 1))
        XCTAssertEqual(Logic.contract(on: d(2027, 2, 26), current: other, history: h), full)
        XCTAssertEqual(Logic.contract(on: d(2027, 4, 1), current: other, history: h), part)
        XCTAssertEqual(Logic.contract(on: d(2027, 6, 1), current: other, history: h), other)
        // ripensamento: il 6 h vale già da aprile → aprile e maggio a 6 h, marzo part-time
        h = Logic.changeContract(history: h, current: other, from: d(2027, 4, 1))
        XCTAssertEqual(Logic.contract(on: d(2027, 3, 15), current: other, history: h), part)
        XCTAssertEqual(Logic.contract(on: d(2027, 5, 3), current: other, history: h), other)
        XCTAssertEqual(Logic.contract(on: d(2027, 2, 1), current: other, history: h), full)
        // «da sempre»: storico vuoto
        XCTAssertEqual(Logic.changeContract(history: h, current: other, from: nil), [])
    }

    @MainActor func testContractChangeKeepsPastMonths() throws {
        let container = try ModelContainer(for: Schema(allModels), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let c = container.mainContext
        let job = Job(name: "Studio", kind: .employee, order: 0)
        c.insert(job)
        let feb = d(2027, 2, 1).monthInterval
        let before = job.report(feb, now: d(2027, 3, 10)).expected
        XCTAssertEqual(before, 20 * 8 * 3600) // febbraio 2027: 20 giorni lavorativi
        // dal 1° marzo part-time: febbraio non cambia, marzo sì
        job.contractHistory = Logic.changeContract(history: job.contractHistory, current: job.contractMinutes, from: d(2027, 3, 1))
        job.contractMinutes = [0, 240, 240, 240, 240, 240, 0]
        XCTAssertEqual(job.report(feb, now: d(2027, 3, 10)).expected, before)
        XCTAssertEqual(job.expected(on: d(2027, 3, 2)), 4 * 3600)
        XCTAssertEqual(job.expected(on: d(2027, 2, 26)), 8 * 3600)
    }

    func testBalance() {
        let start = d(2026, 6, 15)
        XCTAssertEqual(Logic.balance(carry: 10, perYear: 22, start: start, year: 2026, used: 3), 7)
        XCTAssertEqual(Logic.balance(carry: 10, perYear: 22, start: start, year: 2027, used: 8), 24)
    }

    func testMoney() {
        XCTAssertEqual(Logic.billable(90 * 60, rateCents: 3333), 5000) // 1,5 h × 33,33 € = 49,995 → 50,00
        XCTAssertEqual(Logic.billable(7.5 * 3600, rateCents: 4000), 30000)
        // tariffe diverse: tempo sommato per tariffa, arrotondato una volta per tariffa
        XCTAssertEqual(Logic.billable([(45 * 60, 3333), (45 * 60, 3333), (3600, 4000)]), 5000 + 4000)
        XCTAssertEqual(Logic.billable([]), 0)
        XCTAssertEqual(Logic.kmCents(12.5, rate: 0.42), 525)
        XCTAssertEqual(Logic.kmCents(100, rate: 0.4123), 4123)
        XCTAssertEqual(Logic.parseNumber("12,50"), 12.5)
        XCTAssertEqual(Logic.parseNumber("1.234,5"), 1234.5)
        XCTAssertEqual(Logic.parseNumber(" 7.25 "), 7.25)
        XCTAssertNil(Logic.parseNumber("abc"))
        XCTAssertEqual(Logic.hoursText(-45 * 60, signed: true), "−0h 45m")
        XCTAssertEqual(Logic.hoursText(90 * 60, signed: true), "+1h 30m")
    }

    func testClockInReminders() {
        // da martedì 22/12/2026 alle 10: oggi è passata, 24 sì, 25–26 feste, 27 domenica, 28 in ferie
        let r = Logic.clockInReminders(now: d(2026, 12, 22, 10), days: 8, minute: 9 * 60 + 15, contracts: [contract],
                                       skip: [d(2026, 12, 28)])
        XCTAssertEqual(r, [d(2026, 12, 23, 9, 15), d(2026, 12, 24, 9, 15), d(2026, 12, 29, 9, 15)])
        XCTAssertEqual(Logic.clockInReminders(now: d(2026, 12, 22, 8), days: 1, minute: 9 * 60, contracts: [contract], skip: []),
                       [d(2026, 12, 22, 9)])
        XCTAssertEqual(Logic.clockInReminders(now: d(2026, 12, 22, 8), days: 7, minute: 9 * 60, contracts: [], skip: []), [])
        // domenica 28/3/2027 cambia l'ora alle 2: il promemoria resta alle 9 locali
        let sunday = [480, 0, 0, 0, 0, 0, 0]
        XCTAssertEqual(Logic.clockInReminders(now: d(2027, 3, 28, 1), days: 1, minute: 9 * 60, contracts: [sunday], skip: []),
                       [d(2027, 3, 28, 9)])
    }

    func testMissingDays() {
        // dicembre 2026 visto giovedì 10: lavorativi passati 1,2,3,4,7,9 (8 festa, 10 è oggi); segnati 1,2,4,7
        let marked: Set = [d(2026, 12, 1), d(2026, 12, 2), d(2026, 12, 4), d(2026, 12, 7)]
        XCTAssertEqual(Logic.missingDays(from: d(2026, 12, 1), to: d(2027, 1, 1), now: d(2026, 12, 10, 15), contracts: [{ _ in self.contract }],
                                         marked: marked), [d(2026, 12, 3), d(2026, 12, 9)])
        XCTAssertEqual(Logic.missingDays(from: d(2026, 12, 1), to: d(2027, 1, 1), now: d(2026, 12, 10), contracts: [], marked: []), [])
        XCTAssertEqual(Logic.clockText(8 * 3600 + 5 * 60), "8:05")
    }

    func testCSVLine() {
        XCTAssertEqual(Logic.csvLine(["a", "b;c", "d\"e"]), "a;\"b;c\";\"d\"\"e\"")
    }

    @MainActor func testOvertimeBank() throws {
        let container = try ModelContainer(for: Schema(allModels), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let c = container.mainContext
        let job = Job(name: "Studio", kind: .employee, order: 0)
        c.insert(job)
        job.balanceStart = d(2026, 12, 7) // lunedì; l'8 è festa
        job.overtimeCarry = -2
        for (day, hours) in [(7, 9), (9, 10), (10, 8)] {
            let e = WorkEntry(job: nil, start: d(2026, 12, day, 8), end: d(2026, 12, day, 8 + hours))
            c.insert(e)
            e.job = job
        }
        let a = Absence(job: nil, day: d(2026, 12, 11), kind: .vacation)
        c.insert(a)
        a.job = job
        try c.save()
        // venerdì 11 a mezzogiorno: conta fino a giovedì → 27 h fatte su 24 previste, −2 di partenza = +1 h
        XCTAssertEqual(job.overtimeBank(now: d(2026, 12, 11, 12)), 1 * 3600)
        // sabato: anche il venerdì in ferie (coperto) → sempre +1 h
        XCTAssertEqual(job.overtimeBank(now: d(2026, 12, 12, 12)), 1 * 3600)
        XCTAssertEqual(job.overtimeBank(now: d(2026, 12, 7, 12)), -2 * 3600) // il primo giorno conta solo la partenza
    }

    @MainActor func testBillableKeepsOldRate() throws {
        let container = try ModelContainer(for: Schema(allModels), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let c = container.mainContext
        let job = Job(name: "Cliente", kind: .freelance, order: 0)
        c.insert(job)
        job.rateCents = 5000 // tariffa attuale
        let old = WorkEntry(job: nil, start: d(2026, 11, 3, 9), end: d(2026, 11, 3, 11))
        let legacy = WorkEntry(job: nil, start: d(2026, 11, 4, 9), end: d(2026, 11, 4, 10)) // di prima: niente tariffa propria
        for e in [old, legacy] { c.insert(e); e.job = job }
        old.rateCents = 4000
        try c.save()
        XCTAssertEqual(job.billable(d(2026, 11, 1).monthInterval), 2 * 4000 + 5000)
        // turno che inizia a mezzanotte del 1°: solo nel mese nuovo
        let midnight = WorkEntry(job: nil, start: d(2026, 12, 1), end: d(2026, 12, 1, 1))
        c.insert(midnight)
        midnight.job = job
        XCTAssertEqual(job.billable(d(2026, 11, 1).monthInterval), 2 * 4000 + 5000)
        XCTAssertEqual(job.billable(d(2026, 12, 1).monthInterval), 5000)
        // novembre fatturato non incassato, dicembre da fatturare; gennaio 2027 non ancora arrivato
        job.billedMonths = [Logic.monthKey(d(2026, 11, 15))]
        XCTAssertEqual(job.billedMonths, [202611])
        var open = job.open(year: 2026, now: d(2026, 12, 20))
        XCTAssertEqual(open.unbilled, 5000)
        XCTAssertEqual(open.unpaid, 2 * 4000 + 5000)
        job.paidMonths = [202611]
        open = job.open(year: 2026, now: d(2026, 12, 20))
        XCTAssertEqual(open.unpaid, 0)
    }

    @MainActor func testSnapshotRoundTrip() throws {
        let container = try ModelContainer(for: Schema(allModels), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let c = container.mainContext
        let job = Job(name: "Studio", kind: .employee, order: 0)
        c.insert(job)
        let e = WorkEntry(job: nil, start: d(2026, 12, 9, 9), end: d(2026, 12, 9, 18))
        c.insert(e)
        e.job = job
        e.breaks = [Break(start: d(2026, 12, 9, 13), end: d(2026, 12, 9, 14))]
        e.rateCents = 4200
        let a = Absence(job: nil, day: d(2026, 12, 10), kind: .permit, minutes: 90)
        c.insert(a)
        a.job = job
        let bank = Absence(job: nil, day: d(2026, 12, 11), kind: .bank)
        c.insert(bank)
        bank.job = job
        let x = Expense(job: nil, date: d(2026, 12, 9), amountCents: 525, category: .km)
        c.insert(x)
        x.job = job
        x.km = 12.5
        x.photoID = UUID()
        job.overtimeCarry = 4.5
        job.contractHistory = [ContractPeriod(until: d(2026, 6, 1), minutes: [0, 240, 240, 240, 240, 240, 0])]
        job.billedMonths = [202611, 202612]
        job.paidMonths = [202611]
        try c.save()

        let snap = try Snapshot(c, kmRate: 0.42)
        let decoded = try Snapshot.decoder.decode(Snapshot.self, from: Snapshot.encoder.encode(snap))
        XCTAssertEqual(decoded, snap)
        try decoded.restore(into: c)
        var again = try Snapshot(c, kmRate: 0.42)
        again.exportedAt = snap.exportedAt
        XCTAssertEqual(again, snap)
        XCTAssertFalse(snap.isEmpty)
        XCTAssertEqual(try c.fetch(FetchDescriptor<Job>()).first?.entries.count, 1)
        XCTAssertEqual(try c.fetch(FetchDescriptor<Job>()).first?.overtimeCarry, 4.5)
        XCTAssertEqual(try c.fetch(FetchDescriptor<Job>()).first?.contractHistory.count, 1)
        XCTAssertEqual(try c.fetch(FetchDescriptor<Job>()).first?.paidMonths, [202611])
        XCTAssertEqual(try c.fetch(FetchDescriptor<Absence>()).filter { $0.kind == .bank }.count, 1)
        // un backup di prima, senza banca ore, si legge lo stesso
        let old = try JSONSerialization.jsonObject(with: Snapshot.encoder.encode(snap)) as! [String: Any]
        var jobs = old["jobs"] as! [[String: Any]]
        jobs[0].removeValue(forKey: "overtimeCarry")
        jobs[0].removeValue(forKey: "contractHistory")
        var trimmed = old
        trimmed["jobs"] = jobs
        let legacy = try Snapshot.decoder.decode(Snapshot.self, from: JSONSerialization.data(withJSONObject: trimmed))
        XCTAssertNil(legacy.jobs[0].overtimeCarry)
        XCTAssertNil(legacy.jobs[0].contractHistory)

        // backup su file: la foto viaggia nel JSON e torna; quello per il server non la contiene
        let expense = try XCTUnwrap(c.fetch(FetchDescriptor<Expense>()).first)
        expense.photo = Data([1, 2, 3])
        try c.save()
        XCTAssertFalse(String(decoding: try Snapshot.encoder.encode(Snapshot(c, kmRate: nil)), as: UTF8.self).contains("\"photo\""))
        let full = try Snapshot.decoder.decode(Snapshot.self, from: Snapshot.encoder.encode(Snapshot(c, kmRate: nil, photos: true)))
        expense.photo = nil
        try full.restore(into: c)
        XCTAssertEqual(try c.fetch(FetchDescriptor<Expense>()).first?.photo, Data([1, 2, 3]))
    }
}
