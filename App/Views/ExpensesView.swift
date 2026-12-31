import PhotosUI
import SwiftData
import SwiftUI
import TipKit
import VisionKit

struct ExpensesView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \Expense.date, order: .reverse) private var expenses: [Expense]
    @State private var month = Date.now
    @State private var editing: Expense?
    @State private var adding = false
    @State private var confirmAll = false
    @State private var copying: Expense?
    @State private var query = ""

    var body: some View {
        let range = month.monthInterval
        let q = query.trimmingCharacters(in: .whitespaces)
        // cercando, tutti i mesi: «quanto ho speso di parcheggi?»
        let list = q.isEmpty ? expenses.filter { $0.date >= range.start && $0.date < range.end }
            : expenses.filter { [$0.note, $0.job?.name ?? "", $0.category.label].contains { $0.localizedStandardContains(q) } }
        NavigationStack {
            List {
                Section {
                    if q.isEmpty { MonthPicker(month: $month) }
                    LabeledContent(q.isEmpty ? "Totale" : "Totale di \(list.count) trovate", value: Logic.euro(list.reduce(0) { $0 + $1.amountCents }))
                    let open = list.filter { $0.toReimburse && !$0.reimbursed }
                    LabeledContent("Da rimborsare", value: Logic.euro(open.reduce(0) { $0 + $1.amountCents }))
                    if open.count > 1 {
                        Button("Segna tutte rimborsate", systemImage: "checkmark.circle") { confirmAll = true }
                            .confirmationDialog("Segnare rimborsate \(open.count) spese del mese?", isPresented: $confirmAll,
                                                titleVisibility: .visible) {
                                Button("Segna rimborsate") {
                                    open.forEach { $0.reimbursed = true }
                                    try? context.save()
                                }
                            }
                    }
                }
                Section {
                    ForEach(list) { x in
                        Button { editing = x } label: { ExpenseRow(x: x) }
                            .tint(.primary)
                            .swipeActions(allowsFullSwipe: false) { // eliminare vuole il tocco sul pulsante, non basta lo swipe lungo
                                Button("Elimina", systemImage: "trash", role: .destructive) {
                                    context.delete(x)
                                    try? context.save()
                                }
                            }
                            .swipeActions(edge: .leading) {
                                Button("Copia", systemImage: "doc.on.doc") { copying = x }.tint(.indigo)
                                if x.toReimburse {
                                    Button(x.reimbursed ? "Non rimborsata" : "Rimborsata", systemImage: "checkmark.circle") {
                                        x.reimbursed.toggle()
                                        try? context.save()
                                    }
                                    .tint(.green)
                                }
                            }
                    }
                }
                if list.isEmpty {
                    if q.isEmpty {
                        ContentUnavailableView("Nessuna spesa", systemImage: "eurosign.circle",
                                               description: Text("Aggiungine una con +, anche scansionando lo scontrino."))
                    } else {
                        ContentUnavailableView.search(text: q)
                    }
                }
            }
            .navigationTitle("Spese")
            .searchable(text: $query, prompt: "Cerca in tutte le spese")
            .toolbar {
                Button("Aggiungi", systemImage: "plus") { adding = true }
            }
            .settingsButton()
            .sheet(item: $editing) { ExpenseEditor(expense: $0) }
            .sheet(isPresented: $adding) { ExpenseEditor(expense: nil, day: range.contains(.now) ? .now : range.start) }
            .sheet(item: $copying) { ExpenseEditor(expense: nil, day: range.contains(.now) ? .now : range.start, template: $0) }
        }
    }
}

struct ExpenseRow: View {
    let x: Expense

    var body: some View {
        HStack {
            Image(systemName: x.category.icon).foregroundStyle(.tint).frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(x.note.isEmpty ? x.category.label : x.note).font(.subheadline.weight(.semibold)).lineLimit(1)
                let thisYear = Calendar.current.isDate(x.date, equalTo: .now, toGranularity: .year)
                Text([x.date.formatted(thisYear ? .dateTime.day().month() : .dateTime.day().month().year()), x.job?.name,
                      x.km.map { "\(Logic.number($0)) km" }]
                    .compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                HStack(spacing: 4) {
                    if x.photo != nil { Image(systemName: "doc.text.image").foregroundStyle(.secondary).accessibilityLabel("con scontrino") }
                    Text(Logic.euro(x.amountCents)).monospacedDigit()
                }
                if x.toReimburse {
                    Text(x.reimbursed ? "rimborsata" : "da rimborsare")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(x.reimbursed ? .green : .orange)
                }
            }
        }
    }
}

