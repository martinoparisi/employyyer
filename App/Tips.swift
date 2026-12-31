import TipKit

// Suggerimenti che iOS mostra una volta sola (TipKit), dove servono.

struct StartLaterTip: Tip {
    var title: Text { Text("Hai iniziato da un po'?") }
    var message: Text? { Text("Tieni premuto «Inizia a lavorare» (o «Fine») per «15 minuti fa» o un altro orario.") }
    var image: Image? { Image(systemName: "hand.tap") }
}

struct MissingDaysTip: Tip {
    var title: Text { Text("Giorni da segnare") }
    var message: Text? { Text("In rosso i giorni lavorativi senza turni né assenze: toccane uno per aggiungere il turno.") }
    var image: Image? { Image(systemName: "calendar.badge.exclamationmark") }
}

struct ReceiptTip: Tip {
    var title: Text { Text("Scansiona lo scontrino") }
    var message: Text? { Text("Importo, data ed esercente si compilano da soli leggendo la foto.") }
    var image: Image? { Image(systemName: "doc.viewfinder") }
}
