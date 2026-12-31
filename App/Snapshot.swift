import Foundation
import SwiftData

/// Tutti i dati in un JSON solo, foto escluse (vanno a parte, una per volta). Il telefono è la fonte di verità.
struct Snapshot: Codable, Equatable {
    struct J: Codable, Equatable {
        var id: UUID, name: String, kind: String, order: Int, archived: Bool
        var contractMinutes: [Int], vacationDaysPerYear: Double, rolHoursPerYear: Double
        var vacationCarry: Double, rolCarry: Double, balanceStart: Date, rateCents: Int
        /// Opzionali: i backup di prima non ce l'hanno.
        var overtimeCarry: Double?
        var contractHistory: [ContractPeriod]?
        var billedMonths: [Int]?, paidMonths: [Int]?
    }
    struct E: Codable, Equatable {
        var id: UUID, job: UUID?, start: Date, end: Date?, breaks: [Break], note: String
        var rateCents: Int?
    }
    struct A: Codable, Equatable {
        var id: UUID, job: UUID?, day: Date, kind: String, minutes: Int?, note: String
    }
    struct X: Codable, Equatable {
        var id: UUID, job: UUID?, date: Date, amountCents: Int, category: String, km: Double?, note: String
        var photoID: UUID?, toReimburse: Bool, reimbursed: Bool
        /// Solo nel backup su file: sul server le foto vanno a parte.
        var photo: Data?
    }

    var version = 1
    var exportedAt = Date(timeIntervalSince1970: Date.now.timeIntervalSince1970.rounded())
    var jobs: [J]
    var entries: [E]
    var absences: [A]
    var expenses: [X]
    var kmRate: Double?
    /// Festa del patrono (`Logic.patron`); assente nei backup di prima.
    var patron: Int?

    /// Solo lavori, niente registrato: non deve mai sovrascrivere un backup buono.
    var isEmpty: Bool { entries.isEmpty && absences.isEmpty && expenses.isEmpty }

    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        // date come le tiene Foundation (secondi dal 2001): andata e ritorno senza perdere precisione
        e.outputFormatting = .sortedKeys
        return e
    }()
    static let decoder = JSONDecoder()
}

@MainActor extension Snapshot {
    /// Ordinato per id: due export degli stessi dati sono identici. `photos`: foto degli scontrini dentro il JSON.
    init(_ c: ModelContext, kmRate: Double?, photos: Bool = false) throws {
        func key(_ a: UUID, _ b: UUID) -> Bool { a.uuidString < b.uuidString }
        jobs = try c.fetch(FetchDescriptor<Job>()).sorted { key($0.id, $1.id) }.map {
            J(id: $0.id, name: $0.name, kind: $0.kindRaw, order: $0.order, archived: $0.archived,
              contractMinutes: $0.contractMinutes, vacationDaysPerYear: $0.vacationDaysPerYear,
              rolHoursPerYear: $0.rolHoursPerYear, vacationCarry: $0.vacationCarry, rolCarry: $0.rolCarry,
              balanceStart: $0.balanceStart, rateCents: $0.rateCents, overtimeCarry: $0.overtimeCarry,
              contractHistory: $0.contractHistory.isEmpty ? nil : $0.contractHistory,
              billedMonths: $0.billedMonths.isEmpty ? nil : $0.billedMonths, paidMonths: $0.paidMonths.isEmpty ? nil : $0.paidMonths)
        }
        entries = try c.fetch(FetchDescriptor<WorkEntry>()).sorted { key($0.id, $1.id) }.map {
            E(id: $0.id, job: $0.job?.id, start: $0.start, end: $0.end, breaks: $0.breaks, note: $0.note, rateCents: $0.rateCents)
        }
        absences = try c.fetch(FetchDescriptor<Absence>()).sorted { key($0.id, $1.id) }.map {
            A(id: $0.id, job: $0.job?.id, day: $0.day, kind: $0.kindRaw, minutes: $0.minutes, note: $0.note)
        }
        expenses = try c.fetch(FetchDescriptor<Expense>()).sorted { key($0.id, $1.id) }.map {
            X(id: $0.id, job: $0.job?.id, date: $0.date, amountCents: $0.amountCents, category: $0.categoryRaw,
              km: $0.km, note: $0.note, photoID: $0.photoID,
              toReimburse: $0.toReimburse, reimbursed: $0.reimbursed, photo: photos ? $0.photo : nil)
        }
        self.kmRate = kmRate
        patron = Logic.patron == 0 ? nil : Logic.patron
    }

    /// Sostituisce tutto quello che c'è nel database. Le foto arrivano dal file o dopo, dal server (`Backup.downloadPhotos`).
    func restore(into c: ModelContext) throws {
        try c.fetch(FetchDescriptor<Job>()).forEach(c.delete) // a cascata turni e assenze
        try c.fetch(FetchDescriptor<WorkEntry>()).forEach(c.delete)
        try c.fetch(FetchDescriptor<Absence>()).forEach(c.delete)
        try c.fetch(FetchDescriptor<Expense>()).forEach(c.delete)
        try c.save()

        var byID: [UUID: Job] = [:]
        for j in jobs {
            let m = Job(name: j.name, kind: JobKind(rawValue: j.kind) ?? .employee, order: j.order)
            m.id = j.id
            m.archived = j.archived
            m.contractMinutes = j.contractMinutes
            m.vacationDaysPerYear = j.vacationDaysPerYear
            m.rolHoursPerYear = j.rolHoursPerYear
            m.vacationCarry = j.vacationCarry
            m.rolCarry = j.rolCarry
            m.overtimeCarry = j.overtimeCarry ?? 0
            m.contractHistory = j.contractHistory ?? []
            m.billedMonths = j.billedMonths ?? []
            m.paidMonths = j.paidMonths ?? []
            m.balanceStart = j.balanceStart
            m.rateCents = j.rateCents
            c.insert(m)
            byID[j.id] = m
        }
        for e in entries {
            let m = WorkEntry(job: nil, start: e.start, end: e.end)
            m.id = e.id
            m.breaks = e.breaks
            m.note = e.note
            m.rateCents = e.rateCents
            c.insert(m)
            m.job = e.job.flatMap { byID[$0] }
        }
        for a in absences {
            let m = Absence(job: nil, day: a.day, kind: AbsenceKind(rawValue: a.kind) ?? .other, minutes: a.minutes)
            m.id = a.id
            m.note = a.note
            c.insert(m)
            m.job = a.job.flatMap { byID[$0] }
        }
        for x in expenses {
            let m = Expense(job: nil, date: x.date, amountCents: x.amountCents,
                            category: ExpenseCategory(rawValue: x.category) ?? .other)
            m.id = x.id
            m.km = x.km
            m.note = x.note
            m.photoID = x.photoID
            m.toReimburse = x.toReimburse
            m.reimbursed = x.reimbursed
            m.photo = x.photo
            c.insert(m)
            m.job = x.job.flatMap { byID[$0] }
        }
        try c.save()
    }
}
