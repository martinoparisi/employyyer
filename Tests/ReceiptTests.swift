import CoreGraphics
import XCTest
@testable import employyyer

final class ReceiptTests: XCTestCase {
    private let cal = Calendar.current
    private func d(_ y: Int, _ m: Int, _ day: Int) -> Date { cal.date(from: DateComponents(year: y, month: m, day: day))! }
    private var now: Date { cal.date(from: DateComponents(year: 2026, month: 12, day: 13, hour: 12))! }

    func testDocumentoCommerciale() {
        let r = Receipt.parse("""
            BAR CENTRALE SNC
            VIA ROMA 12 - 00184 ROMA
            P.IVA 01234567890
            DOCUMENTO COMMERCIALE
            di vendita o prestazione
            DESCRIZIONE IVA Prezzo(€)
            CAFFE 10% 1,20
            BRIOCHE 10% 1,50
            TOTALE COMPLESSIVO 2,70
            di cui IVA 0,25
            PAGAMENTO CONTANTE 5,00
            RESTO 2,30
            13-12-2026 09:41
            DOCUMENTO N. 0123-0045
            """.components(separatedBy: "\n"), now: now)
        XCTAssertEqual(r, Receipt(amountCents: 270, date: d(2026, 12, 13), merchant: "Bar Centrale Snc", category: .meals))
    }

    func testTotalOnNextLine() {
        let r = Receipt.parse(["Hotel Alpi", "Pernottamento 1 notte", "TOTALE", "EUR 120,00", "12/11/26"], now: now)
        XCTAssertEqual(r.amountCents, 12000)
        XCTAssertEqual(r.date, d(2026, 11, 12))
        XCTAssertEqual(r.category, .lodging)
        XCTAssertEqual(r.merchant, "Hotel Alpi")
    }

    func testNoKeywords() {
        let r = Receipt.parse(["ENI STATION 1234", "GASOLIO 45,30", "CONTANTI 50,00", "31/02/2026", "28/02/2026"], now: now)
        XCTAssertEqual(r.amountCents, 4530)
        XCTAssertEqual(r.category, .transport)
        XCTAssertEqual(r.date, d(2026, 2, 28)) // il 31 febbraio non esiste
    }

    func testFutureAndOldDatesIgnored() {
        XCTAssertNil(Receipt.parse(["01/01/2030", "01/01/2020"], now: now).date)
    }

    func testAmounts() {
        XCTAssertEqual(Receipt.amounts("TOTALE 1.234,56"), [123456])
        XCTAssertEqual(Receipt.amounts("Total 12.50 EUR"), [1250])
        XCTAssertEqual(Receipt.amounts("IVA 22,00%  3,96"), [396])
        XCTAssertEqual(Receipt.amounts("13.12.2026 12:30"), [])
        XCTAssertEqual(Receipt.amounts("A 3,5 B 4,25"), [425])
    }

    func testRows() {
        let rows = Receipt.rows([("2,70", CGRect(x: 0.7, y: 0.505, width: 0.1, height: 0.02)),
                                 ("BAR", CGRect(x: 0.1, y: 0.9, width: 0.2, height: 0.03)),
                                 ("TOTALE", CGRect(x: 0.1, y: 0.5, width: 0.3, height: 0.02))])
        XCTAssertEqual(rows, ["BAR", "TOTALE 2,70"])
    }
}
