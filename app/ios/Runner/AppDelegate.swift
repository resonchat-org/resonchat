import AVFoundation
import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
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
