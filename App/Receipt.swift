import CoreGraphics
import Foundation
import Vision

/// Quello che si legge da uno scontrino: importo totale, data, esercente, categoria probabile.
struct Receipt: Equatable {
    var amountCents: Int?
    var date: Date?
    var merchant: String?
    var category: ExpenseCategory?

    /// Testo dello scontrino con Vision, una stringa per riga (da sopra a sotto).
    static func read(_ image: CGImage) async -> [String] {
        var request = RecognizeTextRequest()
        request.recognitionLanguages = [Locale.Language(identifier: "it-IT")]
        guard let found = try? await request.perform(on: image) else { return [] }
        return rows(found.compactMap { o in o.topCandidates(1).first.map { ($0.string, o.boundingBox.cgRect) } })
    }

    /// Pezzi di testo sulla stessa riga uniti da sinistra a destra («TOTALE» … «12,50»).
    /// Riquadri normalizzati di Vision: y cresce verso l'alto.
    static func rows(_ items: [(String, CGRect)]) -> [String] {
        var rows: [[(String, CGRect)]] = []
        for item in items.sorted(by: { $0.1.midY > $1.1.midY }) {
            if let first = rows.last?.first, abs(first.1.midY - item.1.midY) < min(first.1.height, item.1.height) * 0.6 {
                rows[rows.count - 1].append(item)
            } else {
                rows.append([item])
            }
        }
        return rows.map { $0.sorted { $0.1.minX < $1.1.minX }.map(\.0).joined(separator: " ") }
    }

    static func parse(_ lines: [String], now: Date = .now, calendar cal: Calendar = .current) -> Receipt {
        let up = lines.map { $0.uppercased() }
        return Receipt(amountCents: total(up), date: date(up, now: now, calendar: cal), merchant: merchant(lines), category: category(up))
    }

    // MARK: importo

