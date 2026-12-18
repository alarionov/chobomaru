// Image operations for the PP-OCR port, without OpenCV. Each mirrors the OpenCV call that
// receipts-tool/src/receipts_tool/ocr.py uses (resize INTER_LINEAR / INTER_AREA, warpPerspective
// INTER_CUBIC + BORDER_REPLICATE, rot90, flip, findContours + minAreaRect, fillPoly + mean).
// Pixels are 8-bit, 3 channels, interleaved BGR (as OpenCV/PaddleOCR).
import CoreGraphics
import Foundation
import ImageIO

public struct Img {
    public var w: Int
    public var h: Int
    public var px: [UInt8]   // h * w * 3, BGR

    public init(w: Int, h: Int, px: [UInt8]) { self.w = w; self.h = h; self.px = px }
    init(w: Int, h: Int) { self.w = w; self.h = h; px = [UInt8](repeating: 0, count: w * h * 3) }
}

enum OcrError: Error, CustomStringConvertible {
    case decode(String), ort(String), model(String)
    var description: String {
        switch self {
        case .decode(let s): return "decode: \(s)"
        case .ort(let s): return "onnxruntime: \(s)"
        case .model(let s): return "model: \(s)"
        }
    }
}

// MARK: - decoding

/// Decodes an image file to BGR in its stored pixel orientation; returns the EXIF orientation (1-8) too.
func decodeImage(path: String) throws -> (Img, Int) {
    guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
          let cg = CGImageSourceCreateImageAtIndex(src, 0, [kCGImageSourceShouldCache: false] as CFDictionary)
    else { throw OcrError.decode("cannot decode \(path)") }
    let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]
    let orient = (props?[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
    let w = cg.width, h = cg.height
    // Draw into RGBA8 in the image's own RGB colour space (no colour conversion), like libjpeg/PIL.
    let cs = (cg.colorSpace?.model == .rgb ? cg.colorSpace : nil) ?? CGColorSpace(name: CGColorSpace.sRGB)!
    var rgba = [UInt8](repeating: 0, count: w * h * 4)
    let ok = rgba.withUnsafeMutableBytes { buf -> Bool in
        guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: cs, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
        ctx.interpolationQuality = .none
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        return true
    }
    if !ok { throw OcrError.decode("cannot draw \(path)") }
    var out = Img(w: w, h: h)
    rgba.withUnsafeBufferPointer { s in
        out.px.withUnsafeMutableBufferPointer { d in
            for i in 0..<(w * h) {
                d[i * 3] = s[i * 4 + 2]; d[i * 3 + 1] = s[i * 4 + 1]; d[i * 3 + 2] = s[i * 4]
            }
        }
    }
    return (out, orient)
}

/// Writes `img` as a baseline JPEG (sRGB, no metadata: no EXIF, no GPS; orientation 1) to `path`, atomically.
func writeJpeg(_ img: Img, path: String, quality: Double) throws {
    var rgba = [UInt8](repeating: 255, count: img.w * img.h * 4)
    img.px.withUnsafeBufferPointer { s in
        rgba.withUnsafeMutableBufferPointer { d in
            for i in 0..<(img.w * img.h) {
                d[i * 4] = s[i * 3 + 2]; d[i * 4 + 1] = s[i * 3 + 1]; d[i * 4 + 2] = s[i * 3]
            }
        }
    }
    let cs = CGColorSpace(name: CGColorSpace.sRGB)!
    guard let provider = CGDataProvider(data: Data(rgba) as CFData),
          let cg = CGImage(width: img.w, height: img.h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: img.w * 4, space: cs,
                           bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: provider,
                           decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    else { throw OcrError.decode("cannot make an image of \(img.w)x\(img.h)") }
    let tmp = path + ".tmp"
    guard let dst = CGImageDestinationCreateWithURL(URL(fileURLWithPath: tmp) as CFURL, "public.jpeg" as CFString, 1, nil)
    else { throw OcrError.decode("cannot write \(tmp)") }
    CGImageDestinationAddImage(dst, cg, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
    if !CGImageDestinationFinalize(dst) { try? FileManager.default.removeItem(atPath: tmp); throw OcrError.decode("cannot encode \(path)") }
    if FileManager.default.fileExists(atPath: path) { try FileManager.default.removeItem(atPath: path) }
    try FileManager.default.moveItem(atPath: tmp, toPath: path)
}

/// Makes the image upright as a gallery shows it (EXIF orientation 1-8).
func applyExif(_ img: Img, _ o: Int) -> Img {
    switch o {
    case 2: return flip(img, horizontal: true, vertical: false)
    case 3: return rot90(img, k: 2)
    case 4: return flip(img, horizontal: false, vertical: true)
    case 5: return transpose(img)
    case 6: return rot90(img, k: 3)        // 90 clockwise
    case 7: return flip(transpose(img), horizontal: true, vertical: true)
    case 8: return rot90(img, k: 1)        // 90 counter-clockwise
    default: return img
    }
}

// MARK: - geometry of whole images

/// np.rot90(img, k): counter-clockwise by 90*k degrees.
func rot90(_ a: Img, k: Int) -> Img {
    let k = ((k % 4) + 4) % 4
    if k == 0 { return a }
    let (nw, nh) = k == 2 ? (a.w, a.h) : (a.h, a.w)
    var o = Img(w: nw, h: nh)
    a.px.withUnsafeBufferPointer { s in
        o.px.withUnsafeMutableBufferPointer { d in
            for y in 0..<nh {
                for x in 0..<nw {
                    let sx: Int, sy: Int
                    switch k {
                    case 1: sx = a.w - 1 - y; sy = x          // CCW 90
                    case 2: sx = a.w - 1 - x; sy = a.h - 1 - y
                    default: sx = y; sy = a.h - 1 - x         // CCW 270 = CW 90
                    }
                    let si = (sy * a.w + sx) * 3, di = (y * nw + x) * 3
                    d[di] = s[si]; d[di + 1] = s[si + 1]; d[di + 2] = s[si + 2]
                }
            }
        }
    }
    return o
}

func flip(_ a: Img, horizontal: Bool, vertical: Bool) -> Img {
    var o = Img(w: a.w, h: a.h)
    for y in 0..<a.h {
        for x in 0..<a.w {
            let sx = horizontal ? a.w - 1 - x : x, sy = vertical ? a.h - 1 - y : y
            let si = (sy * a.w + sx) * 3, di = (y * a.w + x) * 3
            o.px[di] = a.px[si]; o.px[di + 1] = a.px[si + 1]; o.px[di + 2] = a.px[si + 2]
        }
    }
    return o
}

func transpose(_ a: Img) -> Img {
    var o = Img(w: a.h, h: a.w)
    for y in 0..<o.h {
        for x in 0..<o.w {
            let si = (x * a.w + y) * 3, di = (y * o.w + x) * 3
            o.px[di] = a.px[si]; o.px[di + 1] = a.px[si + 1]; o.px[di + 2] = a.px[si + 2]
        }
    }
    return o
}

func crop(_ a: Img, x0: Int, y0: Int, w: Int, h: Int) -> Img {
    var o = Img(w: w, h: h)
    for y in 0..<h {
        let s = ((y0 + y) * a.w + x0) * 3
        o.px.replaceSubrange((y * w * 3)..<((y + 1) * w * 3), with: a.px[s..<(s + w * 3)])
    }
    return o
}

@inline(__always) private func sat(_ v: Float) -> UInt8 {
    let r = v.rounded(.toNearestOrEven)
    return r <= 0 ? 0 : (r >= 255 ? 255 : UInt8(r))
}

// MARK: - resize

/// cv2.resize INTER_LINEAR (half-pixel centres, edge clamp).
func resizeLinear(_ a: Img, _ nw: Int, _ nh: Int) -> Img {
    if nw == a.w && nh == a.h { return a }
    var o = Img(w: nw, h: nh)
    let sx = Float(a.w) / Float(nw), sy = Float(a.h) / Float(nh)
    var xi0 = [Int](repeating: 0, count: nw), xi1 = xi0, xf = [Float](repeating: 0, count: nw)
    for x in 0..<nw {
        var f = (Float(x) + 0.5) * sx - 0.5
        var i = Int(f.rounded(.down))
        f -= Float(i)
        if i < 0 { i = 0; f = 0 }
        if i >= a.w - 1 { i = a.w - 1; f = 0 }
        xi0[x] = i; xi1[x] = min(i + 1, a.w - 1); xf[x] = f
    }
    a.px.withUnsafeBufferPointer { s in
        o.px.withUnsafeMutableBufferPointer { d in
            for y in 0..<nh {
                var f = (Float(y) + 0.5) * sy - 0.5
                var j = Int(f.rounded(.down))
                f -= Float(j)
                if j < 0 { j = 0; f = 0 }
                if j >= a.h - 1 { j = a.h - 1; f = 0 }
                let j1 = min(j + 1, a.h - 1)
                let r0 = j * a.w * 3, r1 = j1 * a.w * 3
                for x in 0..<nw {
                    let a0 = xi0[x] * 3, a1 = xi1[x] * 3, fx = xf[x]
                    for c in 0..<3 {
                        let top = Float(s[r0 + a0 + c]) * (1 - fx) + Float(s[r0 + a1 + c]) * fx
                        let bot = Float(s[r1 + a0 + c]) * (1 - fx) + Float(s[r1 + a1 + c]) * fx
                        d[(y * nw + x) * 3 + c] = sat(top * (1 - f) + bot * f)
                    }
                }
            }
        }
    }
    return o
}

/// cv2.resize INTER_AREA for downscaling: each output pixel is the area-weighted mean of the
/// source pixels it covers (separable: rows, then columns).
func resizeArea(_ a: Img, _ nw: Int, _ nh: Int) -> Img {
    if nw >= a.w || nh >= a.h { return resizeLinear(a, nw, nh) }
    func weights(_ n: Int, _ m: Int) -> [[(Int, Float)]] {
        let s = Double(n) / Double(m)
        return (0..<m).map { i in
            let f0 = Double(i) * s, f1 = Double(i + 1) * s
            var r: [(Int, Float)] = []
            var k = Int(f0.rounded(.down))
            while Double(k) < f1 && k < n {
                let w = min(f1, Double(k + 1)) - max(f0, Double(k))
                if w > 1e-9 { r.append((k, Float(w / s))) }
                k += 1
            }
            return r
        }
    }
    let wx = weights(a.w, nw), wy = weights(a.h, nh)
    // horizontal pass into float rows
    var tmp = [Float](repeating: 0, count: a.h * nw * 3)
    a.px.withUnsafeBufferPointer { s in
        tmp.withUnsafeMutableBufferPointer { t in
            for y in 0..<a.h {
                let r = y * a.w * 3
                for x in 0..<nw {
                    var acc: (Float, Float, Float) = (0, 0, 0)
                    for (k, w) in wx[x] {
                        acc.0 += Float(s[r + k * 3]) * w; acc.1 += Float(s[r + k * 3 + 1]) * w; acc.2 += Float(s[r + k * 3 + 2]) * w
                    }
                    let o = (y * nw + x) * 3
                    t[o] = acc.0; t[o + 1] = acc.1; t[o + 2] = acc.2
                }
            }
        }
    }
    var o = Img(w: nw, h: nh)
    tmp.withUnsafeBufferPointer { t in
        o.px.withUnsafeMutableBufferPointer { d in
            for y in 0..<nh {
                for x in 0..<nw {
                    var acc: (Float, Float, Float) = (0, 0, 0)
                    for (k, w) in wy[y] {
                        let i = (k * nw + x) * 3
                        acc.0 += t[i] * w; acc.1 += t[i + 1] * w; acc.2 += t[i + 2] * w
                    }
                    let i = (y * nw + x) * 3
                    d[i] = sat(acc.0); d[i + 1] = sat(acc.1); d[i + 2] = sat(acc.2)
                }
            }
        }
    }
    return o
}

// MARK: - perspective crop

/// 3x3 homography mapping src[i] -> dst[i] (cv2.getPerspectiveTransform).
func perspectiveTransform(_ src: [(Double, Double)], _ dst: [(Double, Double)]) -> [Double] {
    var m = [[Double]](repeating: [Double](repeating: 0, count: 9), count: 8)
    for i in 0..<4 {
        let (x, y) = src[i], (u, v) = dst[i]
        m[i] = [x, y, 1, 0, 0, 0, -x * u, -y * u, u]
        m[i + 4] = [0, 0, 0, x, y, 1, -x * v, -y * v, v]
    }
    // Gaussian elimination with partial pivoting
    for c in 0..<8 {
        var p = c
        for r in c..<8 where abs(m[r][c]) > abs(m[p][c]) { p = r }
        m.swapAt(c, p)
        let d = m[c][c]
        if abs(d) < 1e-12 { continue }
        for k in c..<9 { m[c][k] /= d }
        for r in 0..<8 where r != c {
            let f = m[r][c]
            if f != 0 { for k in c..<9 { m[r][k] -= f * m[c][k] } }
        }
    }
    return (0..<8).map { m[$0][8] } + [1]
}

func invert3(_ a: [Double]) -> [Double] {
    let det = a[0] * (a[4] * a[8] - a[5] * a[7]) - a[1] * (a[3] * a[8] - a[5] * a[6]) + a[2] * (a[3] * a[7] - a[4] * a[6])
    let i = 1 / det
    return [(a[4] * a[8] - a[5] * a[7]) * i, (a[2] * a[7] - a[1] * a[8]) * i, (a[1] * a[5] - a[2] * a[4]) * i,
            (a[5] * a[6] - a[3] * a[8]) * i, (a[0] * a[8] - a[2] * a[6]) * i, (a[2] * a[3] - a[0] * a[5]) * i,
            (a[3] * a[7] - a[4] * a[6]) * i, (a[1] * a[6] - a[0] * a[7]) * i, (a[0] * a[4] - a[1] * a[3]) * i]
}

@inline(__always) private func cubicW(_ t: Float) -> (Float, Float, Float, Float) {
    let A: Float = -0.75   // OpenCV's bicubic coefficient
    let w0 = ((A * (t + 1) - 5 * A) * (t + 1) + 8 * A) * (t + 1) - 4 * A
    let w1 = ((A + 2) * t - (A + 3)) * t * t + 1
    let w2 = ((A + 2) * (1 - t) - (A + 3)) * (1 - t) * (1 - t) + 1
    return (w0, w1, w2, 1 - w0 - w1 - w2)
}

/// cv2.warpPerspective(img, M(src quad -> w x h rect), INTER_CUBIC, BORDER_REPLICATE).
func warpQuad(_ a: Img, quad: [Float], w: Int, h: Int) -> Img {
    let src = (0..<4).map { (Double(quad[2 * $0]), Double(quad[2 * $0 + 1])) }
    let dst: [(Double, Double)] = [(0, 0), (Double(w), 0), (Double(w), Double(h)), (0, Double(h))]
    let inv = invert3(perspectiveTransform(src, dst))
    var o = Img(w: w, h: h)
    a.px.withUnsafeBufferPointer { s in
        o.px.withUnsafeMutableBufferPointer { d in
            for y in 0..<h {
                for x in 0..<w {
                    let X = Double(x), Y = Double(y)
                    let z = inv[6] * X + inv[7] * Y + inv[8]
                    let fx = Float((inv[0] * X + inv[1] * Y + inv[2]) / z)
                    let fy = Float((inv[3] * X + inv[4] * Y + inv[5]) / z)
                    let ix = Int(fx.rounded(.down)), iy = Int(fy.rounded(.down))
                    let wx = cubicW(fx - Float(ix)), wy = cubicW(fy - Float(iy))
                    let wxs = [wx.0, wx.1, wx.2, wx.3], wys = [wy.0, wy.1, wy.2, wy.3]
                    var acc: (Float, Float, Float) = (0, 0, 0)
                    for j in 0..<4 {
                        let yy = min(max(iy - 1 + j, 0), a.h - 1)
                        var row: (Float, Float, Float) = (0, 0, 0)
                        for i in 0..<4 {
                            let xx = min(max(ix - 1 + i, 0), a.w - 1)
                            let p = (yy * a.w + xx) * 3
                            row.0 += Float(s[p]) * wxs[i]; row.1 += Float(s[p + 1]) * wxs[i]; row.2 += Float(s[p + 2]) * wxs[i]
                        }
                        acc.0 += row.0 * wys[j]; acc.1 += row.1 * wys[j]; acc.2 += row.2 * wys[j]
                    }
                    let di = (y * w + x) * 3
                    d[di] = sat(acc.0); d[di + 1] = sat(acc.1); d[di + 2] = sat(acc.2)
                }
            }
        }
    }
    return o
}

// MARK: - DB post-processing helpers

struct RotRect { var cx: Double; var cy: Double; var w: Double; var h: Double; var ux: Double; var uy: Double }

/// Corners of a rotated rect (centre, size along unit axis u and its normal).
func boxPoints(_ r: RotRect) -> [Float] {
    let vx = -r.uy, vy = r.ux
    let hw = r.w / 2, hh = r.h / 2
    let pts = [(-hw, -hh), (hw, -hh), (hw, hh), (-hw, hh)].map { (a, b) in
        (r.cx + a * r.ux + b * vx, r.cy + a * r.uy + b * vy)
    }
    return pts.flatMap { [Float($0.0), Float($0.1)] }
}

/// PaddleOCR get_mini_boxes order: TL, TR, BR, BL.
func orderQuad(_ p: [Float]) -> [Float] {
    var pts: [(x: Float, y: Float, i: Int)] = []
    for k in 0..<4 { pts.append((x: p[2 * k], y: p[2 * k + 1], i: k)) }
    pts.sort { (a: (x: Float, y: Float, i: Int), b: (x: Float, y: Float, i: Int)) -> Bool in
        a.x != b.x ? a.x < b.x : a.i < b.i
    }
    let l0 = pts[0].y <= pts[1].y ? pts[0] : pts[1], l1 = pts[0].y <= pts[1].y ? pts[1] : pts[0]
    let r0 = pts[2].y <= pts[3].y ? pts[2] : pts[3], r1 = pts[2].y <= pts[3].y ? pts[3] : pts[2]
    return [l0.x, l0.y, r0.x, r0.y, r1.x, r1.y, l1.x, l1.y]
}

/// Convex hull (Andrew's monotone chain) of integer points.
func convexHull(_ pts: [(Int, Int)]) -> [(Int, Int)] {
    let p = pts.sorted { $0.0 != $1.0 ? $0.0 < $1.0 : $0.1 < $1.1 }
    if p.count < 3 { return p }
    func cross(_ o: (Int, Int), _ a: (Int, Int), _ b: (Int, Int)) -> Int {
        (a.0 - o.0) * (b.1 - o.1) - (a.1 - o.1) * (b.0 - o.0)
    }
    var lower: [(Int, Int)] = [], upper: [(Int, Int)] = []
    for q in p {
        while lower.count >= 2 && cross(lower[lower.count - 2], lower[lower.count - 1], q) <= 0 { lower.removeLast() }
        lower.append(q)
    }
    for q in p.reversed() {
        while upper.count >= 2 && cross(upper[upper.count - 2], upper[upper.count - 1], q) <= 0 { upper.removeLast() }
        upper.append(q)
    }
    return Array(lower.dropLast() + upper.dropLast())
}

/// cv2.minAreaRect on the hull (rotating calipers: the best rectangle has one side on a hull edge).
func minAreaRect(_ hull: [(Int, Int)]) -> RotRect {
    if hull.count == 1 { return RotRect(cx: Double(hull[0].0), cy: Double(hull[0].1), w: 0, h: 0, ux: 1, uy: 0) }
    var best: RotRect? = nil
    var bestArea = Double.infinity
    let n = hull.count
    for i in 0..<n {
        let a = hull[i], b = hull[(i + 1) % n]
        var ux = Double(b.0 - a.0), uy = Double(b.1 - a.1)
        let len = (ux * ux + uy * uy).squareRoot()
        if len == 0 { continue }
        ux /= len; uy /= len
        var minU = Double.infinity, maxU = -Double.infinity, minV = Double.infinity, maxV = -Double.infinity
        for q in hull {
            let x = Double(q.0), y = Double(q.1)
            let u = x * ux + y * uy, v = -x * uy + y * ux
            minU = min(minU, u); maxU = max(maxU, u); minV = min(minV, v); maxV = max(maxV, v)
        }
        let area = (maxU - minU) * (maxV - minV)
        if area < bestArea - 1e-9 {
            bestArea = area
            let cu = (minU + maxU) / 2, cv = (minV + maxV) / 2
            best = RotRect(cx: cu * ux - cv * uy, cy: cu * uy + cv * ux, w: maxU - minU, h: maxV - minV, ux: ux, uy: uy)
        }
    }
    return best!
}

/// cv2.fillPoly(mask, int quad) + cv2.mean(pred, mask) over the quad's bounding box.
func polyMean(_ pred: UnsafeBufferPointer<Float>, w: Int, h: Int, quad: [Float]) -> Double {
    let xs = [quad[0], quad[2], quad[4], quad[6]], ys = [quad[1], quad[3], quad[5], quad[7]]
    let xmin = max(0, min(Int(xs.min()!.rounded(.down)), w - 1)), xmax = max(0, min(Int(xs.max()!.rounded(.up)), w - 1))
    let ymin = max(0, min(Int(ys.min()!.rounded(.down)), h - 1)), ymax = max(0, min(Int(ys.max()!.rounded(.up)), h - 1))
    // integer vertices relative to the box, as the Python code passes them to fillPoly
    let vx = xs.map { Double(Int($0 - Float(xmin))) }, vy = ys.map { Double(Int($0 - Float(ymin))) }
    var sum = 0.0, cnt = 0
    for yy in 0...(ymax - ymin) {
        let y = Double(yy)
        var lo = Double.infinity, hi = -Double.infinity
        for k in 0..<4 {
            let x0 = vx[k], y0 = vy[k], x1 = vx[(k + 1) % 4], y1 = vy[(k + 1) % 4]
            if (y0 <= y && y <= y1) || (y1 <= y && y <= y0) {
                if y0 == y1 { lo = min(lo, min(x0, x1)); hi = max(hi, max(x0, x1)) }
                else { let x = x0 + (y - y0) * (x1 - x0) / (y1 - y0); lo = min(lo, x); hi = max(hi, x) }
            }
        }
        if lo > hi { continue }
        let a = max(0, Int(lo.rounded(.toNearestOrEven))), b = min(xmax - xmin, Int(hi.rounded(.toNearestOrEven)))
        if a > b { continue }
        for xx in a...b { sum += Double(pred[(ymin + yy) * w + xmin + xx]); cnt += 1 }
    }
    return cnt > 0 ? sum / Double(cnt) : 0
}
