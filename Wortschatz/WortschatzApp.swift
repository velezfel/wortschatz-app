import SwiftData
import SwiftUI

@main
struct WortschatzApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
        .modelContainer(for: Word.self)
    }
}
