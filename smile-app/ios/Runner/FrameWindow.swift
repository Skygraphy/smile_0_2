import AVFoundation
import Flutter
import UIKit

/// The iOS side of the Frame's channels (MainActivity.kt / FrameChime.kt on
/// Android), same contract. Frame code itself stays in lib/frame.
///
/// smile/frame_window:
/// - "setFrameMode" (bool): the screen stays on while Smile is a Frame.
///   iOS has no "show over the lock screen" or "start after reboot": the
///   Frame's iPhone/iPad needs Auto-Lock "Never" and Guided Access.
/// - "setDim" (bool): Nachtruhe -- the display as dark as it goes, back to
///   the brightness from before afterwards.
/// - "setOrientation" (sensor | portrait | landscape | system).
/// - "uptimeMs": time since the device was switched on.
/// - "toJpeg" (PNG bytes) -> JPEG bytes (the live look, every 1.5 s).
/// - "videoFrame" {path, ms, width} -> JPEG of a video's picture at ms.
///
/// smile/frame_chime "play": the chime for new photos, only on a Frame.
/// Plays like the Frame's videos (media volume, also with the silent switch
/// on) and mixes with a playing video instead of stopping it.
enum FrameWindow {
  private static let savedBrightnessKey = "smile_frame_brightness_before_dim"
  private static var chimePlayer: AVAudioPlayer?

  static func register(with messenger: FlutterBinaryMessenger) {
    FlutterMethodChannel(name: "smile/frame_window", binaryMessenger: messenger).setMethodCallHandler { call, result in
      switch call.method {
      case "setFrameMode":
        UIApplication.shared.isIdleTimerDisabled = (call.arguments as? Bool) == true
        result(nil)
      case "setDim":
        setDim((call.arguments as? Bool) == true)
        result(nil)
      case "setOrientation":
        SmileScreen.setOrientation(call.arguments as? String)
        result(nil)
      case "uptimeMs":
        result(uptimeMs())
      case "toJpeg":
        guard let png = call.arguments as? FlutterStandardTypedData else { return result(nil) }
        DispatchQueue.global(qos: .userInitiated).async {
          let jpeg = UIImage(data: png.data)?.jpegData(compressionQuality: 0.75)
          DispatchQueue.main.async { result(jpeg.map { FlutterStandardTypedData(bytes: $0) }) }
        }
      case "videoFrame":
        let args = call.arguments as? [String: Any]
        let path = args?["path"] as? String
        let ms = (args?["ms"] as? NSNumber)?.int64Value ?? 0
        let width = (args?["width"] as? NSNumber)?.intValue ?? 640
        DispatchQueue.global(qos: .userInitiated).async {
          let jpeg = videoFrame(path: path, ms: ms, width: width)
          DispatchQueue.main.async { result(jpeg.map { FlutterStandardTypedData(bytes: $0) }) }
        }
      default:
        result(nil)
      }
    }

    FlutterMethodChannel(name: "smile/frame_chime", binaryMessenger: messenger).setMethodCallHandler { call, result in
      if call.method == "play", AlbumSounds.isFrame() { playChime() }
      result(nil)
    }
  }

  private static func setDim(_ dim: Bool) {
    let defaults = UserDefaults.standard
    if dim {
      // Remember the brightness from before only once (a second "dim" must
      // not remember the dark one), kept across a restart of the app.
      if defaults.object(forKey: savedBrightnessKey) == nil {
        defaults.set(Double(UIScreen.main.brightness), forKey: savedBrightnessKey)
      }
      UIScreen.main.brightness = 0.01
    } else if defaults.object(forKey: savedBrightnessKey) != nil {
      UIScreen.main.brightness = CGFloat(defaults.double(forKey: savedBrightnessKey))
      defaults.removeObject(forKey: savedBrightnessKey)
    }
  }

  /// Since the device was switched on (like Android's elapsedRealtime).
  private static func uptimeMs() -> Int64 {
    var boot = timeval()
    var size = MemoryLayout<timeval>.size
    var mib: [Int32] = [CTL_KERN, KERN_BOOTTIME]
    guard sysctl(&mib, 2, &boot, &size, nil, 0) == 0 else {
      return Int64(ProcessInfo.processInfo.systemUptime * 1000)
    }
    let bootMs = Int64(boot.tv_sec) * 1000 + Int64(boot.tv_usec) / 1000
    return Int64(Date().timeIntervalSince1970 * 1000) - bootMs
  }

  private static func videoFrame(path: String?, ms: Int64, width: Int) -> Data? {
    guard let path = path, FileManager.default.fileExists(atPath: path) else { return nil }
    let generator = AVAssetImageGenerator(asset: AVURLAsset(url: URL(fileURLWithPath: path)))
    generator.appliesPreferredTrackTransform = true
    generator.maximumSize = CGSize(width: width, height: width)
    let time = CMTime(value: ms, timescale: 1000)
    guard let image = try? generator.copyCGImage(at: time, actualTime: nil) else { return nil }
    return UIImage(cgImage: image).jpegData(compressionQuality: 0.8)
  }

  private static func playChime() {
    guard let url = Bundle.main.url(forResource: "frame_new", withExtension: "wav") else { return }
    try? AVAudioSession.sharedInstance().setCategory(.playback, options: [.mixWithOthers])
    try? AVAudioSession.sharedInstance().setActive(true)
    chimePlayer = try? AVAudioPlayer(contentsOf: url)
    chimePlayer?.play()
  }
}
