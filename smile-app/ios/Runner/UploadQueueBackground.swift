import BackgroundTasks
import Flutter
import UIKit

/// Sends what is still waiting in the upload queue (upload_queue.dart) when
/// Smile is not on screen -- the iOS side of the channel "smile/upload_queue"
/// (Android: UploadWorker.kt with WorkManager). Two parts:
///
/// a) Smile goes to the background while something is still being sent:
///    it asks iOS for extra time (a background task, a few minutes), so the
///    running upload finishes. Ended when the queue says "cancel" (empty).
/// b) Something is left: a BGProcessingTask with network is submitted. When
///    iOS runs it, a running app is asked to "process"; otherwise the app's
///    Dart code starts without a screen (uploadQueueWorker in main.dart) and
///    reports "finished" with what is left. iOS decides when that is, and
///    never for an app the person swiped away.
enum UploadQueueBackground {
  static let taskId = "app.smileapp.smile.upload_queue"

  private static var appChannel: FlutterMethodChannel?
  private static var needed = false
  private static var finishing: UIBackgroundTaskIdentifier = .invalid
  private static var headless: FlutterEngine?

  /// From application(_:didFinishLaunchingWithOptions:) -- iOS requires the
  /// task handler to be registered before launch ends.
  static func registerTask() {
    BGTaskScheduler.shared.register(forTaskWithIdentifier: taskId, using: nil) { task in
      guard let task = task as? BGProcessingTask else { task.setTaskCompleted(success: true); return }
      run(task)
    }
    NotificationCenter.default.addObserver(
      forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main
    ) { _ in
      if needed { beginFinishing() }
    }
  }

  /// The app's own engine: "schedule" / "cancel" from the queue.
  static func register(with messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "smile/upload_queue", binaryMessenger: messenger)
    appChannel = channel
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "schedule":
        needed = true
        submit()
        if UIApplication.shared.applicationState == .background { beginFinishing() }
      case "cancel":
        needed = false
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: taskId)
        endFinishing()
      default:
        break
      }
      result(nil)
    }
  }

  // MARK: a) finish the running upload

  private static func beginFinishing() {
    guard finishing == .invalid else { return }
    finishing = UIApplication.shared.beginBackgroundTask(withName: "smile.upload_queue") {
      // Time is up: what is left goes out via (b) or the next start.
      endFinishing()
    }
    NSLog("SmileQueue: finishing in the background")
  }

  private static func endFinishing() {
    guard finishing != .invalid else { return }
    UIApplication.shared.endBackgroundTask(finishing)
    finishing = .invalid
  }

  // MARK: b) later, when iOS lets us

  private static func submit() {
    let request = BGProcessingTaskRequest(identifier: taskId)
    request.requiresNetworkConnectivity = true
    request.requiresExternalPower = false
    request.earliestBeginDate = Date(timeIntervalSinceNow: 15)
    do {
      try BGTaskScheduler.shared.submit(request)
    } catch {
      NSLog("SmileQueue: could not schedule: %@", error.localizedDescription)
    }
  }

  private static func run(_ task: BGProcessingTask) {
    var done = false
    func complete(_ left: Int) {
      DispatchQueue.main.async {
        guard !done else { return }
        done = true
        NSLog("SmileQueue: background run finished, %d left", left)
        headless?.destroyContext()
        headless = nil
        if left > 0 { submit() }
        task.setTaskCompleted(success: left == 0)
      }
    }
    task.expirationHandler = { complete(1) }

    DispatchQueue.main.async {
      // Smile is running (in the background): it sends itself.
      if let channel = appChannel, headless == nil {
        channel.invokeMethod("process", arguments: nil)
        waitUntilEmpty(complete)
        return
      }
      // Otherwise its Dart code without a screen.
      let engine = FlutterEngine(name: "smile_upload_queue", project: nil, allowHeadlessExecution: true)
      headless = engine
      guard engine.run(withEntrypoint: "uploadQueueWorker") else { return complete(1) }
      GeneratedPluginRegistrant.register(with: engine)
      if let registrar = engine.registrar(forPlugin: "SmileNativeQueue") {
        VideoCompressor.register(with: registrar.messenger())
      }
      FlutterMethodChannel(name: "smile/upload_queue", binaryMessenger: engine.binaryMessenger)
        .setMethodCallHandler { call, result in
          if call.method == "finished" { complete((call.arguments as? NSNumber)?.intValue ?? 1) }
          result(nil)
        }
    }
  }

  /// The running app reports "cancel" once its queue is empty.
  private static func waitUntilEmpty(_ complete: @escaping (Int) -> Void, checks: Int = 0) {
    if !needed { return complete(0) }
    if checks >= 100 { return complete(1) }  // ~8 minutes
    DispatchQueue.main.asyncAfter(deadline: .now() + 5) { waitUntilEmpty(complete, checks: checks + 1) }
  }
}
