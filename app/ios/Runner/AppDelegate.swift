import AVFoundation
import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate, UIDocumentPickerDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let videoCover = FlutterMethodChannel(
      name: "org.resonchat.resonchat/video_cover",
      binaryMessenger: engineBridge.applicationRegistrar.messenger())
    videoCover.setMethodCallHandler { call, result in
      guard call.method == "frame", let args = call.arguments as? [String: Any],
        let path = args["path"] as? String,
        let width = args["width"] as? Int, width > 0,
        let height = args["height"] as? Int, height > 0 else {
        result(FlutterMethodNotImplemented)
        return
      }
      DispatchQueue.global(qos: .userInitiated).async {
        let asset = AVURLAsset(url: URL(fileURLWithPath: path))
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: CGFloat(width), height: CGFloat(height))
        let data = (try? generator.copyCGImage(at: .zero, actualTime: nil)).flatMap { frame in
          UIImage(cgImage: frame).jpegData(compressionQuality: 0.85)
        }
        DispatchQueue.main.async { result(data.map { FlutterStandardTypedData(bytes: $0) }) }
      }
    }

    let migration = FlutterMethodChannel(
      name: "org.resonchat.resonchat/migration",
      binaryMessenger: engineBridge.applicationRegistrar.messenger())
    migration.setMethodCallHandler { [weak self] call, result in
      guard call.method == "save", let path = call.arguments as? String else {
        result(FlutterMethodNotImplemented)
        return
      }
      guard let self, self.migrationResult == nil,
        var presenter = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
          .flatMap({ $0.windows }).first(where: { $0.isKeyWindow })?.rootViewController else {
        result(FlutterError(code: "picker_unavailable", message: nil, details: nil))
        return
      }
      while let next = presenter.presentedViewController { presenter = next }
      let picker = UIDocumentPickerViewController(
        forExporting: [URL(fileURLWithPath: path)], asCopy: true)
      self.migrationResult = result
      picker.delegate = self
      presenter.present(picker, animated: true)
    }
    let channel = FlutterMethodChannel(
      name: "org.resonchat.resonchat/calls",
      binaryMessenger: engineBridge.applicationRegistrar.messenger())
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else { result(nil); return }
      switch call.method {
      case "start":
        self.observeAudio(channel)
      case "resumeAudio":
        guard !self.audioObservers.isEmpty,
              (try? AVAudioSession.sharedInstance().setActive(true)) != nil else {
          result(false)
          return
        }
        channel.invokeMethod("interrupted", arguments: false)
        result(true)
        return
      case "stop":
        self.stopObservingAudio()
      default:
        result(FlutterMethodNotImplemented)
        return
      }
      result(nil)
    }
  }

  private var migrationResult: FlutterResult?

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    migrationResult?(false)
    migrationResult = nil
  }

  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    migrationResult?(!urls.isEmpty)
    migrationResult = nil
  }

  private var audioObservers: [NSObjectProtocol] = []

  private func stopObservingAudio() {
    for observer in audioObservers { NotificationCenter.default.removeObserver(observer) }
    audioObservers.removeAll()
    UIDevice.current.isProximityMonitoringEnabled = false
  }

  private func observeAudio(_ channel: FlutterMethodChannel) {
    stopObservingAudio()
    let session = AVAudioSession.sharedInstance()
    let updateRoute = {
      let outputs = session.currentRoute.outputs
      UIDevice.current.isProximityMonitoringEnabled = outputs.contains { $0.portType == .builtInReceiver }
      channel.invokeMethod("routeChanged", arguments: outputs.contains { $0.portType == .builtInSpeaker })
    }
    let center = NotificationCenter.default
    audioObservers.append(center.addObserver(
      forName: AVAudioSession.routeChangeNotification, object: session, queue: .main
    ) { _ in updateRoute() })
    audioObservers.append(center.addObserver(
      forName: AVAudioSession.interruptionNotification, object: session, queue: .main
    ) { note in
      guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
            let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
      if type == .began {
        channel.invokeMethod("interrupted", arguments: true)
      } else {
        let flags = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
        guard AVAudioSession.InterruptionOptions(rawValue: flags).contains(.shouldResume),
              (try? session.setActive(true)) != nil else {
          // Keep capture paused until the user explicitly resumes.
          return
        }
        channel.invokeMethod("interrupted", arguments: false)
        updateRoute()
      }
    })
    updateRoute()
  }
}
