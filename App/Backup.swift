import CryptoKit
import SwiftData
import SwiftUI

/// Copia automatica sul VPS quando l'app va in background.
@MainActor @Observable final class Backup {
    static let shared = Backup()

    var context: ModelContext?
    var restorable: Snapshot?
    private(set) var lastOK = UserDefaults.standard.object(forKey: "backupAt") as? Date
    private(set) var error: String?
    private let host = Bundle.main.object(forInfoDictionaryKey: "BackupHost") as? String ?? ""
    private let token = Bundle.main.object(forInfoDictionaryKey: "BackupToken") as? String ?? ""
    /// Foto già sul server: non si rimandano.
    private var sentPhotos = Set(UserDefaults.standard.stringArray(forKey: "sentPhotos") ?? [])

    var configured: Bool { !host.isEmpty && !token.isEmpty && context != nil }
    var statusText: String {
        if !configured { return "non configurato" }
        if let error { return error }
        return lastOK.map { "ok, \($0.formatted(.relative(presentation: .named)))" } ?? "mai fatto"
    }
    private var kmRate: Double { UserDefaults.standard.object(forKey: "kmRate") as? Double ?? defaultKmRate }

    private func request(_ method: String, _ path: String) -> URLRequest? {
        // http solo verso localhost, per le prove
        guard configured, let url = URL(string: "\(host.hasPrefix("localhost") ? "http" : "https")://\(host)\(path)") else { return nil }
        var r = URLRequest(url: url, timeoutInterval: 30)
        r.httpMethod = method
        r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        return r
    }

    private func send(_ req: URLRequest, _ body: Data) async throws {
        let (_, resp) = try await URLSession.shared.upload(for: req, from: body)
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
    }

    func upload() async {
        guard configured, let context else { return }
        do {
            try context.save()
            var snap = try Snapshot(context, kmRate: kmRate)
            guard !snap.isEmpty else { return }
            // l'impronta ignora la data di export: se i dati sono gli stessi non si rimanda niente
            let exportedAt = snap.exportedAt
            snap.exportedAt = .distantPast
            let hash = SHA256.hash(data: try Snapshot.encoder.encode(snap)).map { String(format: "%02x", $0) }.joined()
            if hash == UserDefaults.standard.string(forKey: "backupHash") {
                error = nil
                return
            }
            snap.exportedAt = exportedAt
            // prima le foto: un JSON sul server non deve mai puntare a foto che lì non ci sono
            // shortcut: le foto di spese cancellate restano sul server, pulirle se lo spazio diventa un problema
            for x in try context.fetch(FetchDescriptor<Expense>()) {
                guard let id = x.photoID?.uuidString.lowercased(), let photo = x.photo, !sentPhotos.contains(id),
                      var req = request("PUT", "/photos/\(id).jpg") else { continue }
                req.setValue("image/jpeg", forHTTPHeaderField: "Content-Type")
                try await send(req, photo)
                sentPhotos.insert(id)
                UserDefaults.standard.set(Array(sentPhotos), forKey: "sentPhotos")
            }
            guard var req = request("PUT", "/backup") else { return }
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            try await send(req, try Snapshot.encoder.encode(snap))
            lastOK = .now
            error = nil
            UserDefaults.standard.set(lastOK, forKey: "backupAt")
            UserDefaults.standard.set(hash, forKey: "backupHash")
        } catch {
            self.error = "non riuscito: \(error.localizedDescription)"
        }
    }

    func uploadInBackground() {
        guard configured else { return }
        let id = UIApplication.shared.beginBackgroundTask()
        Task {
            await upload()
            UIApplication.shared.endBackgroundTask(id)
        }
    }

    func retryIfFailed() {
        if error != nil { Task { await upload() } }
    }

    /// Backup completo su file, foto comprese: per tenerlo in File/iCloud o passarlo a un altro telefono.
    func exportFile() throws -> URL {
        guard let context else { throw CocoaError(.fileWriteUnknown) }
        try context.save()
        let snap = try Snapshot(context, kmRate: kmRate, photos: true)
        let dir = FileManager.default.temporaryDirectory.appending(path: "export")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let day = snap.exportedAt.formatted(.iso8601.year().month().day())
        let url = dir.appending(path: "employyyer-backup-\(day).json")
        try Snapshot.encoder.encode(snap).write(to: url, options: .atomic)
        return url
    }

    // MARK: copia automatica in una cartella scelta (File, iCloud Drive): resta anche se il telefono si perde

    static let folderKey = "backupFolder", folderDateKey = "backupFolderDate"
    private(set) var folderError: String?
    private(set) var folderDate = UserDefaults.standard.object(forKey: folderDateKey) as? Date
    var folderOn: Bool { UserDefaults.standard.data(forKey: Self.folderKey) != nil || folderError != nil }
    /// L'ultima copia scritta in questa esecuzione: uguale = niente da riscrivere (con le foto può pesare MB).
    private var folderLast: Snapshot?

