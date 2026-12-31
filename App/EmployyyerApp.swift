import LocalAuthentication
import SwiftData
import SwiftUI
import TipKit

@main struct EmployyyerApp: App {
    init() {
        Backup.shared.context = Store.container.mainContext
        Reminders.setUp()
        try? Tips.configure()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .modelContainer(Store.container)
                .tint(.indigo)
        }
    }
}

struct RootView: View {
    @Environment(\.scenePhase) private var phase
    @Environment(\.modelContext) private var context
    @Query private var jobs: [Job]
    @State private var backup = Backup.shared
    @AppStorage("lock") private var lockEnabled = false
    @State private var tab = "oggi"
    /// Scheda da aprire chiesta da fuori (notifica di fine mese); letta e svuotata, anche ad app appena lanciata.
    @AppStorage("openTab") private var openTab = ""
    @State private var locked = UserDefaults.standard.bool(forKey: "lock")
    /// Chiedere Face ID solo tornando dal background: il suo stesso pannello rende l'app inattiva e poi attiva.
    @State private var prompt = true

    var body: some View {
        Group {
            if jobs.isEmpty {
                OnboardingView()
            } else {
                TabView(selection: $tab) {
                    Tab("Oggi", systemImage: "clock.fill", value: "oggi") { TodayView() }
                    Tab("Ore", systemImage: "calendar", value: "ore") { HoursView() }
                    Tab("Spese", systemImage: "eurosign.circle.fill", value: "spese") { ExpensesView() }
                    Tab("Mese", systemImage: "chart.bar.doc.horizontal.fill", value: "mese") { MonthView() }
                }
                .onOpenURL { url in
                    // employyyer://mese → «Mese»; solo le schede che esistono
                    if let host = url.host(), ["oggi", "ore", "spese", "mese"].contains(host) { tab = host }
                }
                .onChange(of: openTab, initial: true) {
                    guard !openTab.isEmpty else { return }
                    tab = openTab
                    openTab = ""
                }
            }
        }
        .overlay { if locked { LockView(unlock: unlock) } }
        .onChange(of: phase) { _, new in
            if new == .background, lockEnabled {
                locked = true
                prompt = true
            }
            if new == .active, locked, prompt {
                prompt = false
                unlock()
            }
            if new == .background {
                backup.uploadInBackground()
                backup.writeToFolder()
            }
            if new == .active {
                backup.retryIfFailed()
                Clock.restore(context) // iOS chiude la Live Activity dopo 8 h: in primo piano si può rifare
            }
            if new != .inactive { Store.changed() } // ferie e turni segnati a mano cambiano promemoria e widget
        }
        .task {
            if locked {
                prompt = false
                unlock()
            }
            Clock.restore(context) // qui l'app è in primo piano: iOS accetta la Live Activity
            await backup.checkRestore()
        }
        .alert("Backup trovato", isPresented: Binding { backup.restorable != nil } set: { if !$0 { backup.restorable = nil } },
               presenting: backup.restorable) { snap in
            Button("Ripristina") { backup.restore(snap) }
            Button("No, parto da zero", role: .cancel) { backup.restorable = nil }
        } message: { snap in
            Text("Sul server c'è un backup del \(snap.exportedAt.formatted(date: .long, time: .shortened)) con \(snap.entries.count) turni e \(snap.expenses.count) spese. Vuoi ripristinarlo? Sostituisce quello che c'è sul telefono.")
        }
    }

    private func unlock() {
        Task {
            let auth = LAContext()
            // senza codice sul telefono non c'è niente con cui bloccare: si apre
            guard auth.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else { return locked = false }
            if (try? await auth.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Sblocca employyyer")) == true {
                locked = false
            }
        }
    }
}

/// Davanti a tutto finché non si sblocca con Face ID o il codice.
private struct LockView: View {
    let unlock: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "lock.fill").font(.system(size: 44)).foregroundStyle(.tint)
            Text("employyyer è bloccata").font(.headline)
            Button("Sblocca", systemImage: "faceid", action: unlock).buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.background)
    }
}

/// Campo numerico scritto a mano («12,5»): il valore si aggiorna a ogni tasto, anche col tastierino senza Invio.
struct NumberField: View {
    let title: String
    @Binding var value: Double
    var unit = ""
    /// Tastiera col meno (il tastierino decimale non ce l'ha).
    var signed = false
    @State private var text = ""

    var body: some View {
        HStack {
            Text(title)
            Spacer()
            TextField("0", text: $text)
                .keyboardType(signed ? .numbersAndPunctuation : .decimalPad)
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: 110)
            if !unit.isEmpty { Text(unit).foregroundStyle(.secondary) }
        }
        .onAppear { text = value == 0 ? "" : Logic.number(value, digits: 4) }
        .onChange(of: text) { value = Logic.parseNumber(text) ?? 0 }
        // valore cambiato da fuori (es. letto dallo scontrino): il campo lo mostra
        .onChange(of: value) { if (Logic.parseNumber(text) ?? 0) != value { text = value == 0 ? "" : Logic.number(value, digits: 4) } }
    }
}

/// «‹ dicembre 2026 ›»: sceglie il mese mostrato.
struct MonthPicker: View {
    @Binding var month: Date

    var body: some View {
        HStack {
            Button("Mese prima", systemImage: "chevron.left") { shift(-1) }
            Spacer()
            // tocco sul nome: si torna al mese di oggi
            Button(month.formatted(.dateTime.month(.wide).year()).capitalized) { month = .now }
                .font(.headline).tint(.primary)
                .accessibilityHint("Torna al mese di oggi")
            Spacer()
            Button("Mese dopo", systemImage: "chevron.right") { shift(1) }
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
    }

    private func shift(_ n: Int) {
        month = Calendar.current.date(byAdding: .month, value: n, to: month) ?? month
    }
}

extension View {
    /// Ingranaggio in alto a destra che apre le impostazioni.
    func settingsButton() -> some View { modifier(SettingsButton()) }
}

private struct SettingsButton: ViewModifier {
    @State private var open = false

    func body(content: Content) -> some View {
        content
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Impostazioni", systemImage: "gearshape") { open = true }
                }
            }
            .sheet(isPresented: $open) { SettingsView() }
    }
}
