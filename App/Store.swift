import SwiftData

/// Il database, uno per processo: lo usano l'app, Siri e i pulsanti della Live Activity (che girano nell'app).
@MainActor enum Store {
    static let container: ModelContainer = {
        do { return try ModelContainer(for: Schema(allModels)) } catch { fatalError("Database non apribile: \(error)") }
    }()

    /// Dopo ogni modifica che si vede fuori dall'app: promemoria, widget, controllo.
    static func changed() {
        Reminders.refresh()
        WorkSummary.update(container.mainContext)
    }
}