    /// `nil` smette di copiare. Il permesso sulla cartella resta in un segnalibro.
    func setFolder(_ url: URL?) {
        folderLast = nil
        guard let url else {
            UserDefaults.standard.removeObject(forKey: Self.folderKey)
            UserDefaults.standard.removeObject(forKey: Self.folderDateKey)
            folderError = nil
            folderDate = nil
            return
        }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            UserDefaults.standard.set(try url.bookmarkData(), forKey: Self.folderKey)
        } catch {
            folderError = "Non posso usare quella cartella: scegline un'altra."
            return
        }
        writeToFolder()
    }

    /// Scrive `employyyer-backup.json` nella cartella scelta, al posto di quello di prima.
    func writeToFolder() {
        guard let bookmark = UserDefaults.standard.data(forKey: Self.folderKey), let context else { return }
        let snap: Snapshot
        do {
            // database vuoto (app appena reinstallata): non si sovrascrive il backup buono
            guard try context.fetchCount(FetchDescriptor<Job>()) > 0 else { return }
            try context.save()
            var s = try Snapshot(context, kmRate: kmRate, photos: true)
            if let last = folderLast {
                s.exportedAt = last.exportedAt
                if s == last { return }
                s.exportedAt = Date(timeIntervalSince1970: Date.now.timeIntervalSince1970.rounded())
            }
            snap = s
        } catch {
            folderError = "Copia nella cartella non riuscita: sceglila di nuovo."
            return
        }
        // codifica (MB di foto) e iCloud lento fuori dal main thread: l'app sta andando in background
        let task = UIApplication.shared.beginBackgroundTask()
        Task.detached {
            let result = Result { try Self.write(snap, bookmark: bookmark) }
            await MainActor.run {
                switch result {
                case .success(let fresh):
                    if let fresh { UserDefaults.standard.set(fresh, forKey: Self.folderKey) }
                    self.folderLast = snap
                    self.folderError = nil
                    self.folderDate = .now
                    UserDefaults.standard.set(self.folderDate, forKey: Self.folderDateKey)
                case .failure:
                    self.folderError = "Copia nella cartella non riuscita: sceglila di nuovo."
                }
                UIApplication.shared.endBackgroundTask(task)
            }
        }
    }

    /// Scrive il JSON nella cartella del segnalibro; restituisce il segnalibro rinnovato se era scaduto.
    nonisolated private static func write(_ snap: Snapshot, bookmark: Data) throws -> Data? {
        var stale = false
        let dir = try URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &stale)
        let scoped = dir.startAccessingSecurityScopedResource()
        defer { if scoped { dir.stopAccessingSecurityScopedResource() } }
        let fresh = stale ? try dir.bookmarkData() : nil
        let json = try Snapshot.encoder.encode(snap)
        var failure: Error?, coordination: NSError?
        // coordinata: la cartella può essere di iCloud Drive o di un'altra app
        NSFileCoordinator().coordinate(writingItemAt: dir.appending(path: "employyyer-backup.json"), options: .forReplacing,
                                       error: &coordination) { url in
            do { try json.write(to: url, options: .atomic) } catch { failure = error }
        }
        if let e = coordination ?? failure { throw e }
        return fresh
    }

    /// Legge un backup da file; `nil` se non è un backup di employyyer o è vuoto.
    nonisolated static func read(_ url: URL) -> Snapshot? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url), let snap = try? Snapshot.decoder.decode(Snapshot.self, from: data),
              !snap.isEmpty else { return nil }
        return snap
    }

    /// Niente registrato sul telefono e un backup sul server: si propone il ripristino.
    func checkRestore() async {
        guard let req = request("GET", "/backup"), let context,
              let local = try? Snapshot(context, kmRate: nil), local.isEmpty,
              let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let snap = try? Snapshot.decoder.decode(Snapshot.self, from: data), !snap.isEmpty
        else { return }
        restorable = snap
    }

    func restore(_ snap: Snapshot) {
        restorable = nil
        guard let context else { return }
        do {
            try snap.restore(into: context)
            if let rate = snap.kmRate { UserDefaults.standard.set(rate, forKey: "kmRate") }
            if let patron = snap.patron { UserDefaults.standard.set(patron, forKey: "patron") }
            error = nil
            Store.changed()
            Clock.restore(context) // un turno aperto nel backup riprende la sua Live Activity
            Task { await downloadPhotos() }
        } catch {
            context.rollback()
            self.error = "ripristino non riuscito"
        }
    }

    /// Dopo un ripristino: le foto degli scontrini, una per una. Quelle che non arrivano restano senza.
    private func downloadPhotos() async {
        guard let context, let all = try? context.fetch(FetchDescriptor<Expense>()) else { return }
        var missing = 0
        for x in all where x.photo == nil {
            guard let id = x.photoID?.uuidString.lowercased(), let req = request("GET", "/photos/\(id).jpg") else { continue }
            if let (data, resp) = try? await URLSession.shared.data(for: req), (resp as? HTTPURLResponse)?.statusCode == 200 {
                x.photo = data
                sentPhotos.insert(id)
            } else {
                missing += 1
            }
        }
        UserDefaults.standard.set(Array(sentPhotos), forKey: "sentPhotos")
        try? context.save()
        if missing > 0 { error = "\(missing) foto di scontrini non scaricate" }
    }
}

let defaultKmRate = 0.40
