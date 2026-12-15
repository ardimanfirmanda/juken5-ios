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

        let tabAppearance = UITabBarAppearance()
        tabAppearance.configureWithOpaqueBackground()
        tabAppearance.backgroundColor = UIColor(red: 0.045, green: 0.065, blue: 0.098, alpha: 1.0)
        UITabBar.appearance().standardAppearance = tabAppearance
        UITabBar.appearance().scrollEdgeAppearance = tabAppearance
    }

    var body: some Scene {
        WindowGroup {
            MainRootTabView()
                .environmentObject(store)
                .preferredColorScheme(.dark)
        }
    }
}

struct MainRootTabView: View {
    @State private var selectedTab: Int = 0

    var body: some View {
        TabView(selection: $selectedTab) {
            ShortcutCockpitView(onSwitchToProTuning: { selectedTab = 1 })
                .tabItem {
                    Label("Shortcut", systemImage: "bolt.shield.fill")
                }
                .tag(0)

            HomeMenuView(onSwitchToShortcut: { selectedTab = 0 })
                .tabItem {
                    Label("Pro Tuning", systemImage: "slider.horizontal.3")
                }
                .tag(1)
        }
        .tint(JukenTheme.amber)
    }
}
