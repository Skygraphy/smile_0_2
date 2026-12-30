import Flutter
import UIKit
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  private var launchFinished = false

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    self.launchOptions = launchOptions
    // 2026-12-21: the app itself receives "notification while open" and
    // hands it to both plugins (firebase_messaging + flutter_local_notifications).
    // Otherwise firebase_messaging took that role alone and answered "show
    // nothing" for Smile's own banner -- no banner while the app was open.
    UNUserNotificationCenter.current().delegate = self
    // Upload queue in the background (UploadQueueBackground.swift): iOS
    // wants the task handler registered before launch ends.
    UploadQueueBackground.registerTask()
    let result = super.application(application, didFinishLaunchingWithOptions: launchOptions)
    launchFinished = true
    return result
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    deliverLaunchToFirebaseMessaging(engineBridge.pluginRegistry)
    // Smile's own native channels (the iOS side of what Kotlin does on Android).
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "SmileNative") {
      VideoCompressor.register(with: registrar.messenger())
      AlbumSounds.register(with: registrar.messenger())
      UploadQueueBackground.register(with: registrar.messenger())
      SmileScreen.register(with: registrar.messenger())
      FrameWindow.register(with: registrar.messenger())
      ShareInbox.register(with: registrar.messenger())
    }
  }

  // The slideshow's own turning (SmileScreen.swift): iOS takes what both
  // the app and Flutter's screen allow.
  override func application(
    _ application: UIApplication,
    supportedInterfaceOrientationsFor window: UIWindow?
  ) -> UIInterfaceOrientationMask {
    SmileScreen.mask
  }

  // 2026-12-19: with the scene-based start the plugins are registered only
  // after launch, so firebase_messaging misses "did finish launching". Its
  // getInitialMessage() then never returns and main() never reaches runApp
  // (white screen). Hand the plugin that one event, as the classic start
  // would have. Only if launch is already over -- otherwise it gets the real one.
  private func deliverLaunchToFirebaseMessaging(_ registry: FlutterPluginRegistry) {
    guard launchFinished,
          let plugin = registry.valuePublished(byPlugin: "FLTFirebaseMessagingPlugin") as? NSObject
    else { return }
    let selector = NSSelectorFromString("application_onDidFinishLaunchingNotification:")
    guard plugin.responds(to: selector) else { return }
    var userInfo: [AnyHashable: Any] = [:]
    for (key, value) in launchOptions ?? [:] { userInfo[key.rawValue] = value }
    let notification = NSNotification(
      name: UIApplication.didFinishLaunchingNotification,
      object: UIApplication.shared,
      userInfo: userInfo)
    plugin.perform(selector, with: notification)
  }
}
