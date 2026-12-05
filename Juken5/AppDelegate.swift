import UIKit

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        let window = UIWindow(frame: UIScreen.main.bounds)
        window.backgroundColor = .jukenBackground
        window.rootViewController = WebViewController()
        window.makeKeyAndVisible()
        self.window = window
        // Layar tetap menyala selama aplikasi dibuka (dipakai saat motor jalan / merekam).
        application.isIdleTimerDisabled = true
        return true
    }
}

extension UIColor {
    static let jukenBackground = UIColor(red: 0x0b / 255.0, green: 0x0e / 255.0, blue: 0x13 / 255.0, alpha: 1)
}
