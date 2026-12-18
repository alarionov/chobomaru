// Reading order shared by both engines: rows top to bottom in de-skewed coordinates,
// left to right within a row (receipts_tool.ocr.reading_order).
import Foundation

struct OLine {
    var text: String
    var poly: [Float]       // TL, TR, BR, BL (x, y) in the processed image
    var score: Double
    var detScore: Double
    var row: Int = 0
}

private func median(_ v: [Double]) -> Double {
    let s = v.sorted(), m = s.count / 2
    return s.count % 2 == 1 ? s[m] : (s[m - 1] + s[m]) / 2
}

private func norm(_ x: Double, _ y: Double) -> Double { (x * x + y * y).squareRoot() }

func readingOrder(_ lines: [OLine]) -> ([OLine], Double) {
    if lines.isEmpty { return (lines, 0) }
    var angs: [Double] = []
    for ln in lines {
        let p = ln.poly.map(Double.init)
        let tx = p[2] - p[0], ty = p[3] - p[1]
        let hgt = norm(p[6] - p[0], p[7] - p[1])
        if norm(tx, ty) > 2.5 * max(hgt, 1) { angs.append(atan2(ty, tx)) }
    }
    let a = min(0.3, max(-0.3, angs.isEmpty ? 0 : median(angs)))
    let ux = cos(a), uy = sin(a), nx = -sin(a), ny = cos(a)
    struct It { let nc: Double; let uc: Double; let h: Double; let i: Int }
    let items = lines.enumerated().map { (i, ln) -> It in
        let p = ln.poly.map(Double.init)
        let cx = (p[0] + p[2] + p[4] + p[6]) / 4, cy = (p[1] + p[3] + p[5] + p[7]) / 4
        let h = max(1, (norm(p[6] - p[0], p[7] - p[1]) + norm(p[4] - p[2], p[5] - p[3])) / 2)
        return It(nc: nx * cx + ny * cy, uc: ux * cx + uy * cy, h: h, i: i)
    }.enumerated().sorted { $0.element.nc != $1.element.nc ? $0.element.nc < $1.element.nc : $0.offset < $1.offset }
        .map { $0.element }
    var rows: [[It]] = []
    for it in items {
        if let r = rows.last {
            let ry = r.reduce(0) { $0 + $1.nc } / Double(r.count)
            let rh = median(r.map { $0.h })
            if abs(it.nc - ry) < 0.5 * min(rh, it.h) + 0.1 * max(rh, it.h) { rows[rows.count - 1].append(it); continue }
        }
        rows.append([it])
    }
    var out: [OLine] = []
    for (ri, r) in rows.enumerated() {
        for it in r.enumerated().sorted(by: { $0.element.uc != $1.element.uc ? $0.element.uc < $1.element.uc : $0.offset < $1.offset }) {
            var ln = lines[it.element.i]
            ln.row = ri
            out.append(ln)
        }
    }
    return (out, a * 180 / .pi)
}

/// Python round(x, n) (half to even on the decimal value; close enough for reporting).
func rnd(_ x: Double, _ n: Int) -> Double {
    guard x.isFinite else { return x }
    let f = pow(10.0, Double(n))
    return (x * f).rounded(.toNearestOrEven) / f
}

func boxOf(_ q: [Float]) -> [Int] {
    let xs = [q[0], q[2], q[4], q[6]], ys = [q[1], q[3], q[5], q[7]]
    return [Int(xs.min()!), Int(ys.min()!), Int(xs.max()!.rounded(.up)), Int(ys.max()!.rounded(.up))]
}
