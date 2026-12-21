import AudioToolbox
import Flutter

/// Smile's own short album sounds -- the iOS side of the channel
/// "smile/sounds" (Android: AlbumSounds.kt): "send" when photos/videos have
/// been sent, "receive" when someone else's arrive in the open album. The
/// same generated files (copied from android/.../res/raw).
///
/// Played as system sounds: silent when the ring/silent switch is on (like
/// Android's silent/vibrate), at the ringer volume (Android: notification
/// volume), and they never touch the audio session of a playing video.
/// Never on a Frame.
final class AlbumSounds {
  private static var sounds: [String: SystemSoundID] = [:]

  static func register(with messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "smile/sounds", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      if call.method == "play", !isFrame(), let name = call.arguments as? String {
        play(name)
      }
      result(nil)
    }
  }

  private static func play(_ name: String) {
    guard name == "send" || name == "receive" else { return }
    if sounds[name] == nil {
      guard let url = Bundle.main.url(forResource: "smile_\(name)", withExtension: "wav") else { return }
      var id: SystemSoundID = 0
      guard AudioServicesCreateSystemSoundID(url as CFURL, &id) == kAudioServicesNoError else { return }
      sounds[name] = id
    }
    if let id = sounds[name] { AudioServicesPlaySystemSound(id) }
  }

  /// FrameMode's marker file (frame_mode.dart: getApplicationSupportDirectory).
  static func isFrame() -> Bool {
    guard let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
      return false
    }
    return FileManager.default.fileExists(atPath: dir.appendingPathComponent("frame_mode").path)
  }
}
