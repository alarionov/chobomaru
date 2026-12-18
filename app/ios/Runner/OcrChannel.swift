// chobo/ocr MethodChannel for iOS (docs/platform-contract.md section 2a).
// Drop into ios/Runner/, add the local package ../ios-ocr/ChoboOcrKit to the Runner target, and in
// AppDelegate.didFinishLaunching (or didInitializeImplicitFlutterEngine):
//     OcrChannel.register(with: <FlutterPluginRegistrar>.messenger())
import ChoboOcrKit
import Flutter
import Foundation

final class OcrChannel {
    private static var instance: OcrChannel?
    private let channel: FlutterMethodChannel
    private let queue = DispatchQueue(label: "dev.chobo.ocr", qos: .userInitiated)   // all OCR work, serial
    private var ppocr: PpOcr?
    private var vision: VisionOcr?
    private var engines: [String] = []

    static func register(with messenger: FlutterBinaryMessenger) {
        let c = OcrChannel(messenger)
        instance = c
    }

    private init(_ messenger: FlutterBinaryMessenger) {
        channel = FlutterMethodChannel(name: "chobo/ocr", binaryMessenger: messenger)
        channel.setMethodCallHandler { [weak self] call, result in self?.handle(call, result) }
    }

    private func reply(_ result: @escaping FlutterResult, _ value: Any?) {
        DispatchQueue.main.async { result(value) }
    }

    private func fail(_ result: @escaping FlutterResult, _ code: String, _ msg: String) {
        reply(result, FlutterError(code: code, message: msg, details: nil))
    }

    private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
        let args = call.arguments as? [String: Any] ?? [:]
        switch call.method {
        case "init":
            guard let dir = args["modelDir"] as? String else { return fail(result, "bad_args", "modelDir missing") }
            let threads = max(1, (args["threads"] as? NSNumber)?.intValue ?? 4)
            queue.async { self.initEngines(dir, threads, result) }
        case "ocr":
            guard let path = args["path"] as? String, let engine = args["engine"] as? String
            else { return fail(result, "bad_args", "path and engine are required") }
            let straightenDir = args["straightenDir"] as? String   // optional; default <tmp>/chobo-ocr
            let straighten = (args["straighten"] as? NSNumber)?.boolValue ?? true   // Dart CHOBO_STRAIGHTEN
            queue.async { self.runOcr(path, engine, straightenDir, straighten, result) }
        case "close":
            queue.async {
                self.ppocr?.close(); self.ppocr = nil; self.vision = nil; self.engines = []
                self.reply(result, nil)
            }
        default:
            result(FlutterMethodNotImplemented)
        }
    }

    private func initEngines(_ dir: String, _ threads: Int, _ result: @escaping FlutterResult) {
        ppocr?.close(); ppocr = nil; vision = nil; engines = []
        var errors: [String: String] = [:]
        do {
            ppocr = try PpOcr(modelDir: dir, threads: threads)
            engines.append("ppocr")
        } catch {
            errors["ppocr"] = "\(error)"
        }
        if VisionOcr.available() {
            vision = VisionOcr(languageCorrection: true)
            engines.append("vision")
        } else {
            errors["vision"] = "no on-device ja-JP text recogniser"
        }
        if engines.isEmpty { return fail(result, "init_failed", errors.map { "\($0): \($1)" }.joined(separator: "; ")) }
        var out: [String: Any] = ["ok": true, "engines": engines]
        if let p = ppocr { out["models"] = p.modelInfo }
        if !errors.isEmpty { out["errors"] = errors }
        reply(result, out)
    }

    /// ppocr may straighten a tilted receipt: then the result's `straightened.path` is a JPEG of the straightened
    /// image that the lines' boxes refer to (the app adopts it as the photo and deletes the file).
    private func runOcr(_ path: String, _ engine: String, _ straightenDir: String?, _ straighten: Bool, _ result: @escaping FlutterResult) {
        if engines.isEmpty { return fail(result, "not_initialized", "call init first") }
        let run: ((String) throws -> [String: Any])?
        switch engine {
        case "ppocr": run = ppocr.map { p in { try p.run(path: $0, straightenDir: straightenDir, straighten: straighten) } }
        case "vision": run = vision.map { v in { try v.run(path: $0) } }
        default: run = nil
        }
        guard let run else { return fail(result, "unsupported_engine", "engine \(engine) is not available") }
        do {
            let r = try autoreleasepool { try run(path) }
            let data = try JSONSerialization.data(withJSONObject: r, options: [.withoutEscapingSlashes])
            reply(result, String(decoding: data, as: UTF8.self))
        } catch {
            fail(result, "run_failed", "\(error)")
        }
    }
}
