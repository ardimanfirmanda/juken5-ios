import SwiftUI
import UIKit

@main
struct Juken5App: App {
    @StateObject private var store = JukenStore()

    init() {
        UIApplication.shared.isIdleTimerDisabled = true
        let navAppearance = UINavigationBarAppearance()
        navAppearance.configureWithOpaqueBackground()
        navAppearance.backgroundColor = UIColor(red: 0.04, green: 0.06, blue: 0.09, alpha: 1.0)
        navAppearance.titleTextAttributes = [.foregroundColor: UIColor.white]
        navAppearance.largeTitleTextAttributes = [.foregroundColor: UIColor.white]
        UINavigationBar.appearance().standardAppearance = navAppearance
        UINavigationBar.appearance().scrollEdgeAppearance = navAppearance
        UINavigationBar.appearance().compactAppearance = navAppearance
    }

    var body: some Scene {
        WindowGroup {
            HomeMenuView()
                .environmentObject(store)
                .preferredColorScheme(.dark)
        }
    }
}
