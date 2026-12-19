import Flutter
import UIKit
import Vision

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

      let visionOcrChannel = FlutterMethodChannel(
        name: "yunanexus.maittx/ios_vision_ocr",
        binaryMessenger: controller.binaryMessenger
      )
      visionOcrChannel.setMethodCallHandler { [weak self] call, result in
        guard call.method == "recognizeText" else {
          result(FlutterMethodNotImplemented)
          return
        }
        guard
          let args = call.arguments as? [String: Any],
          let path = args["path"] as? String
        else {
          result(
            FlutterError(
              code: "INVALID_ARGS",
              message: "缺少图片路径参数 path",
              details: nil
            )
          )
          return
        }
        self?.performVisionOcr(imagePath: path, result: result)
      }
    }
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  private func performVisionOcr(imagePath: String, result: @escaping FlutterResult) {
    DispatchQueue.global(qos: .userInitiated).async {
      guard
        let uiImage = UIImage(contentsOfFile: imagePath),
        let cgImage = uiImage.cgImage
      else {
        DispatchQueue.main.async {
          result(nil)
        }
        return
      }

      let cgOrientation = Self.cgImageOrientation(from: uiImage.imageOrientation)
      let isRotatedSideways =
        uiImage.imageOrientation == .left ||
        uiImage.imageOrientation == .leftMirrored ||
        uiImage.imageOrientation == .right ||
        uiImage.imageOrientation == .rightMirrored
      let displayWidth = isRotatedSideways ? cgImage.height : cgImage.width
      let displayHeight = isRotatedSideways ? cgImage.width : cgImage.height

      let request = VNRecognizeTextRequest()
      request.recognitionLevel = .accurate
      request.usesLanguageCorrection = true
      request.recognitionLanguages = ["ja-JP", "zh-Hans", "en-US"]

      let handler = VNImageRequestHandler(
        cgImage: cgImage,
        orientation: cgOrientation,
        options: [:]
      )

      do {
        try handler.perform([request])
        let observations = request.results ?? []
        var lines: [[String: Any]] = []
        lines.reserveCapacity(observations.count)

        for observation in observations {
          guard let candidate = observation.topCandidates(1).first else {
            continue
          }
          let box = observation.boundingBox
          // Vision 坐标系原点在左下角且为归一化 [0, 1]，转换为左上角原点。
          lines.append([
            "text": candidate.string,
            "left": Double(box.origin.x),
            "top": Double(1.0 - box.origin.y - box.size.height),
            "width": Double(box.size.width),
            "height": Double(box.size.height),
          ])
        }

        let payload: [String: Any] = [
          "width": displayWidth,
          "height": displayHeight,
          "lines": lines,
        ]
        DispatchQueue.main.async {
          result(payload)
        }
      } catch {
        DispatchQueue.main.async {
          result(
            FlutterError(
              code: "VISION_OCR_FAILED",
              message: error.localizedDescription,
              details: nil
            )
          )
        }
      }
    }
  }

  private static func cgImageOrientation(
    from orientation: UIImage.Orientation
  ) -> CGImagePropertyOrientation {
    switch orientation {
    case .up: return .up
    case .down: return .down
    case .left: return .left
    case .right: return .right
    case .upMirrored: return .upMirrored
    case .downMirrored: return .downMirrored
    case .leftMirrored: return .leftMirrored
    case .rightMirrored: return .rightMirrored
    @unknown default: return .up
    }
  }
}
