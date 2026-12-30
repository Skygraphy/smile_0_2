import ImageIO
import UIKit
import UniformTypeIdentifiers

/// "Smile" in the share sheet of Photos, WhatsApp, Files ... (2026-12-29),
/// the iOS side of ShareIn.kt: the photos and videos are copied into the
/// App Group's inbox (the other app's files are gone once the share ends),
/// then Smile is opened; ShareInbox.swift hands them to Dart
/// (share_in.dart), which opens "Senden an …". No own screen.
class ShareViewController: UIViewController {
  static let appGroup = "group.app.smileapp.smile"
  private var started = false

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .clear
  }

  override func viewDidAppear(_ animated: Bool) {
    super.viewDidAppear(animated)
    guard !started else { return }
    started = true
    collect()
  }

  private func collect() {
    let providers = (extensionContext?.inputItems as? [NSExtensionItem] ?? []).flatMap { $0.attachments ?? [] }
    guard let inbox = FileManager.default
      .containerURL(forSecurityApplicationGroupIdentifier: Self.appGroup)?
      .appendingPathComponent("shared_in", isDirectory: true)
    else { return finish() }
    try? FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
    let stamp = Int64(Date().timeIntervalSince1970 * 1000)
    let group = DispatchGroup()
    let lock = NSLock()
    var saved = 0

    for (i, provider) in providers.enumerated() {
      let isVideo = provider.hasItemConformingToTypeIdentifier(UTType.movie.identifier)
      let isImage = !isVideo && provider.hasItemConformingToTypeIdentifier(UTType.image.identifier)
      guard isVideo || isImage else { continue }
      let typeId = isVideo ? UTType.movie.identifier : UTType.image.identifier
      group.enter()
      provider.loadFileRepresentation(forTypeIdentifier: typeId) { url, _ in
        var ok = false
        if let url = url {
          ok = isVideo ? Self.copyVideo(url, inbox: inbox, name: "\(stamp)_\(i)")
                       : Self.saveImage(from: url, inbox: inbox, name: "\(stamp)_\(i)")
        }
        if ok {
          lock.lock(); saved += 1; lock.unlock()
          group.leave()
          return
        }
        // Some apps hand over a picture only as data (a screenshot's editor).
        guard isImage else { group.leave(); return }
        provider.loadDataRepresentation(forTypeIdentifier: typeId) { data, _ in
          if let data = data, let jpeg = UIImage(data: data)?.jpegData(compressionQuality: 0.92),
             Self.write(jpeg, inbox: inbox, name: "\(stamp)_\(i).jpg") {
            lock.lock(); saved += 1; lock.unlock()
          }
          group.leave()
        }
      }
    }

    group.notify(queue: .main) {
      if saved > 0 { self.openSmile() }
      self.finish()
    }
  }

  private static func copyVideo(_ url: URL, inbox: URL, name: String) -> Bool {
    let ext = url.pathExtension.isEmpty ? "mov" : url.pathExtension.lowercased()
    let tmp = inbox.appendingPathComponent(".\(name).\(ext)")
    do {
      try? FileManager.default.removeItem(at: tmp)
      try FileManager.default.copyItem(at: url, to: tmp)
      try FileManager.default.moveItem(at: tmp, to: inbox.appendingPathComponent("\(name).\(ext)"))
      return true
    } catch {
      return false
    }
  }

  /// JPEG stays as it is; HEIC/PNG/... become a JPEG with the same
  /// metadata (EXIF date, orientation), as Smile sends JPEGs.
  private static func saveImage(from url: URL, inbox: URL, name: String) -> Bool {
    let ext = url.pathExtension.lowercased()
    if ext == "jpg" || ext == "jpeg" {
      guard let data = try? Data(contentsOf: url) else { return false }
      return write(data, inbox: inbox, name: "\(name).jpg")
    }
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
          CGImageSourceGetCount(source) > 0 else { return false }
    let out = NSMutableData()
    guard let dest = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return false }
    var props = (CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]) ?? [:]
    props[kCGImageDestinationLossyCompressionQuality] = 0.92
    CGImageDestinationAddImageFromSource(dest, source, 0, props as CFDictionary)
    guard CGImageDestinationFinalize(dest) else { return false }
    return write(out as Data, inbox: inbox, name: "\(name).jpg")
  }

  /// Written under a hidden name first: Smile never takes a half file.
  private static func write(_ data: Data, inbox: URL, name: String) -> Bool {
    let tmp = inbox.appendingPathComponent("." + name)
    do {
      try data.write(to: tmp, options: .atomic)
      try FileManager.default.moveItem(at: tmp, to: inbox.appendingPathComponent(name))
      return true
    } catch {
      return false
    }
  }

  /// Opens Smile (its own URL scheme, Info.plist of Runner). An extension
  /// may not call UIApplication.open directly; the responder chain leads
  /// to the application, whose open method is called by its selector.
  private func openSmile() {
    guard let url = URL(string: "smileapp-share://open") else { return }
    let selector = NSSelectorFromString("openURL:options:completionHandler:")
    typealias Open = @convention(c) (AnyObject, Selector, NSURL, NSDictionary, (@convention(block) (Bool) -> Void)?) -> Void
    var responder: UIResponder? = self
    while let r = responder {
      if r is UIApplication, r.responds(to: selector) {
        let open = unsafeBitCast(r.method(for: selector), to: Open.self)
        open(r, selector, url as NSURL, NSDictionary(), nil)
        return
      }
      responder = r.next
    }
  }

  private func finish() {
    extensionContext?.completeRequest(returningItems: nil, completionHandler: nil)
  }
}
