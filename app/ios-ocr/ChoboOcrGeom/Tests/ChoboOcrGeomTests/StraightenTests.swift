// ChoboOcrGeom against the Python reference (eval/experiments/ocr-orientation).
// 1. The cases of tests/test_geom.py, ported (a black bar rotated and measured back; canvas sizes; the axial
//    median across +-90; nearest-axis skew; rot90 points).
// 2. Agreement: Fixtures/geom-ref.json holds what orient.geom / orient.stepa._crop_box compute on invented
//    quads (tools/geom_ref.py); the Swift angle, canvas, matrix, margin and crop must match.
// Host: `swift test` in ios-ocr/ChoboOcrGeom (macOS; no ONNX Runtime involved).
@testable import ChoboOcrGeom
import Foundation
import XCTest

final class StraightenTests: XCTestCase {
    // MARK: - test_geom.py ports

    /// A white 600 x 400 canvas with one black bar (100..500 x 190..210), turned counter-clockwise by deg.
    private func lineImg(_ deg: Double) -> ([UInt8], Int, Int) {
        let w = 600, h = 400
        var px = [UInt8](repeating: 255, count: w * h * 3)
        for y in 190...210 { for x in 100...500 { for c in 0..<3 { px[(y * w + x) * 3 + c] = 0 } } }
        return rotateWhole(px, w, h, deg)
    }

    /// geom.rotate_expand with a white fill: the whole canvas, no crop.
    private func rotateWhole(_ px: [UInt8], _ w: Int, _ h: Int, _ deg: Double) -> ([UInt8], Int, Int) {
        let (m, cw, ch) = Straighten.rotateExpand(w: w, h: h, deg: deg)
        let plan = Straighten.Plan(angleDeg: deg, longBoxes: 0, toCanvas: m, quarterTurns: nil, canvasW: cw, canvasH: ch,
                                   margin: 0, crop: (0, 0, cw, ch), srcW: w, srcH: h)
        return (Straighten.warp(px, w: w, h: h, plan: plan, fill: 255), cw, ch)
    }

    /// minAreaRect of the dark pixels (as cv2.findContours + minAreaRect + boxPoints in the Python test),
    /// then line_axis_deg of that one quad.
    private func axis(_ px: [UInt8], _ w: Int, _ h: Int) -> Double {
        var pts: [(Int, Int)] = []
        for y in 0..<h { for x in 0..<w where px[(y * w + x) * 3] < 128 { pts.append((x, y)) } }
        let quad = minAreaQuad(hull(pts))
        return Straighten.lineAxisDeg([quad]).deg
    }

    func testCcwRotationGivesNegativeAxisAndIsUndone() {
        for d in [4.0, 12.0, 40.0, -30.0, 80.0] {
            let (img, w, h) = lineImg(d)
            let a = axis(img, w, h)
            XCTAssertLessThan(abs(a - (-d)), 1.0, "turned CCW by \(d): the line rises to the right (got \(a))")
            let (back, bw, bh) = rotateWhole(img, w, h, a)
            XCTAssertLessThan(abs(axis(back, bw, bh)), 1.0, "undone: \(d)")
        }
    }

    func testExpandKeepsWholeImage() {
        let (_, w, h) = Straighten.rotateExpand(w: 200, h: 100, deg: 30)
        let want = 200 * cos(30 * Double.pi / 180) + 100 * sin(30 * Double.pi / 180)
        XCTAssertLessThanOrEqual(abs(Double(w) - want), 2)
        XCTAssertGreaterThan(h, 100)
        XCTAssertEqual(Straighten.quarterTurns(90), 1)          // np.rot90: (h, w) swap, lossless
        XCTAssertEqual(Straighten.quarterTurns(-90), 3)
        XCTAssertNil(Straighten.quarterTurns(89.9))
    }

    func testAxialMedianWrapsAndNearestAxis() {
        let a = [89.0, -89, 88, 90].map { $0 * Double.pi / 180 }
        XCTAssertLessThan(abs(abs(Straighten.axialMedian(a) * 180 / Double.pi) - 89.5), 1.5)
        XCTAssertEqual(Straighten.skewFromNearestAxis(93), 3, accuracy: 1e-9)
        XCTAssertEqual(Straighten.skewFromNearestAxis(-178), 2, accuracy: 1e-9)
    }

    func testRot90Points() {
        let p = Straighten.rot90Points([(10, 20)], k: 1, w: 100, h: 50)[0]
        XCTAssertEqual(p.0, 20); XCTAssertEqual(p.1, 90)
    }

