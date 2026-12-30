import SwiftUI

/// „Einstellungen“: daily goal, server address + app token, and the device key / backup.
struct SettingsView: View {
    @Environment(\.sessionTimer) private var sessionTimer
    @Environment(\.syncService) private var syncService
    /// Called after "Speichern" in the Tagestraining section (the app goes back to the home tab).
    var onSave: () -> Void = {}

    var body: some View {
        NavigationStack {
            List {
                if let log = sessionTimer?.log {
                    GoalSection(log: log)
                }

                DailyTrainingSection(onSave: onSave)

                ServerSection(settings: CloudSettings.shared, sync: syncService)

                if let syncService {
                    Section {
                        NavigationLink {
                            CloudBackupSection(sync: syncService)
                                .navigationTitle("Cloud-Sicherung")
                                .navigationBarTitleDisplayMode(.inline)
                        } label: {
                            Label("Geräteschlüssel & Sicherung", systemImage: "key.icloud")
                        }
                    } footer: {
                        Text("Der Geräteschlüssel identifiziert deine Sicherung auf dem Server.")
                    }
                }
            }
            .navigationTitle("Einstellungen")
            // The number pad has no return key: let the user drag the list to hide the keyboard.
            .scrollDismissesKeyboard(.interactively)
            .toolbar { SessionTimerToolbar() }
        }
    }
}

// MARK: - Daily goal

private struct GoalSection: View {
    @Bindable var log: PracticeLog

    var body: some View {
        Section {
            Stepper(value: $log.goalMinutes, in: PracticeLog.goalRange, step: 5) {
                LabeledContent("Minuten pro Tag") {
                    Text("\(log.goalMinutes)")
                        .monospacedDigit()
                }
            }
        } header: {
            Text("Tagesziel")
        } footer: {
            Text("Im Kalender wird ein Tag grün, sobald du so viele Minuten aktiv geübt hast.")
        }
    }
}

// MARK: - Tagestraining size

private struct DailyTrainingSection: View {
    @AppStorage(DailyTraining.learningCountKey) private var learningCount = DailyTraining.defaultCount
    @AppStorage(DailyTraining.reviewAfterDaysKey) private var reviewAfterDays = DailyTraining.defaultReviewAfterDays
    @AppStorage(DailyTraining.levelsKey) private var levelsText = DailyTraining.encodeLevels(DailyTraining.allLevels)
    @FocusState private var learningFocused: Bool
    let onSave: () -> Void

    private var levels: [String] { DailyTraining.decodeLevels(levelsText) }

    var body: some View {
        Section {
            LabeledContent("Neue Wörter") {
                countField($learningCount)
            }
            Stepper(value: $reviewAfterDays, in: DailyTraining.reviewAfterDaysRange) {
                LabeledContent("Wiederholen nach Tagen") {
                    Text("\(reviewAfterDays)")
                        .monospacedDigit()
                }
            }
            LabeledContent("Niveau") {
                HStack(spacing: 8) {
                    ForEach(DailyTraining.allLevels, id: \.self) { level in
                        levelToggle(level)
                    }
                }
            }
            Button {
                save()
            } label: {
                Label("Speichern", systemImage: "checkmark.circle.fill")
            }
        } header: {
            Text("Tagestraining")
        } footer: {
            Text("Neue Wörter: wie viele noch nicht gemeisterte Wörter pro Tag dazukommen. Wiederholen nach Tagen: ein gemeistertes Wort kommt wieder ins Training, sobald mehr als so viele Tage vergangen sind, seit du es geübt hast (0 = jeden Tag, 1 = höchstens ein Tag Pause). Je mehr Wörter du gemeistert hast, desto höher solltest du diese Zahl wählen, sonst wird das Tagestraining sehr lang. Mindestens ein Niveau bleibt aktiv. Bei einer Änderung bleiben die Wörter von heute erhalten, es kommen nur Wörter dazu oder fallen weg.")
        }
        .toolbar {
            // The number pad has no return key, so offer a button above the keyboard.
            ToolbarItemGroup(placement: .keyboard) {
                // Only for this field, not for the server address / token fields.
                if learningFocused {
                    Spacer()
                    Button("Speichern") { save() }
                        .fontWeight(.semibold)
                }
            }
        }
    }

    /// Values are stored as they change; this closes the keyboard (committing the typed number) and goes home.
    private func save() {
        learningFocused = false
        Task { @MainActor in onSave() }
    }

