// Rotation set for the straightening step (PpOcr.run): one INVENTED receipt (tools/orient_synth_receipts.py
// --rotset) upright and turned -60, -20, -8, 4, 12, 35, 75 deg. Every turned copy must read the same lines as
// the upright one after normalisation (NFKC, no whitespace), its boxes must lie in the straightened image it
// returns, and turns beyond 5 deg must be straightened. Writes $CHOBO_ROTSET/out/rotset-results.json.
// Needs the real PP-OCR models: $CHOBO_ROTSET/models (or $CHOBO_OCR_MODELS). Skipped when CHOBO_ROTSET is unset.
import ChoboOcrKit
import Foundation
import XCTest

final class RotationSetTests: XCTestCase {
    private func norm(_ r: [String: Any]) -> [String] {
        ((r["lines"] as? [[String: Any]]) ?? []).compactMap { $0["text"] as? String }
            .map { $0.precomposedStringWithCompatibilityMapping.components(separatedBy: .whitespacesAndNewlines).joined() }
            .filter { !$0.isEmpty }
    }

    func testRotationSetReadsLikeUpright() throws {
        let env = ProcessInfo.processInfo.environment
        guard let dir = env["CHOBO_ROTSET"] else { throw XCTSkip("CHOBO_ROTSET not set") }
        let models = env["CHOBO_OCR_MODELS"] ?? "\(dir)/models"
        let out = "\(dir)/out"
        try FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
        let pp = try PpOcr(modelDir: models, threads: 4)
        defer { pp.close() }
        _ = try pp.run(path: "\(dir)/upright.jpg", straightenDir: out)   // warm-up (first-run allocations)
        let up = try pp.run(path: "\(dir)/upright.jpg", straightenDir: out)
        XCTAssertNil(up["straightened"], "upright: no straightening")
        let want = norm(up)
        XCTAssertGreaterThan(want.count, 8)
        var report: [[String: Any]] = [["angle": 0, "ms": up["ms"] ?? 0, "straightened": false, "lines": want.count, "same": true,
                                        "line_axis_deg": ((up["detail"] as? [String: Any])?["preprocess"] as? [String: Any])?["line_axis_deg"] ?? 0]]
        var failures: [String] = []
        for a in [-60, -20, -8, 4, 12, 35, 75] {
            let f = "\(dir)/rot\(a > 0 ? "+" : "")\(a).jpg"
            let r = try pp.run(path: f, straightenDir: out)
            let got = norm(r)
            let st = r["straightened"] as? [String: Any]
            let size = r["image_size"] as? [Int] ?? [0, 0]
            var inside = true
            for ln in (r["lines"] as? [[String: Any]]) ?? [] {
                let b = ln["box"] as? [Int] ?? []
                if b.count != 4 || b[0] < 0 || b[1] < 0 || b[2] > size[0] + 1 || b[3] > size[1] + 1 { inside = false }
            }
            if let p = st?["path"] as? String {
                XCTAssertTrue(FileManager.default.fileExists(atPath: p), "\(a): straightened JPEG written")
                XCTAssertEqual(st?["image_size"] as? [Int], size, "\(a): image_size is the straightened image")
            }
            let same = got == want
            let missing = want.filter { !got.contains($0) }, extra = got.filter { !want.contains($0) }
            report.append(["angle": a, "ms": r["ms"] ?? 0, "straightened": st != nil, "angle_deg": st?["angle_deg"] ?? 0,
                           "added_ms": st?["added_ms"] ?? 0, "lines": got.count, "same": same, "boxes_inside": inside,
                           "missing": missing, "extra": extra,
                           "timing_ms": (r["detail"] as? [String: Any])?["timing_ms"] ?? [:]])
            print("CHOBO rotset \(a): same=\(same) lines=\(got.count)/\(want.count) straightened=\(st?["angle_deg"] ?? "no") "
                  + "added_ms=\(st?["added_ms"] ?? 0) ms=\(r["ms"] ?? 0) missing=\(missing) extra=\(extra)")
            if !same { failures.append("\(a): missing \(missing) extra \(extra)") }
            if abs(a) > 5 && st == nil { failures.append("\(a): not straightened") }
            if abs(a) <= 5 && st != nil { failures.append("\(a): straightened within 5 deg") }
            if !inside { failures.append("\(a): a box outside the returned image") }
        }
        let d = try JSONSerialization.data(withJSONObject: ["upright_lines": want, "angles": report], options: [.prettyPrinted, .sortedKeys])
        try d.write(to: URL(fileURLWithPath: "\(out)/rotset-results.json"))
        XCTAssertEqual(failures, [], failures.joined(separator: "; "))
    }
}
