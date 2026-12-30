import Flutter
import UIKit

/// The iOS side of "smile/share_in" (ShareIn.kt on Android), same contract:
/// "take" returns the shared files' paths once, "available" tells Dart that
/// new ones are there. The share extension (ShareExtension/) puts them into
/// the App Group's inbox and opens Smile; here they move into Smile's own
/// cache (the upload queue keeps its own copy). Never on a Frame.
enum ShareInbox {
  private static let appGroup = "group.app.smileapp.smile"
  private static var channel: FlutterMethodChannel?
  private static var observer: NSObjectProtocol?

  static func register(with messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "smile/share_in", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      if call.method == "take" { result(take()) } else { result(FlutterMethodNotImplemented) }
    }
    self.channel = channel
    if observer == nil {
      // Back from the share sheet (Smile opened by the extension, or
      // switched to by hand): tell Dart if something is waiting.
      observer = NotificationCenter.default.addObserver(
        forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
      ) { _ in
        if !waiting().isEmpty { self.channel?.invokeMethod("available", arguments: nil) }
      }
    }
  }

  private static var inbox: URL? {
    FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)?
      .appendingPathComponent("shared_in", isDirectory: true)
  }

  /// Finished files only (the extension writes under a hidden name first).
  private static func waiting() -> [URL] {
    guard let inbox = inbox,
          let files = try? FileManager.default.contentsOfDirectory(at: inbox, includingPropertiesForKeys: nil)
    else { return [] }
    return files.filter { !$0.lastPathComponent.hasPrefix(".") }
      .sorted { $0.lastPathComponent < $1.lastPathComponent }
  }

  private static func take() -> [String] {
    let files = waiting()
    if files.isEmpty { return [] }
    if AlbumSounds.isFrame() {
      files.forEach { try? FileManager.default.removeItem(at: $0) }
      return []
    }
    let fm = FileManager.default
    guard let caches = fm.urls(for: .cachesDirectory, in: .userDomainMask).first else { return [] }
    let dir = caches.appendingPathComponent("shared_in", isDirectory: true)
    try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
    // Older shares are long in the upload queue.
    let dayAgo = Date().addingTimeInterval(-24 * 3600)
    for old in (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] {
      let date = (try? old.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
      if let date = date, date < dayAgo { try? fm.removeItem(at: old) }
    }
    var paths: [String] = []
    for file in files {
      let target = dir.appendingPathComponent(file.lastPathComponent)
      try? fm.removeItem(at: target)
      do {
        try fm.moveItem(at: file, to: target)
        paths.append(target.path)
      } catch {
        try? fm.removeItem(at: file)
      }
    }
    return paths
  }
}
