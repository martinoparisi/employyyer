import SwiftUI
import UIKit

/// Riepilogo di un mese in CSV (per Excel) e PDF (con gli scontrini in fondo).
@MainActor enum Export {
    private static let day: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "dd/MM/yyyy"
        return f
    }()
    private static let time: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()

    private static func write(_ name: String, _ data: Data) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appending(path: "export")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appending(path: name)
        try data.write(to: url, options: .atomic)
        return url
    }

    /// «2026-12», più il lavoro se l'export è di uno solo: «2026-12-studio-rossi».
    private static func slug(_ month: DateInterval, _ job: String?) -> String {
        let c = Calendar.current.dateComponents([.year, .month], from: month.start)
        let name = (job ?? "").folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Logic.it)
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber }).joined(separator: "-")
        return String(format: "%04d-%02d", c.year ?? 0, c.month ?? 0) + (name.isEmpty ? "" : "-" + name)
    }

    /// Riepilogo in poche righe, da incollare in un messaggio.
    static func text(month: DateInterval, title: String, jobs: [Job], expenses: [Expense]) -> String {
        let current = month.contains(.now)
        var lines = ["employyyer — \(title)"]
        for job in jobs {
            let r = job.report(month)
            if job.kind == .employee {
                var parts = ["lavorate \(Logic.hoursText(r.worked)) su \(Logic.hoursText(job.expected(from: month.start, to: month.end)))",
                             "straordinari\(current ? " a ieri" : "") \(Logic.hoursText(job.settledOvertime(month), signed: true))"]
                if r.vacationDays > 0 { parts.append("ferie \(Logic.number(r.vacationDays)) g") }
                if r.permitHours > 0 { parts.append("permessi \(Logic.number(r.permitHours)) h") }
                if r.sickDays > 0 { parts.append("malattia \(r.sickDays) g") }
                if r.bankHours > 0 { parts.append("recupero \(Logic.number(r.bankHours)) h") }
                lines.append("\(job.name): " + parts.joined(separator: " · "))
            } else {
                lines.append("\(job.name): \(Logic.hoursText(r.worked)) · da fatturare \(Logic.euro(job.billable(month)))")
            }
        }
        if !expenses.isEmpty {
            let open = expenses.filter { $0.toReimburse && !$0.reimbursed }.reduce(0) { $0 + $1.amountCents }
            lines.append("Spese \(Logic.euro(expenses.reduce(0) { $0 + $1.amountCents }))" + (open > 0 ? " · da rimborsare \(Logic.euro(open))" : ""))
        }
        return lines.joined(separator: "\n")
    }

    static func csv(month: DateInterval, entries: [WorkEntry], absences: [Absence], expenses: [Expense], job: String? = nil) throws -> [URL] {
        var hours = [Logic.csvLine(["Lavoro", "Tipo", "Data", "Inizio", "Fine", "Pausa (min)", "Ore", "Compenso", "Nota"])]
        for e in entries.sorted(by: { $0.start < $1.start }) {
            let worked = Logic.worked(e.shift)
            let pause = Int((Logic.breakTime(e.breaks, until: e.end ?? .now) / 60).rounded())
            let pay = e.job?.kind == .freelance ? Logic.number(Double(Logic.billable(worked, rateCents: e.rateCents ?? e.job?.rateCents ?? 0)) / 100) : ""
            hours.append(Logic.csvLine([e.job?.name ?? "", "Turno", day.string(from: e.start), time.string(from: e.start),
                                  e.end.map(time.string) ?? "in corso", "\(pause)", Logic.number(worked / 3600), pay, e.note]))
        }
        for a in absences.sorted(by: { $0.day < $1.day }) {
            hours.append(Logic.csvLine([a.job?.name ?? "", a.kind.label, day.string(from: a.day), "", "", "",
                                  a.minutes.map { Logic.number(Double($0) / 60) } ?? "giornata", "", a.note]))
        }
        var spese = [Logic.csvLine(["Data", "Lavoro", "Categoria", "Km", "Importo", "Da rimborsare", "Rimborsata", "Nota", "Scontrino"])]
        for x in expenses.sorted(by: { $0.date < $1.date }) {
            spese.append(Logic.csvLine([day.string(from: x.date), x.job?.name ?? "", x.category.label, x.km.map { Logic.number($0) } ?? "",
                                  Logic.number(Double(x.amountCents) / 100), x.toReimburse ? "sì" : "no",
                                  x.reimbursed ? "sì" : "no", x.note, x.photo == nil ? "no" : "sì"]))
        }
        // BOM: senza, Excel legge le lettere accentate come caratteri strani
        func file(_ lines: [String]) -> Data { Data(("\u{FEFF}" + lines.joined(separator: "\r\n") + "\r\n").utf8) }
        return [try write("employyyer-ore-\(slug(month, job)).csv", file(hours)),
                try write("employyyer-spese-\(slug(month, job)).csv", file(spese))]
    }

    static func pdf(month: DateInterval, title: String, jobs: [Job], entries: [WorkEntry], absences: [Absence],
                    expenses: [Expense], job: String? = nil) throws -> URL {
        let page = CGRect(x: 0, y: 0, width: 595.2, height: 841.8) // A4
        let data = UIGraphicsPDFRenderer(bounds: page).pdfData { ctx in
            let w = PDFWriter(ctx: ctx, page: page)
            w.newPage()
            w.text("employyyer — \(title)", .systemFont(ofSize: 20, weight: .bold))
            w.space(8)

            for job in jobs {
                let mine = entries.filter { $0.job == job }.sorted { $0.start < $1.start }
                let off = absences.filter { $0.job == job }.sorted { $0.day < $1.day }
                guard !mine.isEmpty || !off.isEmpty else { continue }
                let r = job.report(month)
                w.space(10)
                w.text("\(job.name) · \(job.kind.label)", .systemFont(ofSize: 14, weight: .semibold))
                if job.kind == .employee {
                    let current = month.contains(.now)
                    w.text("Lavorate \(Logic.hoursText(r.worked)) · Previste \(Logic.hoursText(job.expected(from: month.start, to: month.end)))"
                           + " · Straordinari\(current ? " a ieri" : "") \(Logic.hoursText(job.settledOvertime(month), signed: true))")
                    w.text("Ferie \(Logic.number(r.vacationDays)) g · Permessi \(Logic.number(r.permitHours)) h · Malattia \(r.sickDays) g" + (r.bankHours > 0 ? " · Recupero \(Logic.number(r.bankHours)) h" : ""))
                } else {
                    w.text("Ore \(Logic.hoursText(r.worked)) · Da fatturare \(Logic.euro(job.billable(month)))")
                }
                w.space(4)
                let cols: [CGFloat] = [40, 130, 185, 240, 290, 350]
                w.row(["Data", "Inizio", "Fine", "Pausa", "Ore", "Nota"], cols, bold: true)
                // turni e assenze in un'unica lista per data, come un calendario
                let rows = mine.map { e in
                    (e.start, [day.string(from: e.start), time.string(from: e.start), e.end.map(time.string) ?? "—",
                               "\(Int((Logic.breakTime(e.breaks, until: e.end ?? .now) / 60).rounded()))m",
                               Logic.hoursText(Logic.worked(e.shift)), e.note], cols)
                } + off.map { a in
                    (a.day, [day.string(from: a.day), a.kind.label, "", "", a.minutes.map { Logic.hoursText(TimeInterval($0 * 60)) } ?? "giornata",
                             a.note], [40, 130, 240, 240, 290, 350] as [CGFloat])
                }
                for (_, cells, at) in rows.sorted(by: { $0.0 < $1.0 }) { w.row(cells, at) }
            }

            if !expenses.isEmpty {
                w.space(14)
                w.text("Spese", .systemFont(ofSize: 14, weight: .semibold))
                let cols: [CGFloat] = [40, 110, 190, 290, 420, 490]
                w.row(["Data", "Categoria", "Lavoro", "Nota", "Rimborso", "Importo"], cols, bold: true)
                for x in expenses.sorted(by: { $0.date < $1.date }) {
                    let note = x.km.map { "\(Logic.number($0)) km" + (x.note.isEmpty ? "" : " · \(x.note)") } ?? x.note
                    w.row([day.string(from: x.date), x.category.label, x.job?.name ?? "", note,
                           x.toReimburse ? (x.reimbursed ? "rimborsata" : "da rimb.") : "—", Logic.euro(x.amountCents)], cols)
                }
                let total = expenses.reduce(0) { $0 + $1.amountCents }
                let open = expenses.filter { $0.toReimburse && !$0.reimbursed }.reduce(0) { $0 + $1.amountCents }
                w.space(4)
                w.text("Totale \(Logic.euro(total)) · Da rimborsare \(Logic.euro(open))", .systemFont(ofSize: 11, weight: .semibold))
            }

            for x in expenses.sorted(by: { $0.date < $1.date }) {
                guard let data = x.photo, let image = UIImage(data: data) else { continue }
                w.newPage()
                w.text("Scontrino · \(day.string(from: x.date)) · \(x.category.label) · \(Logic.euro(x.amountCents))"
                       + (x.note.isEmpty ? "" : " · \(x.note)"), .systemFont(ofSize: 12, weight: .semibold))
                w.image(image)
            }
        }
        return try write("employyyer-\(slug(month, job)).pdf", data)
    }
}

