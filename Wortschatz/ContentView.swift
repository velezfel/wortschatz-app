import SwiftData
import SwiftUI

struct ContentView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @State private var importError: String?
    @State private var syncService: SyncService?
    @State private var showKeySetup = false
    @State private var sessionTimer = SessionTimer()
    @State private var selectedTab = AppTab.lernen

    private enum AppTab: Hashable {
        case lernen, kalender, statistik, einstellungen
    }

    var body: some View {
        TabView(selection: $selectedTab) {
            Tab("Lernen", systemImage: "rectangle.on.rectangle.angled", value: AppTab.lernen) {
                HomeView()
            }
            Tab("Kalender", systemImage: "calendar", value: AppTab.kalender) {
                PracticeCalendarView()
            }
            Tab("Statistik", systemImage: "chart.bar.fill", value: AppTab.statistik) {
                StatsView()
            }
            Tab("Einstellungen", systemImage: "gearshape", value: AppTab.einstellungen) {
                // "Speichern" in the settings goes back to the home tab.
                SettingsView(onSave: { selectedTab = .lernen })
            }
        }
        .environment(\.sessionTimer, sessionTimer)
        .environment(\.syncService, syncService)
        .onAppear {
            // onChange doesn't fire for the initial phase, so start here.
            sessionTimer.setAppActive(scenePhase == .active)
        }
        .task {
            do {
                try WordImporter.importIfNeeded(into: modelContext)
            } catch {
                importError = error.localizedDescription
            }
            // Cloud backup starts only after the import, so restored progress finds its words.
            if syncService == nil, SyncService.isEnabledInThisProcess {
                let service = SyncService(context: modelContext)
                syncService = service
                service.start()
                // No key yet: ask the user once the server is set up; nothing is synced until they choose.
                showKeySetup = !service.hasKey && CloudSettings.shared.isConfigured
            }
        }
        .onChange(of: scenePhase) { _, phase in
            // Practice time counts only while the app is active (and a study screen is open).
            sessionTimer.setAppActive(phase == .active)
            switch phase {
            case .active: syncService?.trigger()
            case .background: syncService?.syncInBackground()
            default: break
            }
        }
        .fullScreenCover(isPresented: $showKeySetup) {
            if let syncService {
                KeySetupView(sync: syncService)
            }
        }
        .alert("Import fehlgeschlagen",
               isPresented: Binding(get: { importError != nil }, set: { if !$0 { importError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(importError ?? "")
        }
    }
}

#Preview {
    ContentView()
        .modelContainer(for: Word.self, inMemory: true)
}
