import SwiftUI
import UIKit

@main
struct Juken5App: App {
    @StateObject private var store = JukenStore()
    @Environment(\.scenePhase) private var scenePhase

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
                .onChange(of: scenePhase) { phase in
                    if phase == .background { store.appDidEnterBackground() }
                    if phase == .active { store.appDidBecomeActive() }
                }
        }
    }
}

struct MainRootTabView: View {
    @EnvironmentObject private var store: JukenStore
    @State private var selectedTab: Int = 0
    @State private var pinInput: String = ""

    var body: some View {
        TabView(selection: $selectedTab) {
            ShortcutCockpitView()
                .tabItem {
                    Label("Shortcut", systemImage: "bolt.shield.fill")
                }
                .tag(0)

            AutoTuneView()
                .tabItem {
                    Label("Auto Tune", systemImage: "wand.and.stars")
                }
                .tag(1)

            CompanionGifView()
                .tabItem {
                    Label("Emoticon", systemImage: "face.smiling.fill")
                }
                .tag(2)

            HomeMenuView()
                .tabItem {
                    Label("Pro Tuning", systemImage: "slider.horizontal.3")
                }
                .tag(3)
        }
        .tint(JukenTheme.amber)
        // Dialog PIN otorisasi tulis ECU (Firmware ESP32-S3 v5)
        .alert("PIN Tulis ECU", isPresented: Binding(
            get: { store.pinPromptVisible },
            // Tombol Batal/Otorisasi yang menutup dialog; setter sengaja no-op agar urutan
            // dismiss SwiftUI tidak membatalkan PIN yang baru diketik.
            set: { _ in }
        )) {
            SecureField("6 digit PIN", text: $pinInput)
                .keyboardType(.numberPad)
                .textContentType(.oneTimeCode)
            Button("Batal", role: .cancel) {
                pinInput = ""
                store.cancelPinPrompt()
            }
            Button("Otorisasi") {
                let pin = pinInput
                pinInput = ""
                store.submitPinPrompt(pin)
            }
        } message: {
            Text(store.pinPromptMessage)
        }
    }
}
