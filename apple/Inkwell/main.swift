// Inkwell for iOS: the app. It has no network code at all: nothing is sent
// anywhere, and it never checks for updates. It writes no logs.

import UIKit

final class AppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?
    private var cover: UIView?
    private let home = HomeViewController()

    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        // Copies handed to other apps last time are cleared.
        Media.clearShared()
        let window = UIWindow(frame: UIScreen.main.bounds)
        let nav = UINavigationController(rootViewController: home)
        window.rootViewController = nav
        window.makeKeyAndVisible()
        self.window = window
        if let u = launchOptions?[.url] as? URL { DispatchQueue.main.async { self.open(u) } }
        return true
    }

    /// A comic or picture from another app ("Open in Inkwell", the Files app).
    func application(_ app: UIApplication, open url: URL, options: [UIApplication.OpenURLOptionsKey: Any] = [:]) -> Bool {
        guard url.isFileURL else { return false }
        open(url)
        return true
    }

    private func open(_ url: URL) {
        let top = window?.rootViewController
        if let shown = top?.presentedViewController {
            shown.dismiss(animated: false) { self.home.open(url) }
        } else {
            home.open(url)
        }
    }

    /// Covered before iOS takes its picture for the app switcher, unless
    /// that's turned off.
    func applicationWillResignActive(_ application: UIApplication) {
        guard Library.shared.hidden, cover == nil, let w = window else { return }
        let c = UIView(frame: w.bounds)
        c.backgroundColor = .systemBackground
        c.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        w.addSubview(c)
        cover = c
    }

    func applicationDidBecomeActive(_ application: UIApplication) {
        cover?.removeFromSuperview()
        cover = nil
    }
}

UIApplicationMain(CommandLine.argc, CommandLine.unsafeArgv, nil, NSStringFromClass(AppDelegate.self))
