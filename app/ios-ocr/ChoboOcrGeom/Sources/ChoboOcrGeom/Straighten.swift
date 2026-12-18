// Straightening a tilted receipt from its text-box geometry, before recognition (no extra model).
// Swift port of eval/experiments/ocr-orientation/orient/geom.py (line_axis_deg, rotate_expand_m,
// crop_to_points, rot90_points) and orient/stepa.py (_crop_box: margin = 3 median box heights).
// Measured there (164 real receipts, full pipeline): a 15-90 deg tilt drops receipts passing the checks
// 108 -> 36, a 3-15 deg tilt 108 -> 97; straightening restores 108 and 107.
//
// Angles: degrees, image coordinates (y down). A text line's angle is atan2(dy, dx) of its long edge, so a
// line sloping down to the right has a POSITIVE angle (clockwise on screen). rotateExpand(w, h, a) turns
// the image COUNTER-clockwise by a (cv2 convention), so rotating by the measured axis angle undoes it.
// Quads: 8 floats, TL, TR, BR, BL (x, y), as the detector returns them.
import Foundation

public enum Straighten {
    /// "Long box" rule (as receipts-tool reading_order and ocr-real rowjoin): long edge > 2.5 x short edge.
    public static let longRatio = 2.5
    /// Straighten only beyond this many degrees (no clamp on the angle itself).
    public static let threshDeg = 5.0
    /// Crop margin around the text boxes, in median box heights (stepa._crop_box).
    public static let marginBoxHeights = 3.0
    /// Grey fill of the canvas a rotation adds (geom.rotate_expand default).
    public static let fill: UInt8 = 128

    // MARK: - text-line axis

    /// Long-edge direction (radians, in (-pi/2, pi/2]) of each quad: the text-line axis, sign-free.
    public static func edgeAngles(_ quads: [[Float]], longOnly: Bool = true) -> [Double] {
        var out: [Double] = []
        for q in quads where q.count >= 8 {
            let p = q.map(Double.init)
            let top = hypot(p[2] - p[0], p[3] - p[1]), side = hypot(p[6] - p[0], p[7] - p[1])
            let dx, dy, lng, sht: Double
            if top >= side { (dx, dy, lng, sht) = (p[2] - p[0], p[3] - p[1], top, side) }
            else { (dx, dy, lng, sht) = (p[6] - p[0], p[7] - p[1], side, top) }
            if longOnly && lng <= longRatio * max(sht, 1.0) { continue }
            var a = atan2(dy, dx)
            if a <= -Double.pi / 2 { a += Double.pi } else if a > Double.pi / 2 { a -= Double.pi }
            out.append(a)
        }
        return out
    }

    static func median(_ xs: [Double]) -> Double {
        let s = xs.sorted(), n = s.count
        if n == 0 { return 0 }
        return n % 2 == 1 ? s[n / 2] : (s[n / 2 - 1] + s[n / 2]) / 2
    }

    /// Median of axial angles (defined modulo `period`) around their circular mean, in (-period/2, period/2].
    public static func axialMedian(_ angs: [Double], period: Double = Double.pi) -> Double {
        if angs.isEmpty { return 0 }
        let k = 2 * Double.pi / period
        var ss = 0.0, cs = 0.0
        for a in angs { ss += sin(k * a); cs += cos(k * a) }
        let m = atan2(ss, cs) / k
        let d = angs.map { atan2(sin(k * ($0 - m)), cos(k * ($0 - m))) / k }
        var r = m + median(d)
        while r <= -period / 2 { r += period }
        while r > period / 2 { r -= period }
        return r
    }

    /// (angle of the text lines modulo 180 in (-90, 90], number of long boxes used). Falls back to all boxes.
    public static func lineAxisDeg(_ quads: [[Float]]) -> (deg: Double, longBoxes: Int) {
        var a = edgeAngles(quads)
        let n = a.count
        if a.isEmpty { a = edgeAngles(quads, longOnly: false) }
        return (axialMedian(a) * 180 / Double.pi, n)
    }

    /// Deviation from the nearest multiple of 90 degrees, in (-45, 45].
    public static func skewFromNearestAxis(_ deg: Double) -> Double {
        let r = pyMod(deg + 45, 90) - 45
        return r == -45 ? 45 : r
    }

    /// Python's % (result has the sign of the divisor).
    static func pyMod(_ a: Double, _ b: Double) -> Double {
        let r = fmod(a, b)
        return r != 0 && (r < 0) != (b < 0) ? r + b : r
    }

    // MARK: - rotation with canvas expansion

