import Flutter
import UIKit

/// The iOS side of "smile/screen" and "smile/screen_capture" (MainActivity.kt
/// on Android), same contract:
///
/// - smile/screen "keepOn" (bool): the app's own slideshow keeps the screen
///   on while it plays. Never on a Frame.
/// - smile/screen "orientation" ("sensor" | "portrait" | "landscape" |
///   "system"): the slideshow's own turning. "system" gives the rest of the
///   app back its normal turning. Unlike Android, iOS's own rotation lock
///   (Control Center) always wins -- an app can't turn past it.
/// - smile/screen_capture "captured" (to Dart): someone took a screenshot in
///   Smile (ScreenReport offers "Melden"). Never on a Frame.
enum SmileScreen {
  private static var captureChannel: FlutterMethodChannel?
  private static var observer: NSObjectProtocol?

  /// Which way the app may turn (AppDelegate asks). All by default: then
  /// Info.plist and Flutter decide, as before.
  static private(set) var mask: UIInterfaceOrientationMask = .all

  static func register(with messenger: FlutterBinaryMessenger) {
    FlutterMethodChannel(name: "smile/screen", binaryMessenger: messenger).setMethodCallHandler { call, result in
      switch call.method {
      case "keepOn":
        if !AlbumSounds.isFrame() {
          UIApplication.shared.isIdleTimerDisabled = (call.arguments as? Bool) == true
        }
      case "orientation":
        setOrientation(call.arguments as? String)
      default:
        break
      }
      result(nil)
    }

    captureChannel = FlutterMethodChannel(name: "smile/screen_capture", binaryMessenger: messenger)
    if observer == nil {
      observer = NotificationCenter.default.addObserver(
        forName: UIApplication.userDidTakeScreenshotNotification, object: nil, queue: .main
      ) { _ in
        guard !AlbumSounds.isFrame(), UIApplication.shared.applicationState == .active else { return }
        captureChannel?.invokeMethod("captured", arguments: nil)
      }
    }
  }

  static func setOrientation(_ mode: String?) {
    let wanted: UIInterfaceOrientationMask
    switch mode {
    case "portrait": wanted = .portrait
    case "landscape": wanted = .landscape
    default: wanted = .all  // "sensor" and "system": as Info.plist allows
    }
    guard wanted != mask else { return }
    mask = wanted
    for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
      if #available(iOS 16.0, *) {
        for window in scene.windows {
          window.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
        }
        if wanted != .all {
          scene.requestGeometryUpdate(.iOS(interfaceOrientations: wanted)) { _ in }
        }
      } else {
        UIViewController.attemptRotationToDeviceOrientation()
      }
    }
  }
}