/// Scrive righe dall'alto in basso e va a pagina nuova quando non c'è più posto.
private final class PDFWriter {
    let ctx: UIGraphicsPDFRendererContext
    let page: CGRect
    let margin: CGFloat = 40
    var y: CGFloat = 0

    init(ctx: UIGraphicsPDFRendererContext, page: CGRect) {
        self.ctx = ctx
        self.page = page
    }

    func newPage() {
        ctx.beginPage()
        y = margin
    }

    func space(_ h: CGFloat) { y += h }

    private func fit(_ h: CGFloat) { if y + h > page.height - margin { newPage() } }

    private func attrs(_ font: UIFont) -> [NSAttributedString.Key: Any] {
        let p = NSMutableParagraphStyle()
        p.lineBreakMode = .byTruncatingTail
        return [.font: font, .paragraphStyle: p]
    }

    func text(_ s: String, _ font: UIFont = .systemFont(ofSize: 10)) {
        let h = font.lineHeight + 3
        fit(h)
        (s as NSString).draw(in: CGRect(x: margin, y: y, width: page.width - 2 * margin, height: h), withAttributes: attrs(font))
        y += h
    }

    /// Colonne alle x date; ognuna larga fino alla successiva.
    func row(_ cells: [String], _ xs: [CGFloat], bold: Bool = false) {
        let font = UIFont.systemFont(ofSize: 9, weight: bold ? .semibold : .regular)
        let h = font.lineHeight + 3
        fit(h)
        for (i, cell) in cells.enumerated() {
            let right = i + 1 < xs.count && xs[i + 1] > xs[i] ? xs[i + 1] : page.width - margin
            (cell as NSString).draw(in: CGRect(x: xs[i], y: y, width: right - xs[i] - 4, height: h), withAttributes: attrs(font))
        }
        y += h
    }

    /// Immagine adattata allo spazio che resta nella pagina.
    func image(_ img: UIImage) {
        let box = CGRect(x: margin, y: y + 8, width: page.width - 2 * margin, height: page.height - margin - y - 8)
        let scale = min(box.width / img.size.width, box.height / img.size.height)
        let size = CGSize(width: img.size.width * scale, height: img.size.height * scale)
        img.draw(in: CGRect(x: box.midX - size.width / 2, y: box.minY, width: size.width, height: size.height))
    }
}

/// Foglio di condivisione di iOS per i file esportati.
struct ShareSheet: UIViewControllerRepresentable {
    let items: [URL]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}
