import AVFoundation
import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)

    let videoCover = FlutterMethodChannel(
      name: "org.resonchat.resonchat/video_cover",
      binaryMessenger: flutterViewController.engine.binaryMessenger)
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
          NSBitmapImageRep(cgImage: frame).representation(using: .jpeg, properties: [.compressionFactor: 0.85])
        }
        DispatchQueue.main.async { result(data.map { FlutterStandardTypedData(bytes: $0) }) }
      }
    }

    let files = FlutterMethodChannel(
      name: "org.resonchat.resonchat/files",
      binaryMessenger: flutterViewController.engine.binaryMessenger)
    files.setMethodCallHandler { [weak self] call, result in
      guard call.method == "saveDestination", let name = call.arguments as? String else {
        result(FlutterMethodNotImplemented)
        return
      }
      guard let self = self else { result(nil); return }
      let panel = NSSavePanel()
      panel.nameFieldStringValue = name
      panel.beginSheetModal(for: self) { response in
        result(response == .OK ? panel.url?.path : nil)
      }
    }

    super.awakeFromNib()
  }
}