    /// A 2x3 affine map [a b c; d e f]: (x, y) -> (a x + b y + c, d x + e y + f).
    public struct Affine: Equatable {
        public var m: [Double]
        public init(_ m: [Double]) { self.m = m }
        public func apply(_ x: Double, _ y: Double) -> (Double, Double) {
            (m[0] * x + m[1] * y + m[2], m[3] * x + m[4] * y + m[5])
        }
        public var inverse: Affine {
            let det = m[0] * m[4] - m[1] * m[3]
            let a = m[4] / det, b = -m[1] / det, d = -m[3] / det, e = m[0] / det
            return Affine([a, b, -(a * m[2] + b * m[5]), d, e, -(d * m[2] + e * m[5])])
        }
    }

    /// geom.rotate_expand_m: cv2.getRotationMatrix2D((w/2, h/2), deg, 1) shifted onto a canvas grown to hold
    /// the whole image. Returns the map from source to canvas pixels and the canvas size.
    public static func rotateExpand(w: Int, h: Int, deg: Double) -> (Affine, Int, Int) {
        let r = deg * Double.pi / 180
        let al = cos(r), be = sin(r)
        let cx = Double(w) / 2, cy = Double(h) / 2
        var m = [al, be, (1 - al) * cx - be * cy, -be, al, be * cx + (1 - al) * cy]
        let c = abs(m[0]), s = abs(m[1])
        let nw = Int((Double(h) * s + Double(w) * c).rounded(.up)), nh = Int((Double(h) * c + Double(w) * s).rounded(.up))
        m[2] += Double(nw) / 2 - Double(w) / 2
        m[5] += Double(nh) / 2 - Double(h) / 2
        return (Affine(m), nw, nh)
    }

    /// The exact quarter turn rotate_expand takes instead of an interpolating warp (np.rot90 k), or nil.
    public static func quarterTurns(_ deg: Double) -> Int? {
        let q = pyMod(deg, 360)
        let rq = q.rounded()
        if abs(q - rq) < 1e-9 && Int(rq) % 90 == 0 { return (Int(rq) / 90) % 4 }
        return nil
    }

    /// geom.rot90_points: points of a W x H image mapped into np.rot90(img, k) (counter-clockwise k quarter turns).
    public static func rot90Points(_ pts: [(Double, Double)], k: Int, w: Int, h: Int) -> [(Double, Double)] {
        var out = pts, W = Double(w), H = Double(h)
        for _ in 0..<(((k % 4) + 4) % 4) {
            out = out.map { ($0.1, W - $0.0) }
            swap(&W, &H)
        }
        return out
    }

    // MARK: - crop to the text

    /// 3 x the median short side of the quads (stepa._crop_box: hs[len // 2], the upper median).
    public static func margin(_ quads: [[Float]]) -> Double {
        let hs = quads.map { q -> Double in
            let p = q.map(Double.init)
            return min(hypot(p[2] - p[0], p[3] - p[1]), hypot(p[6] - p[0], p[7] - p[1]))
        }.sorted()
        return hs.isEmpty ? 0 : marginBoxHeights * hs[hs.count / 2]
    }

    /// geom.crop_to_points: the bounding box of pts grown by margin pixels, clipped to w x h;
    /// (x0, y0, x1, y1) with x1, y1 exclusive (Python int() truncation, as the reference).
    public static func cropRect(_ pts: [(Double, Double)], margin: Double, w: Int, h: Int) -> (Int, Int, Int, Int) {
        let xs = pts.map { $0.0 }, ys = pts.map { $0.1 }
        let x0 = max(0, Int(xs.min()! - margin)), x1 = min(w, Int(xs.max()! + margin) + 1)
        let y0 = max(0, Int(ys.min()! - margin)), y1 = min(h, Int(ys.max()! + margin) + 1)
        return (x0, y0, x1, y1)
    }

    // MARK: - the plan

    /// What straightening does to an image of w x h whose detector found `quads`: rotate counter-clockwise by
    /// `angleDeg` onto a `canvasW` x `canvasH` canvas (`toCanvas`; a quarter turn uses `quarterTurns` instead),
    /// then keep `crop` (x0, y0, x1, y1, exclusive) of that canvas: the text boxes plus `margin`.
    public struct Plan {
        public let angleDeg: Double
        public let longBoxes: Int
        public let toCanvas: Affine?
        public let quarterTurns: Int?
        public let canvasW: Int, canvasH: Int
        public let margin: Double
        public let crop: (x0: Int, y0: Int, x1: Int, y1: Int)
        public var outW: Int { crop.x1 - crop.x0 }
        public var outH: Int { crop.y1 - crop.y0 }

