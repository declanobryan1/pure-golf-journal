import UIKit
import WebKit
import Capacitor

@UIApplicationMain
class AppDelegate: UIResponder, UIApplicationDelegate {

    var window: UIWindow?

    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        // Paint UIWindow + root view + every container view cream so the keyboard's
        // rounded corners blend into Pure's theme. iOS's default systemBackground
        // is dark on light themes / black at startup, which shows through the corners
        // and around the keyboard during open animation. Painting cream means cream
        // is what shows in those gaps.
        // Under the UIScene lifecycle (iOS 27 requires it) AppDelegate.window is nil and
        // SceneDelegate owns the window; it calls PureWindow.paint itself. This legacy
        // path only runs if the app is ever launched without a scene manifest.
        if let window = self.window { PureWindow.schedulePaint(window) }
        return true
    }

    func applicationWillResignActive(_ application: UIApplication) {
        // Sent when the application is about to move from active to inactive state. This can occur for certain types of temporary interruptions (such as an incoming phone call or SMS message) or when the user quits the application and it begins the transition to the background state.
        // Use this method to pause ongoing tasks, disable timers, and invalidate graphics rendering callbacks. Games should use this method to pause the game.
    }

    func applicationDidEnterBackground(_ application: UIApplication) {
        // Use this method to release shared resources, save user data, invalidate timers, and store enough application state information to restore your application to its current state in case it is terminated later.
        // If your application supports background execution, this method is called instead of applicationWillTerminate: when the user quits.
    }

    func applicationWillEnterForeground(_ application: UIApplication) {
        // Called as part of the transition from the background to the active state; here you can undo many of the changes made on entering the background.
    }

    func applicationDidBecomeActive(_ application: UIApplication) {
        // Force the WKWebView's compositor to repaint on resume. iOS suspends the
        // GPU/Metal context when the app backgrounds; on resume the WebView's
        // UIView backgroundColor (cream, set in didFinishLaunching) shows through
        // until the WebKit content layer is asked to redraw. Without this, users
        // see a blank cream screen with invisible-but-clickable React content.
        // Legacy (non-scene) path only; SceneDelegate.sceneDidBecomeActive does this under scenes.
        if let window = self.window { PureWindow.repaintWebView(in: window) }
    }

    func applicationWillTerminate(_ application: UIApplication) {
        // Called when the application is about to terminate. Save data if appropriate. See also applicationDidEnterBackground:.
    }

    func application(_ app: UIApplication, open url: URL, options: [UIApplication.OpenURLOptionsKey: Any] = [:]) -> Bool {
        // Called when the app was launched with a url. Feel free to add additional processing here,
        // but if you want the App API to support tracking app url opens, make sure to keep this call
        return ApplicationDelegateProxy.shared.application(app, open: url, options: options)
    }

    func application(_ application: UIApplication, continue userActivity: NSUserActivity, restorationHandler: @escaping ([UIUserActivityRestoring]?) -> Void) -> Bool {
        // Called when the app was launched with an activity, including Universal Links.
        // Feel free to add additional processing here, but if you want the App API to support
        // tracking app url opens, make sure to keep this call
        return ApplicationDelegateProxy.shared.application(application, continue: userActivity, restorationHandler: restorationHandler)
    }

    // MARK: - Push notifications
    // Capacitor's @capacitor/push-notifications plugin listens on these NotificationCenter
    // names. Without forwarding the AppDelegate APNs callbacks, the plugin never sees the
    // token and the JS-side "registration" event never fires (silent failure).
    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        NotificationCenter.default.post(name: .capacitorDidRegisterForRemoteNotifications, object: deviceToken)
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        NotificationCenter.default.post(name: .capacitorDidFailToRegisterForRemoteNotifications, object: error)
    }

}

// MARK: - Shared window painting (used by both lifecycles)
enum PureWindow {
    static let cream = UIColor(red: 0xFA/255.0, green: 0xF7/255.0, blue: 0xF2/255.0, alpha: 1.0)

    /// Paint the window + container views cream so the keyboard's rounded corners blend
    /// into Pure's theme. Deliberately SKIPS the WKWebView itself: painting its UIView
    /// caused a blank-cream-on-resume bug (the WebView's own color showed through while
    /// the WebKit content layer was stale post-suspend). The HTML body is already cream.
    static func paint(_ window: UIWindow) {
        window.backgroundColor = cream
        window.rootViewController?.view.backgroundColor = cream
        func paintTree(_ v: UIView) {
            if v is WKWebView { return }
            v.backgroundColor = cream
            v.subviews.forEach(paintTree)
        }
        if let root = window.rootViewController?.view { paintTree(root) }
    }

    /// The view hierarchy isn't fully built at first call, so paint now and again shortly after.
    static func schedulePaint(_ window: UIWindow) {
        paint(window)
        DispatchQueue.main.async { paint(window) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { paint(window) }
    }

    /// Force the WKWebView's compositor to repaint on resume. iOS suspends the GPU context
    /// when backgrounded; without this the user can see a blank cream screen with
    /// invisible-but-clickable content until WebKit is asked to redraw.
    static func repaintWebView(in window: UIWindow) {
        guard let root = window.rootViewController?.view else { return }
        func findWebView(_ v: UIView) -> WKWebView? {
            if let wv = v as? WKWebView { return wv }
            for sub in v.subviews { if let found = findWebView(sub) { return found } }
            return nil
        }
        guard let webView = findWebView(root) else { return }
        webView.setNeedsDisplay()
        // Reading offsetHeight forces a layout flush, which iOS treats as a dirty rect.
        webView.evaluateJavaScript("document.body.offsetHeight", completionHandler: nil)
    }
}

// MARK: - UIScene lifecycle
// iOS 27 terminates apps that have not adopted the UIScene lifecycle (UIKit traps in
// _UIApplicationEvaluateRuntimeIssueForNoSceneLifecycleAdoption). The storyboard named in
// UISceneStoryboardFile builds the window and CAPBridgeViewController for us, so this
// delegate must NOT create a window of its own (doing so instantiates the bridge twice).
// Under scenes, URL opens and universal links are delivered here instead of AppDelegate,
// so they are forwarded to Capacitor's proxy to keep @capacitor/app's appUrlOpen (OAuth
// deep-link return) and Universal Links working.
class SceneDelegate: UIResponder, UIWindowSceneDelegate {

    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }
        if window == nil { window = windowScene.windows.first }
        if let window = window { PureWindow.schedulePaint(window) }

        // Cold launch via custom URL scheme or Universal Link: the app delegate's
        // open/continue methods are not called for scene-based apps, so forward here.
        for context in connectionOptions.urlContexts {
            _ = ApplicationDelegateProxy.shared.application(UIApplication.shared, open: context.url, options: [:])
        }
        for activity in connectionOptions.userActivities {
            _ = ApplicationDelegateProxy.shared.application(UIApplication.shared, continue: activity, restorationHandler: { _ in })
        }
    }

    func sceneDidBecomeActive(_ scene: UIScene) {
        if let window = window { PureWindow.repaintWebView(in: window) }
    }

    func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
        for context in URLContexts {
            _ = ApplicationDelegateProxy.shared.application(UIApplication.shared, open: context.url, options: [:])
        }
    }

    func scene(_ scene: UIScene, continue userActivity: NSUserActivity) {
        _ = ApplicationDelegateProxy.shared.application(UIApplication.shared, continue: userActivity, restorationHandler: { _ in })
    }
}
