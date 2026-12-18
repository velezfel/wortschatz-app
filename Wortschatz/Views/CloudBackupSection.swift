import SwiftUI
import UIKit

/// "Cloud-Sicherung" screen, opened from Einstellungen.
struct CloudBackupSection: View {
    let sync: SyncService

    /// The key is read from the Keychain once, when the button is tapped, and kept here.
    /// Reading it on every redraw made it vanish if one read failed.
    @State private var shownKey: ShownKey?
    @State private var showKeyEntry = false
    @State private var showSetup = false
    @State private var confirmChange = false
    @State private var confirmDelete = false

    /// Always German, whatever the phone's region.
    private static let dateStyle = Date.FormatStyle(date: .abbreviated, time: .shortened)
        .locale(Locale(identifier: "de_DE"))

    private var backupSection: some View {
        Section {
            if sync.hasKey {
                HStack {
                    Text(lastBackupText)
                    Spacer()
                    if sync.isSyncing { ProgressView() }
                }
                if let error = sync.lastError {
                    Label(error, systemImage: "exclamationmark.icloud")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Button {
                    Task { await sync.sync() }
                } label: {
                    Label("Jetzt sichern", systemImage: "icloud.and.arrow.up")
                }
                .disabled(sync.isSyncing)
                Button {
                    shownKey = ShownKey(value: sync.recoveryKey())
                } label: {
                    Label("Wiederherstellungsschlüssel", systemImage: "key")
                }
                Button {
                    confirmChange = true
                } label: {
                    Label("Schlüssel ändern", systemImage: "key.horizontal")
                }
                Button(role: .destructive) {
                    confirmDelete = true
                } label: {
                    Label("Fortschritt in der Cloud löschen", systemImage: "trash")
                }
            } else {
                Button {
                    showSetup = true
                } label: {
                    Label("Sicherung einrichten", systemImage: "icloud.and.arrow.up")
                }
            }
        } header: {
            Text("Cloud-Sicherung")
        } footer: {
            if sync.hasKey {
                Text("Dein Fortschritt wird automatisch gesichert. Mit dem Wiederherstellungsschlüssel holst du ihn auf ein neues iPhone zurück.")
            } else {
                Text("Ohne Schlüssel wird nichts gesichert. Die App funktioniert trotzdem offline.")
            }
        }
    }

    /// The List owns the sheets and dialogs. Attached to the Section they were dismissed whenever
    /// the row was rebuilt (e.g. when the sync state changed).
    var body: some View {
        List { backupSection }
        .sheet(item: $shownKey) { shown in
            RecoveryKeyView(key: shown.value)
        }
        .sheet(isPresented: $showKeyEntry) {
            KeyEntryView { key in await sync.replaceKey(key) }
        }
        .sheet(isPresented: $showSetup) {
            KeySetupView(sync: sync)
        }
        .confirmationDialog("Schlüssel ändern?", isPresented: $confirmChange, titleVisibility: .visible) {
            Button("Weiter", role: .destructive) { showKeyEntry = true }
            Button("Abbrechen", role: .cancel) {}
        } message: {
            Text("Der aktuelle Schlüssel wird ersetzt. Ohne ihn ist die bisherige Sicherung nicht wiederherstellbar. Notiere ihn vorher über „Wiederherstellungsschlüssel“.")
        }
        .confirmationDialog("Fortschritt in der Cloud löschen?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Löschen", role: .destructive) {
                Task { await sync.deleteCloudData() }
            }
            Button("Abbrechen", role: .cancel) {}
        } message: {
            Text("Alle gesicherten Daten werden vom Server gelöscht. Der Fortschritt auf diesem iPhone bleibt erhalten, neue Antworten werden wieder gesichert.")
        }
    }

    private var lastBackupText: String {
        if let date = sync.lastBackup {
            "Letzte Sicherung: \(date.formatted(Self.dateStyle))"
        } else {
            "Letzte Sicherung: noch keine"
        }
    }
}

/// A key read from the Keychain, to present in a sheet. nil value = it could not be read.
private struct ShownKey: Identifiable {
    let id = UUID()
    let value: String?
}

/// Shows the recovery key with a copy button.
private struct RecoveryKeyView: View {
    let key: String?

    @Environment(\.dismiss) private var dismiss
    @State private var copied = false

    var body: some View {
        NavigationStack {
            List {
                if let key {
                    Section {
                        Text(key)
                            .font(.system(.body, design: .monospaced))
                            .textSelection(.enabled)
                        Button {
                            UIPasteboard.general.string = key
                            copied = true
                        } label: {
                            Label(copied ? "Kopiert" : "Kopieren",
                                  systemImage: copied ? "checkmark" : "doc.on.doc")
                        }
                    } footer: {
                        Text("Mit diesem Schlüssel stellst du deinen Fortschritt auf einem anderen Gerät wieder her. Bewahre ihn sicher auf und teile ihn mit niemandem.")
                    }
                } else {
                    Label("Der Schlüssel ist nicht verfügbar.", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Wiederherstellungsschlüssel")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") { dismiss() }
                }
            }
        }
    }
}

/// Enter a recovery key from another device. Replaces the current key and restores that backup.
struct KeyEntryView: View {
    let apply: (String) async -> SyncOutcome
    /// Called after the key was accepted, saved and the backup restored.
    var onSuccess: () -> Void = {}

    @Environment(\.dismiss) private var dismiss
    @State private var input = ""
    @State private var working = false
    @State private var errorText: String?

    private var trimmed: String { input.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField("Schlüssel", text: $input, axis: .vertical)
                        .font(.system(.body, design: .monospaced))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } footer: {
                    Text("Der Schlüssel hat 43–128 Zeichen (A–Z, a–z, 0–9, - und _). Die gesicherten Daten ersetzen den Fortschritt auf diesem iPhone; Wörter, die nur hier geübt wurden, kommen dazu.")
                }
                if let errorText {
                    Label(errorText, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Schlüssel eingeben")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if working {
                        ProgressView()
                    } else {
                        Button("Übernehmen") { submit() }
                            .disabled(!DeviceKey.isValid(trimmed))
                    }
                }
            }
        }
    }

    private func submit() {
        working = true
        errorText = nil
        Task {
            let outcome = await apply(trimmed)
            working = false
            switch outcome {
            case .success, .skipped:
                onSuccess()
                dismiss()
            case .failed(let message):
                errorText = message
            case .noKey:
                break
            }
        }
    }
}