        /// A point of the source image in the straightened, cropped image.
        public func map(_ x: Double, _ y: Double) -> (Double, Double) {
            let p: (Double, Double)
            if let k = quarterTurns { p = rot90Points([(x, y)], k: k, w: srcW, h: srcH)[0] } else { p = toCanvas!.apply(x, y) }
            return (p.0 - Double(crop.x0), p.1 - Double(crop.y0))
        }
        let srcW: Int, srcH: Int
    }

    /// The straightening of a w x h image with these detector quads, or nil when the text is within
    /// `thresh` degrees of level (no change) or there is nothing to measure.
    public static func plan(quads: [[Float]], w: Int, h: Int, thresh: Double = threshDeg) -> Plan? {
        if quads.isEmpty { return nil }
        let (a, n) = lineAxisDeg(quads)
        if abs(a) <= thresh { return nil }
        let pts = quads.flatMap { q in (0..<4).map { (Double(q[2 * $0]), Double(q[2 * $0 + 1])) } }
        let mg = margin(quads)
        if let k = quarterTurns(a) {
            let (cw, ch) = k % 2 == 0 ? (w, h) : (h, w)
            let c = cropRect(rot90Points(pts, k: k, w: w, h: h), margin: mg, w: cw, h: ch)
            if c.2 <= c.0 || c.3 <= c.1 { return nil }
            return Plan(angleDeg: a, longBoxes: n, toCanvas: nil, quarterTurns: k, canvasW: cw, canvasH: ch, margin: mg,
                        crop: (c.0, c.1, c.2, c.3), srcW: w, srcH: h)
        }
        let (m, cw, ch) = rotateExpand(w: w, h: h, deg: a)
        let c = cropRect(pts.map { m.apply($0.0, $0.1) }, margin: mg, w: cw, h: ch)
        if c.2 <= c.0 || c.3 <= c.1 { return nil }
        return Plan(angleDeg: a, longBoxes: n, toCanvas: m, quarterTurns: nil, canvasW: cw, canvasH: ch, margin: mg,
                    crop: (c.0, c.1, c.2, c.3), srcW: w, srcH: h)
    }

    // MARK: - pixels

    /// cv2.warpAffine(INTER_LINEAR, BORDER_CONSTANT = fill) of 3-channel interleaved pixels, restricted to the
    /// plan's crop (the same pixels as warping the whole canvas and cropping, without the canvas).
    /// Quarter turns are not handled here (the caller turns those losslessly).
    public static func warp(_ src: [UInt8], w: Int, h: Int, plan: Plan, fill: UInt8 = fill) -> [UInt8] {
        let inv = plan.toCanvas!.inverse.m
        let ow = plan.outW, oh = plan.outH
        var out = [UInt8](repeating: fill, count: ow * oh * 3)
        let fv = Float(fill)
        src.withUnsafeBufferPointer { s in
            out.withUnsafeMutableBufferPointer { d in
                for y in 0..<oh {
                    let Y = Double(y + plan.crop.y0)
                    for x in 0..<ow {
                        let X = Double(x + plan.crop.x0)
                        let fx = inv[0] * X + inv[1] * Y + inv[2], fy = inv[3] * X + inv[4] * Y + inv[5]
                        let ix = Int(fx.rounded(.down)), iy = Int(fy.rounded(.down))
                        if ix < -1 || iy < -1 || ix >= w || iy >= h { continue }   // all four neighbours outside
                        let ax = Float(fx - Double(ix)), ay = Float(fy - Double(iy))
                        let inX0 = ix >= 0, inX1 = ix + 1 < w, inY0 = iy >= 0, inY1 = iy + 1 < h
                        let di = (y * ow + x) * 3
                        for c in 0..<3 {
                            let p00 = inY0 && inX0 ? Float(s[(iy * w + ix) * 3 + c]) : fv
                            let p01 = inY0 && inX1 ? Float(s[(iy * w + ix + 1) * 3 + c]) : fv
                            let p10 = inY1 && inX0 ? Float(s[((iy + 1) * w + ix) * 3 + c]) : fv
                            let p11 = inY1 && inX1 ? Float(s[((iy + 1) * w + ix + 1) * 3 + c]) : fv
                            let v = (p00 * (1 - ax) + p01 * ax) * (1 - ay) + (p10 * (1 - ax) + p11 * ax) * ay
                            let r = v.rounded(.toNearestOrEven)
                            d[di + c] = r <= 0 ? 0 : (r >= 255 ? 255 : UInt8(r))
                        }
                    }
                }
            }
        }
        return out
    }
}