struct ExpenseEditor: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Job.order) private var jobs: [Job]
    @Query(filter: #Predicate<Expense> { $0.km != nil }, sort: \Expense.date, order: .reverse) private var trips: [Expense]
    @AppStorage("kmRate") private var kmRate = defaultKmRate
    @AppStorage("lastJob") private var lastJob = ""
    let expense: Expense?
    @State private var category: ExpenseCategory
    @State private var amount: Double
    @State private var km: Double
    @State private var date: Date
    @State private var jobID: UUID?
    @State private var note: String
    @State private var toReimburse: Bool
    @State private var reimbursed: Bool
    @State private var photo: Data?
    @State private var photoChanged = false
    @State private var scanning = false
    @State private var picked: PhotosPickerItem?
    @State private var reading = false
    @State private var readout: Receipt?

    /// `template`: spesa nuova uguale a quella (senza foto né rimborso), nel giorno `day`; i km col rimborso di adesso.
    init(expense: Expense?, day: Date = .now, template: Expense? = nil) {
        self.expense = expense
        let base = expense ?? template
        _category = State(initialValue: base?.category ?? .meals)
        _amount = State(initialValue: Double(base?.amountCents ?? 0) / 100)
        _km = State(initialValue: base?.km ?? 0)
        _date = State(initialValue: expense?.date ?? day)
        _jobID = State(initialValue: base?.job?.id)
        _note = State(initialValue: base?.note ?? "")
        _toReimburse = State(initialValue: base?.toReimburse ?? true)
        _reimbursed = State(initialValue: expense?.reimbursed ?? false)
        _photo = State(initialValue: expense?.photo)
    }

    /// Km non cambiati = importo di allora: una nuova tariffa non riscrive le spese vecchie.
    private var kmAmount: Int {
        if let expense, expense.category == .km, expense.km == km { return expense.amountCents }
        return Logic.kmCents(km, rate: kmRate)
    }
    private var valid: Bool { category == .km ? km > 0 : amount > 0 }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Categoria", selection: $category) {
                        ForEach(ExpenseCategory.allCases, id: \.self) { Label($0.label, systemImage: $0.icon).tag($0) }
                    }
                    if category == .km {
                        if !recentTrips.isEmpty {
                            Menu {
                                ForEach(recentTrips, id: \.0) { name, km in
                                    Button("\(name) · \(Logic.number(km)) km") {
                                        note = name
                                        self.km = km
                                    }
                                }
                            } label: {
                                Label("Tragitti recenti", systemImage: "clock.arrow.circlepath")
                            }
                        }
                        NumberField(title: "Km percorsi", value: $km, unit: "km")
                        LabeledContent("Rimborso", value: Logic.euro(kmAmount))
                    } else {
                        NumberField(title: "Importo", value: $amount, unit: "€")
                    }
                    DatePicker("Data", selection: $date, displayedComponents: .date)
                    Picker("Lavoro", selection: $jobID) {
                        Text("Nessuno").tag(UUID?.none)
                        ForEach(jobs.filter { !$0.archived || $0.id == jobID }) { Text($0.name).tag(Optional($0.id)) }
                    }
                    TextField(category == .km ? "Tragitto (es. Milano – Bergamo)" : "Nota", text: $note, axis: .vertical)
                } footer: {
                    if category == .km {
                        Text("A \(Logic.number(kmRate, digits: 4)) €/km: la tariffa si cambia nelle impostazioni.")
                    }
                }
                Section {
                    Toggle("Da rimborsare", isOn: $toReimburse)
                    if toReimburse { Toggle("Già rimborsata", isOn: $reimbursed) }
                }
                Section("Scontrino") {
                    if reading {
                        Label { Text("Leggo lo scontrino…") } icon: { ProgressView() }.foregroundStyle(.secondary)
                    } else if let readout {
                        Label(readText(readout), systemImage: "text.viewfinder").font(.footnote).foregroundStyle(.secondary)
                    }
                    if let photo, let image = UIImage(data: photo) {
                        Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 320)
                            .frame(maxWidth: .infinity)
                        Button("Togli la foto", systemImage: "trash", role: .destructive) {
                            self.photo = nil
                            photoChanged = true
                        }
                    }
                    if VNDocumentCameraViewController.isSupported {
                        Button("Scansiona scontrino", systemImage: "doc.viewfinder") { scanning = true }
                            .popoverTip(ReceiptTip())
                    }
                    PhotosPicker(selection: $picked, matching: .images) {
                        Label("Scegli dalle foto", systemImage: "photo.on.rectangle")
                    }
                }
            }
            .navigationTitle(expense == nil ? "Nuova spesa" : "Spesa")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annulla") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Salva") { save() }.disabled(!valid) }
            }
            .fullScreenCover(isPresented: $scanning) {
                Scanner { image in
                    scanning = false
                    if let image { setPhoto(image) }
                }
                .ignoresSafeArea()
            }
            .onChange(of: picked) {
                guard let picked else { return }
                Task {
                    if let data = try? await picked.loadTransferable(type: Data.self), let image = UIImage(data: data) {
                        setPhoto(image)
                    }
                    self.picked = nil
                }
            }
            .onAppear {
                if expense == nil, jobID == nil {
                    jobID = jobs.first { $0.id.uuidString == lastJob && !$0.archived }?.id
                }
            }
        }
    }

    /// Tragitti già fatti (nota + km), i più recenti, senza doppioni.
    private var recentTrips: [(String, Double)] {
        var seen = Set<String>()
        return trips.compactMap { x -> (String, Double)? in
            guard let km = x.km, !x.note.isEmpty, seen.insert(x.note.lowercased()).inserted else { return nil }
            return (x.note, km)
        }
        .prefix(8).map { $0 }
    }

    private func setPhoto(_ image: UIImage) {
        photo = Self.jpeg(image)
        photoChanged = true
        readout = nil
        guard let cg = photo.flatMap(UIImage.init(data:))?.cgImage else { return }
        reading = true
        Task {
            let r = Receipt.parse(await Receipt.read(cg))
            reading = false
            fill(r)
        }
    }

    /// Riempie solo i campi ancora vuoti: quello scritto a mano non si tocca.
    private func fill(_ r: Receipt) {
        readout = r
        let fresh = expense == nil && amount == 0
        if category != .km, amount == 0, let c = r.amountCents { amount = Double(c) / 100 }
        if expense == nil, let d = r.date { date = d }
        if note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let m = r.merchant { note = m }
        if fresh, category != .km, let c = r.category { category = c }
    }

    private func readText(_ r: Receipt) -> String {
        guard let c = r.amountCents else { return "Non ho trovato il totale: scrivilo a mano." }
        return (["Letto: \(Logic.euro(c))", r.date?.formatted(date: .numeric, time: .omitted), r.merchant] as [String?])
            .compactMap { $0 }.joined(separator: " · ")
    }

    /// Lato lungo al massimo 1600 px, JPEG medio: uno scontrino resta leggibile in ~200 KB.
    static func jpeg(_ image: UIImage) -> Data? {
        let scale = min(1, 1600 / max(image.size.width, image.size.height))
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }.jpegData(compressionQuality: 0.6)
    }

    private func save() {
        let x = expense ?? Expense(job: nil, date: date, amountCents: 0, category: category)
        if expense == nil { context.insert(x) }
        x.job = jobs.first { $0.id == jobID }
        x.categoryRaw = category.rawValue
        x.date = date
        if category == .km {
            x.amountCents = kmAmount
            x.km = km
        } else {
            x.amountCents = Int((amount * 100).rounded())
            x.km = nil
        }
        x.note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        x.toReimburse = toReimburse
        x.reimbursed = toReimburse && reimbursed
        if photoChanged {
            x.photo = photo
            x.photoID = photo == nil ? nil : UUID()
        }
        try? context.save()
        dismiss()
    }
}

/// Scanner documenti di iOS: ritaglia e raddrizza lo scontrino da solo. Si tiene la prima pagina.
struct Scanner: UIViewControllerRepresentable {
    let done: (UIImage?) -> Void

    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let vc = VNDocumentCameraViewController()
        vc.delegate = context.coordinator
        return vc
    }

    func updateUIViewController(_ vc: VNDocumentCameraViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(done: done) }

    final class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate {
        let done: (UIImage?) -> Void

        init(done: @escaping (UIImage?) -> Void) { self.done = done }

        func documentCameraViewController(_ c: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {
            done(scan.pageCount > 0 ? scan.imageOfPage(at: 0) : nil)
        }

        func documentCameraViewControllerDidCancel(_ c: VNDocumentCameraViewController) { done(nil) }

        func documentCameraViewController(_ c: VNDocumentCameraViewController, didFailWithError error: Error) { done(nil) }
    }
}