    private static let amountPattern = try! NSRegularExpression(
        pattern: #"(?<![\d.,])(\d{1,3}(?:[.'’ ]\d{3})+|\d+)[,.](\d{2})(?![.,/]?\d)(?!\s?%)"#)

    /// Importi in centesimi trovati in una riga, da sinistra a destra. «22,00%» (IVA) e le date no.
    static func amounts(_ line: String) -> [Int] {
        amountPattern.matches(in: line, range: NSRange(line.startIndex..., in: line)).compactMap { m in
            guard let i = Range(m.range(at: 1), in: line), let c = Range(m.range(at: 2), in: line),
                  let units = Int(line[i].filter(\.isNumber)), let cents = Int(line[c]) else { return nil }
            return units * 100 + cents
        }
    }

    /// Prima le righe più sicure («TOTALE COMPLESSIVO»), poi le altre; se l'importo non è sulla riga, sta sotto.
    /// Tra più righe dello stesso tipo vince l'importo più alto (i subtotali sono più bassi).
    private static func total(_ up: [String]) -> Int? {
        let keys = [["TOTALE COMPLESSIVO"], ["TOTALE EURO", "TOTALE EUR", "TOTALE DOCUMENTO", "TOTALE"],
                    ["IMPORTO PAGATO", "PAGATO", "PAGAMENTO ELETTRONICO", "PAGAMENTO CARTA", "CARTA DI CREDITO", "BANCOMAT"],
                    ["TOTAL", "TOT.", "TOT ", "IMPORTO"]]
        for group in keys {
            var found: [Int] = []
            for (i, line) in up.enumerated()
            where group.contains(where: line.contains) && !line.contains("SUBTOT") && !line.contains("IVA") && !line.contains("SCONTO") {
                let here = amounts(line)
                if let last = here.last { found.append(last) } else if i + 1 < up.count, let next = amounts(up[i + 1]).last { found.append(next) }
            }
            if let best = found.max() { return best }
        }
        // niente parole chiave: l'importo più alto, esclusi contanti dati, resto e IVA
        return up.filter { l in !["CONTANT", "RESTO", "IVA", "%", "RIPAGATO"].contains(where: l.contains) }.flatMap(amounts).max()
    }

    // MARK: data

    private static let datePattern = try! NSRegularExpression(pattern: #"(?<!\d)(\d{1,2})[/.\-](\d{1,2})[/.\-](\d{4}|\d{2})(?!\d)"#)

    /// La prima data valida dagli ultimi due anni a domani.
    private static func date(_ up: [String], now: Date, calendar cal: Calendar) -> Date? {
        for line in up {
            for m in datePattern.matches(in: line, range: NSRange(line.startIndex..., in: line)) {
                let n = (1...3).compactMap { Range(m.range(at: $0), in: line).flatMap { Int(line[$0]) } }
                guard n.count == 3 else { continue }
                let year = n[2] < 100 ? 2000 + n[2] : n[2]
                let c = DateComponents(year: year, month: n[1], day: n[0])
                guard let d = cal.date(from: c), cal.component(.day, from: d) == n[0], cal.component(.month, from: d) == n[1],
                      d <= now.addingTimeInterval(86400), d >= now.addingTimeInterval(-2 * 365 * 86400) else { continue }
                return d
            }
        }
        return nil
    }

    // MARK: esercente e categoria

    /// La prima riga in alto che sembra un nome: almeno tre lettere, niente intestazioni fiscali o indirizzi.
    private static func merchant(_ lines: [String]) -> String? {
        let skip: Set<String> = ["DOCUMENTO", "COMMERCIALE", "SCONTRINO", "FISCALE", "IVA", "PARTITA", "CF", "VIA", "VIALE",
                                 "PIAZZA", "CORSO", "TEL", "TELEFONO", "WWW", "BENVENUTI", "BENVENUTO", "VENDITA", "PRESTAZIONE", "RT"]
        for line in lines.prefix(6) {
            let t = line.trimmingCharacters(in: .whitespaces)
            guard t.filter(\.isLetter).count >= 3, !t.contains("@"), skip.isDisjoint(with: words(t.uppercased())) else { continue }
            return String(t.prefix(40)).capitalized
        }
        return nil
    }

    private static func words(_ s: String) -> Set<String> {
        Set(s.split(whereSeparator: { !$0.isLetter && !$0.isNumber && !"&'".contains($0) }).map(String.init))
    }

    private static let categoryWords: [(ExpenseCategory, Set<String>)] = [
        (.lodging, ["HOTEL", "ALBERGO", "B&B", "OSTELLO", "AFFITTACAMERE", "PERNOTTAMENTO", "RESIDENCE", "AGRITURISMO"]),
        (.transport, ["TRENITALIA", "ITALO", "TRENORD", "TAXI", "AUTOSTRADE", "AUTOSTRADA", "PEDAGGIO", "PARCHEGGIO", "PARKING",
                      "CARBURANTE", "CARBURANTI", "BENZINA", "GASOLIO", "DIESEL", "ENI", "Q8", "ESSO", "TAMOIL", "METRO", "AUTOBUS",
                      "BIGLIETTO", "TELEPASS", "FLIXBUS"]),
        (.meals, ["RISTORANTE", "TRATTORIA", "PIZZERIA", "OSTERIA", "BAR", "CAFFE", "CAFFÈ", "CAFFETTERIA", "BISTROT", "PASTICCERIA",
                  "AUTOGRILL", "MCDONALD'S", "BURGER", "SUSHI", "COPERTO", "PRANZO", "CENA", "PANINOTECA", "GELATERIA", "ENOTECA"]),
        (.material, ["FERRAMENTA", "CARTOLERIA", "CANCELLERIA", "MEDIAWORLD", "UNIEURO", "BRICO", "BRICOMAN", "IKEA", "LEROY",
                     "EURONICS", "AMAZON"]),
    ]

    private static func category(_ up: [String]) -> ExpenseCategory? {
        let all = words(up.joined(separator: " "))
        return categoryWords.first { !$0.1.isDisjoint(with: all) }?.0
    }
}
