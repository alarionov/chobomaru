// Runs "ppocr" and "vision" on $CHOBO_OCR_DATA/img/*.jpg and writes contract results to
// $CHOBO_OCR_DATA/out-sim/<engine>/<stem>.json. Skipped when CHOBO_OCR_DATA is not set.
import ChoboOcrKit
import Foundation
import XCTest

final class EnginesTests: XCTestCase {
    func testEngines() throws {
        guard let data = ProcessInfo.processInfo.environment["CHOBO_OCR_DATA"] else { throw XCTSkip("CHOBO_OCR_DATA not set") }
        let imgs = try FileManager.default.contentsOfDirectory(atPath: "\(data)/img").filter { $0.hasSuffix(".jpg") }.sorted()
        XCTAssertFalse(imgs.isEmpty)
        XCTAssertTrue(VisionOcr.available())
        let pp = try PpOcr(modelDir: "\(data)/models", threads: 4)
        let vi = VisionOcr(languageCorrection: true)
        for (name, run) in [("ppocr", { try pp.run(path: $0) }), ("vision", { try vi.run(path: $0) })] as [(String, (String) throws -> [String: Any])] {
            let out = "\(data)/out-sim/\(name)"
            try FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
            for f in imgs {
                let r = try run("\(data)/img/\(f)")
                XCTAssertEqual(r["engine"] as? String, name)
                let d = try JSONSerialization.data(withJSONObject: r, options: [.sortedKeys, .withoutEscapingSlashes])
                try d.write(to: URL(fileURLWithPath: "\(out)/\((f as NSString).deletingPathExtension).json"))
                print("CHOBO \(name) \(f) ms=\(r["ms"] ?? "") lines=\((r["lines"] as? [Any])?.count ?? 0)")
            }
        }
        pp.close()
    }
}