    // MARK: - agreement with the reference vectors

    private func fixture() throws -> [String: Any] {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "geom-ref", withExtension: "json", subdirectory: "Fixtures"))
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }

    func testAgreesWithReferenceOnAngleCanvasAndCrop() throws {
        let cases = try XCTUnwrap(fixture()["cases"] as? [[String: Any]])
        XCTAssertGreaterThan(cases.count, 15)
        var maxAngleDiff = 0.0, straightened = 0
        for c in cases {
            let name = c["name"] as! String
            let quads = (c["quads"] as! [[[Double]]]).map { q in q.flatMap { [Float($0[0]), Float($0[1])] } }
            let w = c["w"] as! Int, h = c["h"] as! Int
            let (deg, n) = Straighten.lineAxisDeg(quads)
            let ref = c["axis_deg"] as! Double
            maxAngleDiff = max(maxAngleDiff, abs(deg - ref))
            XCTAssertEqual(deg, ref, accuracy: 1e-6, name)
            XCTAssertEqual(n, c["long_boxes"] as! Int, name)
            XCTAssertEqual(Straighten.skewFromNearestAxis(deg), c["skew_nearest"] as! Double, accuracy: 1e-6, name)
            let plan = Straighten.plan(quads: quads, w: w, h: h)
            XCTAssertEqual(plan != nil, c["straighten"] as! Bool, name)
            guard let plan, let m = c["matrix"] as? [Double] else { continue }
            straightened += 1
            let canvas = c["canvas"] as! [Int]
            XCTAssertEqual([plan.canvasW, plan.canvasH], canvas, "\(name) canvas")
            for (a, b) in zip(plan.toCanvas!.m, m) { XCTAssertEqual(a, b, accuracy: 1e-6, "\(name) matrix") }
            XCTAssertEqual(plan.margin, c["margin"] as! Double, accuracy: 1e-4, "\(name) margin")
            let crop = c["crop"] as! [Int]
            XCTAssertEqual([plan.crop.x0, plan.crop.y0, plan.crop.x1, plan.crop.y1], crop, "\(name) crop")
        }
        XCTAssertGreaterThan(straightened, 10)
        print("CHOBO geom agreement: \(cases.count) cases, \(straightened) straightened, max |angle diff| \(maxAngleDiff) deg")
    }

    func testAgreesWithReferenceOnHelpers() throws {
        let misc = try XCTUnwrap(fixture()["misc"] as? [String: Any])
        for p in misc["skew_from_nearest_axis"] as! [[Double]] {
            XCTAssertEqual(Straighten.skewFromNearestAxis(p[0]), p[1], accuracy: 1e-9, "\(p[0])")
        }
        for p in misc["axial_median_deg"] as! [[Any]] {
            let xs = (p[0] as! [Double]).map { $0 * Double.pi / 180 }
            XCTAssertEqual(Straighten.axialMedian(xs) * 180 / Double.pi, p[1] as! Double, accuracy: 1e-9)
        }
        for p in misc["rot90_points"] as! [[Any]] {
            let pt = p[0] as! [Double], k = p[1] as! Int, w = p[2] as! Int, h = p[3] as! Int, want = p[4] as! [Double]
            let got = Straighten.rot90Points([(pt[0], pt[1])], k: k, w: w, h: h)[0]
            XCTAssertEqual([got.0, got.1], want, "k=\(k)")
        }
        for p in misc["rotate_expand"] as! [[Any]] {
            let w = p[0] as! Int, h = p[1] as! Int, d = p[2] as! Double, m = p[3] as! [Double], shape = p[4] as! [Int]
            let (a, cw, ch) = Straighten.rotateExpand(w: w, h: h, deg: d)
            XCTAssertEqual([ch, cw], shape, "\(w)x\(h) \(d)")
            for (x, y) in zip(a.m, m) { XCTAssertEqual(x, y, accuracy: 1e-6) }
        }
    }

    // MARK: - pixels and mapping

    /// The plan's map sends each source quad into the crop, and the warp puts the source pixel there.
    func testPlanMapsBoxesIntoTheCropAndWarpMovesPixels() {
        let w = 400, h = 300
        var px = [UInt8](repeating: 255, count: w * h * 3)
        px[(100 * w + 200) * 3] = 7; px[(100 * w + 200) * 3 + 1] = 7; px[(100 * w + 200) * 3 + 2] = 7
        // three long boxes at about -20 deg (rising to the right) around (200, 100)
        let r = -20 * Double.pi / 180
        let quads: [[Float]] = (0..<3).map { i in
            let ox = 120.0, oy = 140.0 + Double(i) * 30, L = 200.0, T = 20.0
            let p0 = (ox, oy), p1 = (ox + L * cos(r), oy + L * sin(r))
            let n = (-sin(r) * T, cos(r) * T)
            return [p0.0, p0.1, p1.0, p1.1, p1.0 + n.0, p1.1 + n.1, p0.0 + n.0, p0.1 + n.1].map(Float.init)
        }
        let plan = Straighten.plan(quads: quads, w: w, h: h)!
        XCTAssertEqual(plan.angleDeg, -20, accuracy: 1e-6)
        for q in quads {
            for k in 0..<4 {
                let (x, y) = plan.map(Double(q[2 * k]), Double(q[2 * k + 1]))
                XCTAssertTrue(x >= 0 && y >= 0 && x <= Double(plan.outW) && y <= Double(plan.outH))
            }
            // after the turn the box edges are level
            let (ax, ay) = plan.map(Double(q[0]), Double(q[1])), (bx, by) = plan.map(Double(q[2]), Double(q[3]))
            XCTAssertEqual(atan2(by - ay, bx - ax), 0, accuracy: 1e-6)   // Float quads
        }
        let out = Straighten.warp(px, w: w, h: h, plan: plan)
        XCTAssertEqual(out.count, plan.outW * plan.outH * 3)
        let (mx, my) = plan.map(200, 100)
        let i = (Int(my.rounded()) * plan.outW + Int(mx.rounded())) * 3
        XCTAssertLessThan(out[i], 200, "the marked pixel lands where the map says")
    }

    func testLevelTextIsLeftAlone() {
        let q: [[Float]] = [[10, 10, 300, 12, 300, 32, 10, 30], [10, 50, 250, 51, 250, 71, 10, 70]]
        XCTAssertNil(Straighten.plan(quads: q, w: 400, h: 200))
        XCTAssertNil(Straighten.plan(quads: [], w: 400, h: 200))
    }

    // MARK: - helpers (cv2.findContours + minAreaRect + boxPoints, for the bar test only)

    private func hull(_ pts: [(Int, Int)]) -> [(Int, Int)] {
        let p = pts.sorted { $0.0 != $1.0 ? $0.0 < $1.0 : $0.1 < $1.1 }
        if p.count < 3 { return p }
        func cross(_ o: (Int, Int), _ a: (Int, Int), _ b: (Int, Int)) -> Int { (a.0 - o.0) * (b.1 - o.1) - (a.1 - o.1) * (b.0 - o.0) }
        var lo: [(Int, Int)] = [], up: [(Int, Int)] = []
        for q in p { while lo.count >= 2 && cross(lo[lo.count - 2], lo[lo.count - 1], q) <= 0 { lo.removeLast() }; lo.append(q) }
        for q in p.reversed() { while up.count >= 2 && cross(up[up.count - 2], up[up.count - 1], q) <= 0 { up.removeLast() }; up.append(q) }
        return Array(lo.dropLast() + up.dropLast())
    }

    private func minAreaQuad(_ hull: [(Int, Int)]) -> [Float] {
        var best: [Float] = [], bestArea = Double.infinity
        for i in 0..<hull.count {
            let a = hull[i], b = hull[(i + 1) % hull.count]
            var ux = Double(b.0 - a.0), uy = Double(b.1 - a.1)
            let len = (ux * ux + uy * uy).squareRoot()
            if len == 0 { continue }
            ux /= len; uy /= len
            var u0 = Double.infinity, u1 = -Double.infinity, v0 = Double.infinity, v1 = -Double.infinity
            for q in hull {
                let u = Double(q.0) * ux + Double(q.1) * uy, v = -Double(q.0) * uy + Double(q.1) * ux
                u0 = min(u0, u); u1 = max(u1, u); v0 = min(v0, v); v1 = max(v1, v)
            }
            let area = (u1 - u0) * (v1 - v0)
            if area < bestArea {
                bestArea = area
                let c = [(u0, v0), (u1, v0), (u1, v1), (u0, v1)].map { (u, v) in (u * ux - v * uy, u * uy + v * ux) }
                best = c.flatMap { [Float($0.0), Float($0.1)] }
            }
        }
        return best
    }
}