    private func countField(_ value: Binding<Int>) -> some View {
        TextField("0", value: value, format: .number)
            .keyboardType(.numberPad)
            .multilineTextAlignment(.trailing)
            .monospacedDigit()
            .frame(width: 80)
            .focused($learningFocused)
            .onChange(of: value.wrappedValue) { _, new in
                // No negatives.
                if new < 0 { value.wrappedValue = 0 }
            }
    }

    private func levelToggle(_ level: String) -> some View {
        let isOn = levels.contains(level)
        return Button {
            var updated = levels
            if isOn {
                // Never allow an empty selection.
                guard updated.count > 1 else { return }
                updated.removeAll { $0 == level }
            } else {
                updated.append(level)
            }
            levelsText = DailyTraining.encodeLevels(updated)
        } label: {
            Label(level, systemImage: isOn ? "checkmark.square.fill" : "square")
                .labelStyle(.titleAndIcon)
                .font(.subheadline.weight(.semibold))
        }
        .buttonStyle(.bordered)
        .tint(isOn ? .accentColor : .secondary)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

// MARK: - Server

private struct StatusMessage {
    let text: String
    let isError: Bool
}

private struct ServerSection: View {
    let settings: CloudSettings
    let sync: SyncService?

    @State private var urlText = ""
    @State private var tokenText = ""
    @State private var message: StatusMessage?
    @State private var testing = false
    @State private var confirmClear = false

    var body: some View {
        Section {
            TextField("https://beispiel.workers.dev", text: $urlText)
                .keyboardType(.URL)
                .textContentType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()

            SecureField(settings.hasToken ? "App-Token (gespeichert)" : "App-Token", text: $tokenText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()

            Button {
                save()
            } label: {
                Label("Speichern", systemImage: "checkmark.circle")
            }
            .disabled(urlText.trimmingCharacters(in: .whitespaces).isEmpty)

            if settings.isConfigured {
                Button {
                    test()
                } label: {
                    HStack {
                        Label("Verbindung testen", systemImage: "antenna.radiowaves.left.and.right")
                        if testing {
                            Spacer()
                            ProgressView()
                        }
                    }
                }
                .disabled(testing || sync == nil)

                Button(role: .destructive) {
                    confirmClear = true
                } label: {
                    Label("Server-Daten entfernen", systemImage: "trash")
                }
            }

            if let message {
                Label(message.text, systemImage: message.isError ? "exclamationmark.triangle" : "checkmark.seal")
                    .font(.footnote)
                    .foregroundStyle(message.isError ? Genus.die.text : Genus.das.text)
            }
        } header: {
            Text("Server")
        } footer: {
            Text(settings.isConfigured
                 ? "Das App-Token liegt im Schlüsselbund. Leer lassen, um das gespeicherte zu behalten."
                 : "Ohne Server-Adresse und App-Token wird nichts gesichert. Die App funktioniert trotzdem offline.")
        }
        .onAppear {
            if urlText.isEmpty { urlText = settings.baseURL?.absoluteString ?? "" }
        }
        .confirmationDialog("Server-Daten entfernen?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Entfernen", role: .destructive) { clear() }
            Button("Abbrechen", role: .cancel) {}
        } message: {
            Text("Adresse und App-Token werden von diesem iPhone gelöscht. Der Geräteschlüssel und dein Fortschritt bleiben.")
        }
    }

    private func save() {
        do {
            try settings.saveBaseURL(urlText)
            if !tokenText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                try settings.saveToken(tokenText)
            }
            tokenText = ""
            urlText = settings.baseURL?.absoluteString ?? urlText
            if settings.isConfigured {
                message = StatusMessage(text: "Gespeichert.", isError: false)
                sync?.settingsChanged()
            } else {
                message = StatusMessage(text: "Adresse gespeichert. Es fehlt noch das App-Token.", isError: true)
            }
        } catch {
            message = StatusMessage(text: (error as? LocalizedError)?.errorDescription ?? "Speichern fehlgeschlagen.", isError: true)
        }
    }

    private func test() {
        guard let sync else { return }
        testing = true
        message = nil
        Task {
            let error = await sync.testConnection()
            testing = false
            if let error {
                message = StatusMessage(text: error, isError: true)
            } else {
                message = StatusMessage(text: "Verbindung in Ordnung.", isError: false)
            }
        }
    }

    private func clear() {
        do {
            try settings.clear()
            urlText = ""
            tokenText = ""
            message = StatusMessage(text: "Server-Daten entfernt.", isError: false)
        } catch {
            message = StatusMessage(text: (error as? LocalizedError)?.errorDescription ?? "Entfernen fehlgeschlagen.", isError: true)
        }
    }
}

#Preview {
    SettingsView()
        .environment(\.sessionTimer, SessionTimer())
}
