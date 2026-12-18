// "vision" engine: Apple Vision VNRecognizeTextRequest, on-device only.
import CoreGraphics
import Foundation
import ImageIO
import Vision

public final class VisionOcr {
    public static let languages = ["ja-JP", "en-US"]
    public let languageCorrection: Bool

    public init(languageCorrection: Bool = false) { self.languageCorrection = languageCorrection }

    /// True when this OS has an on-device recogniser that supports Japanese.
    public static func available() -> Bool {
        let r = VNRecognizeTextRequest()
        r.recognitionLevel = .accurate
        r.revision = VNRecognizeTextRequest.currentRevision
        guard let langs = try? r.supportedRecognitionLanguages() else { return false }
        return langs.contains("ja-JP")
    }

    /// Result in the contract shape: {engine, ms, image_size, lines:[{text, box, conf, poly, row}], detail}.
    public func run(path: String) throws -> [String: Any] {
        let t0 = DispatchTime.now().uptimeNanoseconds
        guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
              let cg = CGImageSourceCreateImageAtIndex(src, 0, nil)
        else { throw OcrError.decode("cannot decode \(path)") }
        let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]
        let o = (props?[kCGImagePropertyOrientation] as? NSNumber)?.uint32Value ?? 1
        let orient = CGImagePropertyOrientation(rawValue: o) ?? .up
        // Size of the upright image (EXIF applied): orientations 5-8 swap the axes.
        let (W, H) = (5...8).contains(Int(o)) ? (cg.height, cg.width) : (cg.width, cg.height)
        let tDecode = ms(t0)

        let req = VNRecognizeTextRequest()
        req.recognitionLevel = .accurate
        req.recognitionLanguages = VisionOcr.languages
        req.usesLanguageCorrection = languageCorrection
        if #available(iOS 16.0, macOS 13.0, *) { req.automaticallyDetectsLanguage = false }
        let t1 = DispatchTime.now().uptimeNanoseconds
        try VNImageRequestHandler(cgImage: cg, orientation: orient, options: [:]).perform([req])
        let tRec = ms(t1)

        var lines: [OLine] = []
        for obs in req.results ?? [] {
            guard let cand = obs.topCandidates(1).first else { continue }
            let text = cand.string
            if text.trimmingCharacters(in: .whitespaces).isEmpty { continue }
            // normalized, origin bottom-left, in the upright image -> pixels, origin top-left
            func px(_ p: CGPoint) -> [Float] { [Float(p.x * CGFloat(W)), Float((1 - p.y) * CGFloat(H))] }
            let poly = px(obs.topLeft) + px(obs.topRight) + px(obs.bottomRight) + px(obs.bottomLeft)
            lines.append(OLine(text: text, poly: poly, score: Double(cand.confidence), detScore: Double(obs.confidence)))
        }
        let (ordered, skew) = readingOrder(lines)
        let jl: [[String: Any]] = ordered.map { ln in
            let q = ln.poly.map { min(max($0, 0), Float(max(W, H))) }
            return ["text": ln.text, "box": boxOf(q), "conf": rnd(ln.score, 4),
                    "poly": (0..<4).map { [rnd(Double(q[2 * $0]), 1), rnd(Double(q[2 * $0 + 1]), 1)] },
                    "row": ln.row]
        }
        let total = ms(t0)
        return [
            "engine": "vision",
            "ms": rnd(total, 1),
            "image_size": [W, H],
            "lines": jl,
            "detail": [
                "engine": ["name": "chobo-ios Vision VNRecognizeTextRequest", "level": "accurate",
                           "languages": VisionOcr.languages, "language_correction": languageCorrection,
                           "revision": req.revision],
                "image_size": [W, H],
                "preprocess": ["exif_orientation": Int(o), "skew_deg": rnd(skew, 2)],
                "elapsed_ms": rnd(total, 1),
                "timing_ms": ["decode": rnd(tDecode, 1), "rec": rnd(tRec, 1)],
            ] as [String: Any],
        ]
    }
}

func ms(_ t0: UInt64) -> Double { Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e6 }
