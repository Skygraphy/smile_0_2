import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  private var launchFinished = false

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    self.launchOptions = launchOptions
    let result = super.application(application, didFinishLaunchingWithOptions: launchOptions)
    launchFinished = true
    return result
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    deliverLaunchToFirebaseMessaging(engineBridge.pluginRegistry)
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
