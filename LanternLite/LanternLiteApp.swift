import SwiftUI
import UIKit

@main
struct LanternLiteApp: App {
    init() {
        // Screenshot loop (`-lantern.uitest 1`): XCUITest only synthesizes events while the app is
        // idle; UIKit's press/transition animations plus the ambient TimelineViews would starve it.
        if lanternUITestMode { UIView.setAnimationsEnabled(false) }
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}
