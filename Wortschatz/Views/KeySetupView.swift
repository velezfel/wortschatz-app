import SwiftUI
import UIKit

/// First-run screen (no key in the Keychain): create a new key or enter an existing one.
/// Nothing is synced until the user chooses.
struct KeySetupView: View {
    let sync: SyncService

    @Environment(\.dismiss) private var dismiss
    @State private var createdKey: String?
    @State private var showEntry = false
    @State private var errorText: String?
    @State private var copied = false

    var body: some View {
        NavigationStack {
            Group {
                if let createdKey {
                    generatedContent(createdKey)
                } else {
                    choiceContent
                }
            }
            .navigationTitle("Sicherung")
            .navigationBarTitleDisplayMode(.inline)
        }
        // The generated key is shown once: don't let a swipe close the screen.
        .interactiveDismissDisabled(true)
    }

    private var choiceContent: some View {
        List {
            Section {
                Button {
                    createKey()
                } label: {
                    Label("Neuen Schlüssel erzeugen", systemImage: "key.fill")
                }
                Button {
                    showEntry = true
                } label: {
                    Label("Vorhandenen Schlüssel eingeben", systemImage: "key.horizontal")
                }
            } footer: {
                Text("Mit einem Schlüssel wird dein Fortschritt in der Cloud gesichert und lässt sich auf einem neuen iPhone wiederherstellen.")
            }
            if let errorText {
                Label(errorText, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.secondary)
            }
            Section {
                Button("Jetzt nicht") { dismiss() }
            } footer: {
                Text("Die App funktioniert auch ohne Schlüssel offline. Die Sicherung lässt sich später in der Statistik einrichten.")
            }
        }
        .sheet(isPresented: $showEntry) {
            KeyEntryView(apply: { key in await sync.replaceKey(key) }, onSuccess: { dismiss() })
        }
    }

    private func generatedContent(_ key: String) -> some View {
        List {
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
            } header: {
                Text("Dein Wiederherstellungsschlüssel")
            } footer: {
                Text("Ohne diesen Schlüssel ist die Sicherung nicht wiederherstellbar")
                    .fontWeight(.semibold)
            }
            Section {
                Button("Fertig") { dismiss() }
            }
        }
    }

    private func createKey() {
        errorText = nil
        do {
            createdKey = try sync.createNewKey()
        } catch {
            errorText = (error as? LocalizedError)?.errorDescription ?? "Der Schlüssel konnte nicht gespeichert werden."
        }
    }
}
