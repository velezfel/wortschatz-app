import Testing
import XCUIAutomation

/// Smoke test: the app launches and shows its four tabs.
@MainActor
struct WortschatzUITests {
    @Test func launchesWithAllTabs() {
        let app = XCUIApplication()
        app.launch()

        for tab in ["Lernen", "Kalender", "Statistik", "Einstellungen"] {
            #expect(app.tabBars.buttons[tab].waitForExistence(timeout: 10), "Missing tab \(tab)")
        }
    }
}
