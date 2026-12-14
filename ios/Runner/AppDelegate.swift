import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    GeneratedPluginRegistrant.register(with: self)
    if let controller = window?.rootViewController as? FlutterViewController {
      let captureChannel = FlutterMethodChannel(
        name: "yunanexus.maittx/chart_capture",
        binaryMessenger: controller.binaryMessenger
      )
      captureChannel.setMethodCallHandler { call, result in
        guard call.method == "copyImageToClipboard" else {
          result(FlutterMethodNotImplemented)
          return
        }
        guard
          let args = call.arguments as? [String: Any],
          let pngData = args["png"] as? FlutterStandardTypedData,
          let image = UIImage(data: pngData.data)
        else {
          result(false)
          return
        }
        UIPasteboard.general.image = image
        result(true)
      }
    }
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }
}
