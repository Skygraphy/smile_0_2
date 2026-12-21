import AVFoundation
import CoreImage
import Flutter

/// Shrinks a video on the phone before it is uploaded -- the iOS side of
/// the channel "smile/video_compress" (Android: VideoCompressor.kt, same
/// methods and answers; media_shrink.dart is unchanged).
///
/// compress {input, output, shortSide, bitrate, audioBitrate}
///   -> {path, width, height, durationMs}; while it runs, "progress" (0-100)
///   is sent back. H.264 + AAC, the shorter edge at most shortSide (never
///   scaled up), HDR tone-mapped to SDR (BT.709), upright pixels.
/// takenAt {input} -> "yyyyMMdd'T'HHmmss.SSS'Z'" or nil.
final class VideoCompressor: NSObject {
  private let channel: FlutterMethodChannel
  private let queue = DispatchQueue(label: "smile.video_compress")

  private init(channel: FlutterMethodChannel) {
    self.channel = channel
  }

  private static var instances: [VideoCompressor] = []

  static func register(with messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "smile/video_compress", binaryMessenger: messenger)
    let instance = VideoCompressor(channel: channel)
    instances.append(instance)
    channel.setMethodCallHandler { call, result in instance.handle(call, result: result) }
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "takenAt":
      guard let input = args["input"] as? String else { result(nil); return }
      queue.async {
        let date = Self.takenAt(input)
        DispatchQueue.main.async { result(date) }
      }
    case "compress":
      guard let input = args["input"] as? String, let output = args["output"] as? String else {
        result(FlutterError(code: "bad_arguments", message: "input and output are required", details: nil))
        return
      }
      let shortSide = (args["shortSide"] as? NSNumber)?.intValue ?? 720
      let bitrate = (args["bitrate"] as? NSNumber)?.intValue ?? 1_800_000
      let audioBitrate = (args["audioBitrate"] as? NSNumber)?.intValue ?? 128_000
      queue.async {
        self.compress(input: input, output: output, targetShortSide: shortSide,
                      bitrate: bitrate, audioBitrate: audioBitrate, result: result)
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  // MARK: - takenAt

  private static func takenAt(_ path: String) -> String? {
    let asset = AVURLAsset(url: URL(fileURLWithPath: path))
    guard let date = asset.creationDate?.dateValue else { return nil }
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = TimeZone(identifier: "UTC")
    formatter.dateFormat = "yyyyMMdd'T'HHmmss.SSS'Z'"
    return formatter.string(from: date)
  }

  // MARK: - compress

  private func compress(input: String, output: String, targetShortSide: Int,
                        bitrate: Int, audioBitrate: Int, result: @escaping FlutterResult) {
    let outputURL = URL(fileURLWithPath: output)
    try? FileManager.default.removeItem(at: outputURL)
    func fail(_ message: String) {
      try? FileManager.default.removeItem(at: outputURL)
      NSLog("SmileVideo: compress failed: %@", message)
      DispatchQueue.main.async {
        result(FlutterError(code: "compress_failed", message: message, details: nil))
      }
    }

    let asset = AVURLAsset(url: URL(fileURLWithPath: input))
    guard let videoTrack = asset.tracks(withMediaType: .video).first else { return fail("no video track") }
    let audioTrack = asset.tracks(withMediaType: .audio).first

    // The size as shown (rotation applied), then the SHORT side down to the
    // target -- keeps the shape; smaller videos are never scaled up.
    let shown = videoTrack.naturalSize.applying(videoTrack.preferredTransform)
    let displayW = abs(shown.width), displayH = abs(shown.height)
    guard displayW > 0, displayH > 0 else { return fail("no video size") }
    let short = min(displayW, displayH)
    let scale = short > CGFloat(targetShortSide) ? CGFloat(targetShortSide) / short : 1
    func even(_ v: CGFloat) -> Int { max(2, Int((v * scale / 2).rounded()) * 2) }
    let width = even(displayW), height = even(displayH)

    // Upright, scaled and in SDR (BT.709): HDR from the iPhone camera is
    // tone-mapped by the composition's colour properties.
    let composition = AVMutableVideoComposition(asset: asset) { request in
      let sx = CGFloat(width) / request.sourceImage.extent.width
      let sy = CGFloat(height) / request.sourceImage.extent.height
      let image = request.sourceImage
        .transformed(by: CGAffineTransform(translationX: -request.sourceImage.extent.origin.x,
                                           y: -request.sourceImage.extent.origin.y))
        .transformed(by: CGAffineTransform(scaleX: sx, y: sy))
      request.finish(with: image, context: nil)
    }
    composition.renderSize = CGSize(width: width, height: height)
    composition.colorPrimaries = AVVideoColorPrimaries_ITU_R_709_2
    composition.colorTransferFunction = AVVideoTransferFunction_ITU_R_709_2
    composition.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_709_2

    let reader: AVAssetReader
    let writer: AVAssetWriter
    do {
      reader = try AVAssetReader(asset: asset)
      writer = try AVAssetWriter(outputURL: outputURL, fileType: .mp4)
    } catch {
      return fail(error.localizedDescription)
    }
    writer.shouldOptimizeForNetworkUse = true

    let videoOut = AVAssetReaderVideoCompositionOutput(
      videoTracks: [videoTrack],
      videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange])
    videoOut.videoComposition = composition
    videoOut.alwaysCopiesSampleData = false
    guard reader.canAdd(videoOut) else { return fail("cannot read video") }
    reader.add(videoOut)

    let videoIn = AVAssetWriterInput(mediaType: .video, outputSettings: [
      AVVideoCodecKey: AVVideoCodecType.h264,
      AVVideoWidthKey: width,
      AVVideoHeightKey: height,
      AVVideoColorPropertiesKey: [
        AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
        AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
        AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
      ],
      AVVideoCompressionPropertiesKey: [
        AVVideoAverageBitRateKey: bitrate,
        AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
      ],
    ])
    videoIn.expectsMediaDataInRealTime = false
    guard writer.canAdd(videoIn) else { return fail("cannot write video") }
    writer.add(videoIn)

    // Audio: stereo 44.1 kHz AAC (a mono or 48 kHz source is converted).
    var audioOut: AVAssetReaderTrackOutput?
    var audioIn: AVAssetWriterInput?
    if let audioTrack = audioTrack {
      let out = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: [
        AVFormatIDKey: kAudioFormatLinearPCM,
        AVSampleRateKey: 44_100,
        AVNumberOfChannelsKey: 2,
      ])
      out.alwaysCopiesSampleData = false
      let aIn = AVAssetWriterInput(mediaType: .audio, outputSettings: [
        AVFormatIDKey: kAudioFormatMPEG4AAC,
        AVSampleRateKey: 44_100,
        AVNumberOfChannelsKey: 2,
        AVEncoderBitRateKey: min(max(audioBitrate, 64_000), 256_000),
      ])
      aIn.expectsMediaDataInRealTime = false
      if reader.canAdd(out) && writer.canAdd(aIn) {
        reader.add(out)
        writer.add(aIn)
        audioOut = out
        audioIn = aIn
      }
    }

    guard reader.startReading() else { return fail(reader.error?.localizedDescription ?? "cannot start reading") }
    guard writer.startWriting() else { return fail(writer.error?.localizedDescription ?? "cannot start writing") }
    writer.startSession(atSourceTime: .zero)

    let duration = CMTimeGetSeconds(asset.duration)
    var lastReport = Date.distantPast
    let group = DispatchGroup()

    group.enter()
    let videoQueue = DispatchQueue(label: "smile.video_compress.video")
    videoIn.requestMediaDataWhenReady(on: videoQueue) {
      while videoIn.isReadyForMoreMediaData {
        guard reader.status == .reading, let sample = videoOut.copyNextSampleBuffer() else {
          videoIn.markAsFinished()
          group.leave()
          return
        }
        if duration > 0, Date().timeIntervalSince(lastReport) >= 0.5 {
          lastReport = Date()
          let seconds = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sample))
          let percent = Int(min(max(seconds / duration * 100, 0), 99))
          DispatchQueue.main.async { self.channel.invokeMethod("progress", arguments: percent) }
        }
        if !videoIn.append(sample) {
          reader.cancelReading()
          videoIn.markAsFinished()
          group.leave()
          return
        }
      }
    }

    if let audioOut = audioOut, let audioIn = audioIn {
      group.enter()
      let audioQueue = DispatchQueue(label: "smile.video_compress.audio")
      audioIn.requestMediaDataWhenReady(on: audioQueue) {
        while audioIn.isReadyForMoreMediaData {
          guard reader.status == .reading, let sample = audioOut.copyNextSampleBuffer() else {
            audioIn.markAsFinished()
            group.leave()
            return
          }
          if !audioIn.append(sample) {
            reader.cancelReading()
            audioIn.markAsFinished()
            group.leave()
            return
          }
        }
      }
    }

    group.notify(queue: queue) {
      if reader.status == .failed || writer.status == .failed {
        writer.cancelWriting()
        return fail(reader.error?.localizedDescription ?? writer.error?.localizedDescription ?? "failed")
      }
      writer.finishWriting {
        guard writer.status == .completed else {
          return fail(writer.error?.localizedDescription ?? "not completed")
        }
        let size = (try? FileManager.default.attributesOfItem(atPath: output)[.size] as? NSNumber)?.intValue ?? 0
        NSLog("SmileVideo: compressed to %d bytes, %dx%d", size, width, height)
        DispatchQueue.main.async {
          result([
            "path": output,
            "width": width,
            "height": height,
            "durationMs": Int(duration * 1000),
          ])
        }
      }
    }
  }
}
