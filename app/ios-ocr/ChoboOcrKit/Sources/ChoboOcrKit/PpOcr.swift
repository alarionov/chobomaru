// "ppocr" engine: Swift port of receipts_tool.ocr (PP-OCRv6 small det + small rec, doc and
// textline orientation) on ONNX Runtime's C API. Same parameters as OcrConfig defaults, and the
// same steps as the Android port (PpOcr.kt): EXIF -> doc ori -> DB on strips -> quad crops ->
// textline ori -> CTC (cp932 mask, "※" boost) -> reading order -> coords in the upright image.
//
// Straightening (2026-12-13; not yet in PpOcr.kt): after detection, the median axis angle of the long text
// boxes (ChoboOcrGeom, = eval/experiments/ocr-orientation orient/geom.py, no clamp). Beyond 5 deg the image is
// turned back by it, cropped to the text boxes + 3 median box heights (without the crop the grown canvas
// shrinks the text and lines are lost), the page classifier and detection run once more on that image, and
// recognition reads it. The lines' boxes are then in the STRAIGHTENED image, which is written as a JPEG
// (`straightened.path` in the result) for the app to keep as the photo. Within 5 deg nothing changes.
internal import CChoboOrt   // not re-exported: the Runner needs only ChoboOcrKit
import ChoboOcrGeom
import CryptoKit
import Foundation

public final class PpOcr {
    static let ocrFormat = 1
    static let engineName = "chobo-ios PP-OCRv6 onnxruntime-c"
    static let detModel = "PP-OCRv6_small_det", recModel = "PP-OCRv6_small_rec"
    static let tlModel = "PP-LCNet_x0_25_textline_ori", docModel = "PP-LCNet_x1_0_doc_ori"
    static let modelFiles = ["\(detModel).onnx", "\(recModel).onnx", "\(recModel).chars.txt", "\(docModel).onnx", "\(tlModel).onnx"]
    static let detMaxWidth = 1600, detMinWidth = 960, tileHeight = 1280, tileOverlap = 320
    static let detThresh: Float = 0.3, detBoxThresh = 0.6, detUnclipRatio = 1.5
    static let recBatch = 8
    static let textlineOriThresh: Float = 0.9, docOriThresh = 0.6, minScore = 0.0
    static let symbolBoost: [(String, Float)] = [("※", 20)]
    static let recOutBudget = 48 << 20      // bytes of one recogniser output; split batches beyond it
    static let imnetMean: [Float] = [0.485, 0.456, 0.406], imnetStd: [Float] = [0.229, 0.224, 0.225]
    static let half: [Float] = [0.5, 0.5, 0.5]
    static let straightJpegQuality = 0.92

    let threads: Int
    private var det, rec, tl, doc: OpaquePointer?
    private let chars: [String]
    private let allowed: [Float]
    private let weight: [Float]
    private var models: [String: Any] = [:]
    private let lock = NSLock()

    public init(modelDir: String, threads: Int = 4) throws {
        self.threads = threads
        var err = [CChar](repeating: 0, count: 512)
        if chobo_ort_init(&err, 512) != 0 { throw OcrError.ort(String(cString: err)) }
        let charsPath = "\(modelDir)/\(PpOcr.recModel).chars.txt"
        guard let txt = try? String(contentsOfFile: charsPath, encoding: .utf8) else { throw OcrError.model("missing \(charsPath)") }
        let parts = txt.components(separatedBy: "\n")
        chars = ["<blank>"] + parts.dropLast() + [" "]
        let mask = Cp932Mask.allowed(count: chars.count)
        guard let mask else { throw OcrError.model("character list has \(chars.count) classes; cp932 mask is for \(Cp932Mask.classes)") }
        allowed = mask
        var w = mask
        for (ch, f) in PpOcr.symbolBoost { if let k = chars.firstIndex(of: ch) { w[k] *= f } }
        weight = w
        do {
            det = try open(modelDir, PpOcr.detModel, "det")
            rec = try open(modelDir, PpOcr.recModel, "rec")
            let n = chobo_ort_output_last_dim(rec)
            if n != Int64(chars.count) { throw OcrError.model("\(PpOcr.recModel) has \(n) classes, character list gives \(chars.count)") }
            tl = try open(modelDir, PpOcr.tlModel, "textline_ori")
            doc = try open(modelDir, PpOcr.docModel, "doc_ori")
        } catch {
            close()
            throw error
        }
    }

    deinit { close() }

    public func close() {
        for s in [det, rec, tl, doc] where s != nil { chobo_ort_close(s) }
        det = nil; rec = nil; tl = nil; doc = nil
    }

    public var modelInfo: [String: Any] { models }
    public static var ortVersion: String { String(cString: chobo_ort_version()) }

    private func open(_ dir: String, _ name: String, _ role: String) throws -> OpaquePointer {
        let path = "\(dir)/\(name).onnx"
        guard let data = FileManager.default.contents(atPath: path) else { throw OcrError.model("missing model file \(path)") }
        models[role] = ["name": name, "sha256": SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()]
        var err = [CChar](repeating: 0, count: 512)
        guard let s = chobo_ort_open(path, Int32(threads), &err, 512) else { throw OcrError.ort("\(name): \(String(cString: err))") }
        return s
    }

    // MARK: - inference

    /// Runs `s` on input "x" and hands (data, shape) of the first output to `f`.
    private func infer<T>(_ s: OpaquePointer?, _ x: [Float], _ shape: [Int64], _ f: (UnsafePointer<Float>, [Int]) throws -> T) throws -> T {
        var err = [CChar](repeating: 0, count: 512)
        let v = x.withUnsafeBufferPointer { xb in
            shape.withUnsafeBufferPointer { sb in chobo_ort_run(s, xb.baseAddress, sb.baseAddress, Int32(shape.count), &err, 512) }
        }
        guard let v else { throw OcrError.ort(String(cString: err)) }
        defer { chobo_ort_release(v) }
        var shp = [Int64](repeating: 0, count: 8)
        var nd: Int32 = 0
        guard let p = chobo_ort_value_data(v, &shp, &nd) else { throw OcrError.ort("no output data") }
        return try f(p, shp.prefix(Int(nd)).map { Int($0) })
    }

    /// HWC uint8 BGR -> CHW float at `off`, row stride `outW`; out = (v/255 - mean) / std.
    private func chw(_ m: Img, _ out: inout [Float], _ off: Int, _ outW: Int, outH: Int? = nil, rgb: Bool, _ mean: [Float], _ std: [Float]) {
        let plane = (outH ?? m.h) * outW
        m.px.withUnsafeBufferPointer { px in
            out.withUnsafeMutableBufferPointer { o in
                for c in 0..<3 {
                    let sc = rgb ? 2 - c : c, mu = mean[c], sd = std[c]
                    for y in 0..<m.h {
                        let ob = off + c * plane + y * outW, ib = y * m.w * 3 + sc
                        for x in 0..<m.w { o[ob + x] = (Float(px[ib + x * 3]) / 255 - mu) / sd }
                    }
                }
            }
        }
    }

    // MARK: - full run

    /// `straightenDir`: where a straightened image is written (default `<tmp>/chobo-ocr`); the caller adopts
    /// or deletes it.
    /// `straighten` false: never straightens (v7b reads: plain OCR on the photo, no `straightened`).
    public func run(path: String, straightenDir: String? = nil, straighten: Bool = true) throws -> [String: Any] {
        lock.lock(); defer { lock.unlock() }
        guard det != nil else { throw OcrError.model("closed") }
        let t0 = DispatchTime.now().uptimeNanoseconds
        var timing: [(String, Double)] = []
        let (raw, exif) = try decodeImage(path: path)
        var img = applyExif(raw, exif)
        timing.append(("decode", ms(t0)))
        let bigW = img.w, bigH = img.h

        var t = DispatchTime.now().uptimeNanoseconds
        let (r0, rotP) = try docRotation(img)
        let rot = rotP < PpOcr.docOriThresh ? 0 : r0
        if rot != 0 { img = rot90(img, k: rot / 90) }
        timing.append(("doc_ori", ms(t)))

        t = DispatchTime.now().uptimeNanoseconds
        var (quads, detInfo) = try detect(img)
        timing.append(("det", ms(t)))

        // straightening: the text-line axis of the long boxes, measured on the image the detector saw
        let (axis, longBoxes) = Straighten.lineAxisDeg(quads.map { $0.0 })
        var straight: [String: Any]? = nil
        if straighten, abs(axis) > Straighten.threshDeg, let plan = Straighten.plan(quads: quads.map { $0.0 }, w: img.w, h: img.h) {
            let ts = DispatchTime.now().uptimeNanoseconds
            t = ts
            var s = straightened(img, plan)
            timing.append(("straighten", ms(t)))
            // the page classifier again, on the straight image (as the measured pipeline ran it), then detection
            t = DispatchTime.now().uptimeNanoseconds
            let (r2, p2) = try docRotation(s)
            let rot2 = p2 < PpOcr.docOriThresh ? 0 : r2
            if rot2 != 0 { s = rot90(s, k: rot2 / 90) }
            timing.append(("doc_ori2", ms(t)))
            t = DispatchTime.now().uptimeNanoseconds
            let (q2, info2) = try detect(s)
            timing.append(("det2", ms(t)))
            if !q2.isEmpty {   // nothing found after the turn (never seen): keep the image as it was
                img = s
                quads = q2
                detInfo = info2
                straight = ["angle_deg": rnd(plan.angleDeg, 2), "long_boxes": plan.longBoxes,
                            "canvas": [plan.canvasW, plan.canvasH],
                            "crop": [plan.crop.x0, plan.crop.y0, plan.crop.x1, plan.crop.y1],
                            "margin": rnd(plan.margin, 1), "doc_rotation_after": rot2, "doc_rotation_after_p": p2,
                            "image_size": [s.w, s.h], "added_ms": rnd(ms(ts), 1)]
            }
        }
        var crops = quads.map { cropQuad(img, $0.0) }
        var flips = [Bool](repeating: false, count: crops.count)
        if !crops.isEmpty {
            t = DispatchTime.now().uptimeNanoseconds
            flips = try textlineFlips(crops)
            for i in crops.indices where flips[i] { crops[i] = rot90(crops[i], k: 2) }
            timing.append(("textline_ori", ms(t)))
        }
        t = DispatchTime.now().uptimeNanoseconds
        let texts = crops.isEmpty ? [] : try recognise(crops)
        timing.append(("rec", ms(t)))

        var lines: [OLine] = []
        for i in quads.indices {
            let (text, score) = texts[i]
            if text.trimmingCharacters(in: .whitespaces).isEmpty || score < PpOcr.minScore { continue }
            lines.append(OLine(text: text, poly: quads[i].0, score: rnd(score, 4), detScore: rnd(quads[i].1, 4)))
        }
        let (ordered, skew) = readingOrder(lines)
        // straightened: the boxes stay in the straightened image (the image the app keeps)
        let jl: [[String: Any]] = ordered.map { ln in
            let q = straight != nil ? ln.poly : unrotate(ln.poly, rot, bigW, bigH)
            return ["text": ln.text, "box": boxOf(q),
                    "poly": (0..<4).map { [rnd(Double(q[2 * $0]), 1), rnd(Double(q[2 * $0 + 1]), 1)] },
                    "score": ln.score, "conf": ln.score, "det_score": ln.detScore, "row": ln.row]
        }
        var pre = detInfo
        pre["exif_orientation"] = exif
        pre["doc_rotation"] = rot
        pre["doc_rotation_p"] = rotP
        pre["lines_flipped"] = flips.filter { $0 }.count
        pre["skew_deg"] = rnd(skew, 2)
        pre["line_axis_deg"] = rnd(axis, 2)
        pre["line_axis_long_boxes"] = longBoxes
        var outSize = [bigW, bigH]
        if var st = straight {
            t = DispatchTime.now().uptimeNanoseconds
            let dir = straightenDir ?? (NSTemporaryDirectory() as NSString).appendingPathComponent("chobo-ocr")
            try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            let out = (dir as NSString).appendingPathComponent("straight-\(UUID().uuidString).jpg")
            try writeJpeg(img, path: out, quality: PpOcr.straightJpegQuality)
            timing.append(("straight_jpeg", ms(t)))
            st["path"] = out
            st["added_ms"] = rnd((st["added_ms"] as? Double ?? 0) + ms(t), 1)
            straight = st
            pre["straightened"] = st
            outSize = [img.w, img.h]
        }
        var tm: [String: Any] = [:]
        for (k, v) in timing { tm[k] = rnd(v, 1) }
        let elapsed = rnd(ms(t0), 1)
        let detail: [String: Any] = [
            "ocr_format": PpOcr.ocrFormat,
            "engine": ["name": PpOcr.engineName, "onnxruntime": PpOcr.ortVersion, "threads": threads, "config": config()],
            "models": models,
            "image_size": outSize,
            "source_image_size": [bigW, bigH],
            "preprocess": pre,
            "elapsed_ms": elapsed,
            "timing_ms": tm,
        ]
        var res: [String: Any] = ["engine": "ppocr", "ms": elapsed, "image_size": outSize, "lines": jl, "detail": detail]
        if let st = straight { res["straightened"] = st }
        return res
    }

    /// The plan's turn and crop of `img` (an exact quarter turn is lossless).
    private func straightened(_ img: Img, _ plan: Straighten.Plan) -> Img {
        if let k = plan.quarterTurns {
            let r = rot90(img, k: k)
            return crop(r, x0: plan.crop.x0, y0: plan.crop.y0, w: plan.outW, h: plan.outH)
        }
        return Img(w: plan.outW, h: plan.outH, px: Straighten.warp(img.px, w: img.w, h: img.h, plan: plan))
    }

    private func config() -> [String: Any] {
        ["det_model": PpOcr.detModel, "rec_model": PpOcr.recModel, "threads": threads,
         "use_textline_ori": true, "use_doc_ori": true,
         "det_max_width": PpOcr.detMaxWidth, "det_min_width": PpOcr.detMinWidth,
         "tile_height": PpOcr.tileHeight, "tile_overlap": PpOcr.tileOverlap,
         "det_thresh": Double(PpOcr.detThresh), "det_box_thresh": PpOcr.detBoxThresh,
         "det_unclip_ratio": PpOcr.detUnclipRatio, "rec_batch": PpOcr.recBatch,
         "textline_ori_thresh": Double(PpOcr.textlineOriThresh), "doc_ori_thresh": PpOcr.docOriThresh,
         "min_score": PpOcr.minScore, "mem_arena": false, "charset": "cp932",
         "straighten_thresh_deg": Straighten.threshDeg, "straighten_margin_box_heights": Straighten.marginBoxHeights,
         "symbol_boost": Dictionary(uniqueKeysWithValues: PpOcr.symbolBoost.map { ($0.0, Double($0.1)) })]
    }

    // MARK: - steps

    private func docRotation(_ img: Img) throws -> (Int, Double) {
        let s = 256.0 / Double(min(img.h, img.w))
        let rw = max(224, Int((Double(img.w) * s).rounded(.toNearestOrEven)))
        let rh = max(224, Int((Double(img.h) * s).rounded(.toNearestOrEven)))
        let r = resizeLinear(img, rw, rh)
        let c = crop(r, x0: (rw - 224) / 2, y0: (rh - 224) / 2, w: 224, h: 224)
        var buf = [Float](repeating: 0, count: 3 * 224 * 224)
        chw(c, &buf, 0, 224, rgb: true, PpOcr.imnetMean, PpOcr.imnetStd)
        return try infer(doc, buf, [1, 3, 224, 224]) { p, _ in
            var k = 0
            for i in 1..<4 where p[i] > p[k] { k = i }
            return ([0, 90, 180, 270][k], Double(p[k]))
        }
    }

    private func r32(_ v: Double) -> Int { max(32, Int((v / 32).rounded(.toNearestOrEven)) * 32) }

    private func detect(_ img: Img) throws -> ([([Float], Double)], [String: Any]) {
        let h = img.h, w = img.w
        var s = 1.0
        if w > PpOcr.detMaxWidth { s = Double(PpOcr.detMaxWidth) / Double(w) }
        else if w < PpOcr.detMinWidth { s = min(2.0, Double(PpOcr.detMinWidth) / Double(w)) }
        let sw = r32(Double(w) * s), sh = r32(Double(h) * s)
        let sx = Float(Double(sw) / Double(w)), sy = Float(Double(sh) / Double(h))
        let th = PpOcr.tileHeight, ov = PpOcr.tileOverlap
        var tiles: [(Int, Int)]
        if sh <= th { tiles = [(0, sh)] } else {
            let starts = Array(Set(Array(stride(from: 0, to: sh - th, by: th - ov)) + [sh - th])).sorted()
            tiles = starts.map { ($0, $0 + th) }
        }
        var cuts: [Double] = [0]
        for i in 0..<(tiles.count - 1) { cuts.append(Double(tiles[i + 1].0 + tiles[i].1) / 2) }
        cuts.append(Double(sh))
        let simg = s < 1 ? resizeArea(img, sw, sh) : resizeLinear(img, sw, sh)
        var found: [([Float], Double)] = []
        for (ti, (y0, y1)) in tiles.enumerated() {
            let strip = crop(simg, x0: 0, y0: y0, w: sw, h: y1 - y0)
            var buf = [Float](repeating: 0, count: 3 * (y1 - y0) * sw)
            chw(strip, &buf, 0, sw, rgb: false, PpOcr.imnetMean, PpOcr.imnetStd)
            let boxes = try infer(det, buf, [1, 3, Int64(y1 - y0), Int64(sw)]) { p, shp in
                dbPostprocess(UnsafeBufferPointer(start: p, count: shp[2] * shp[3]), h: shp[2], w: shp[3])
            }
            let c0 = cuts[ti], c1 = cuts[ti + 1]
            for (quad, score) in boxes {
                let cy = Double((quad[1] + quad[3] + quad[5] + quad[7]) / 4 + Float(y0))
                if tiles.count > 1 && !(c0 <= cy && cy < c1) { continue }
                var q = [Float](repeating: 0, count: 8)
                for k in 0..<4 {
                    q[2 * k] = min(max(quad[2 * k] / sx, 0), Float(w))
                    q[2 * k + 1] = min(max((quad[2 * k + 1] + Float(y0)) / sy, 0), Float(h))
                }
                found.append((q, score))
            }
        }
        return (found, ["det_input": [sw, sh], "det_scale": rnd(s, 4), "tiles": tiles.count])
    }

    /// DB probability map -> [(quad TL,TR,BR,BL in map pixels, score)] with the closed-form unclip.
    /// Components are 8-connected foreground regions (the outer contours cv2.findContours returns);
    /// minAreaRect of a contour equals minAreaRect of its convex hull.
    private func dbPostprocess(_ pred: UnsafeBufferPointer<Float>, h: Int, w: Int) -> [([Float], Double)] {
        var label = [Int32](repeating: 0, count: h * w)   // 0 = unvisited/background
        var out: [([Float], Double)] = []
        var stack: [Int] = []
        var nComp = 0
        for start in 0..<(h * w) where label[start] == 0 && pred[start] > PpOcr.detThresh {
            nComp += 1
            label[start] = Int32(nComp)
            stack.append(start)
            // boundary pixels only (their hull equals the region's hull)
            var pts: [(Int, Int)] = []
            while let i = stack.popLast() {
                let y = i / w, x = i % w
                var boundary = x == 0 || y == 0 || x == w - 1 || y == h - 1
                for dy in -1...1 {
                    let yy = y + dy
                    if yy < 0 || yy >= h { continue }
                    for dx in -1...1 where dx != 0 || dy != 0 {
                        let xx = x + dx
                        if xx < 0 || xx >= w { continue }
                        let j = yy * w + xx
                        if pred[j] > PpOcr.detThresh {
                            if label[j] == 0 { label[j] = Int32(nComp); stack.append(j) }
                        } else if dx == 0 || dy == 0 { boundary = true }
                    }
                }
                if boundary { pts.append((x, y)) }
            }
            if nComp > 1000 { continue }
            let rect = minAreaRect(convexHull(pts))
            if min(rect.w, rect.h) < 3 { continue }
            let quad = orderQuad(boxPoints(rect))
            let score = polyMean(pred, w: w, h: h, quad: quad)
            if score < PpOcr.detBoxThresh { continue }
            let d = rect.w * rect.h * PpOcr.detUnclipRatio / (2 * (rect.w + rect.h))
            var g = rect
            g.w += 2 * d; g.h += 2 * d
            if min(g.w, g.h) < 5 { continue }
            out.append((orderQuad(boxPoints(g)), score))
        }
        return out
    }

    private func dist(_ q: [Float], _ a: Int, _ b: Int) -> Float {
        let dx = q[2 * a] - q[2 * b], dy = q[2 * a + 1] - q[2 * b + 1]
        return (dx * dx + dy * dy).squareRoot()
    }

    /// PaddleOCR get_rotate_crop_image; tall crops (h/w >= 1.5) are turned 90 CCW.
    private func cropQuad(_ img: Img, _ q: [Float]) -> Img {
        let w = max(1, Int(max(dist(q, 0, 1), dist(q, 2, 3))))
        let h = max(1, Int(max(dist(q, 0, 3), dist(q, 1, 2))))
        let out = warpQuad(img, quad: q, w: w, h: h)
        return Double(out.h) / Double(out.w) >= 1.5 ? rot90(out, k: 1) : out
    }

    private func textlineFlips(_ crops: [Img]) throws -> [Bool] {
        var flips = [Bool](repeating: false, count: crops.count)
        let per = 3 * 80 * 160
        for b in stride(from: 0, to: crops.count, by: 16) {
            let n = min(16, crops.count - b)
            var buf = [Float](repeating: 0, count: n * per)
            for j in 0..<n { chw(resizeLinear(crops[b + j], 160, 80), &buf, j * per, 160, rgb: true, PpOcr.imnetMean, PpOcr.imnetStd) }
            try infer(tl, buf, [Int64(n), 3, 80, 160]) { p, shp in
                let k = shp[1]
                for j in 0..<n { flips[b + j] = p[j * k + 1] > PpOcr.textlineOriThresh }
            }
        }
        return flips
    }

    private func recognise(_ crops: [Img]) throws -> [(String, Double)] {
        let n = crops.count
        var out = [(String, Double)](repeating: ("", 0), count: n)
        let ratios = crops.map { Double($0.w) / Double(max(1, $0.h)) }
        let order = (0..<n).sorted { ratios[$0] != ratios[$1] ? ratios[$0] < ratios[$1] : $0 < $1 }
        let nc = chars.count
        for b in stride(from: 0, to: n, by: PpOcr.recBatch) {
            let idx = Array(order[b..<min(n, b + PpOcr.recBatch)])
            let maxR = max(320.0 / 48, idx.map { ratios[$0] }.max()!)
            let iw = min(3200, Int(48 * maxR))
            let per = max(1, PpOcr.recOutBudget / ((iw / 8 + 1) * nc * 4))
            for s0 in stride(from: 0, to: idx.count, by: per) {
                let sub = Array(idx[s0..<min(idx.count, s0 + per)])
                let plane = 3 * 48 * iw
                var buf = [Float](repeating: 0, count: sub.count * plane)
                for (j, i) in sub.enumerated() {
                    let rw = max(1, min(iw, Int((48 * ratios[i]).rounded(.up))))
                    chw(resizeLinear(crops[i], rw, 48), &buf, j * plane, iw, outH: 48, rgb: false, PpOcr.half, PpOcr.half)
                }
                try infer(rec, buf, [Int64(sub.count), 3, 48, Int64(iw)]) { p, shp in
                    let steps = shp[1], c = shp[2]
                    for (j, i) in sub.enumerated() { out[i] = ctcDecode(p + j * steps * c, steps, c) }
                }
            }
        }
        return out
    }

    /// Greedy CTC: argmax of probs*allowed*boost; score = mean (probs*allowed) of the kept steps.
    private func ctcDecode(_ p: UnsafePointer<Float>, _ steps: Int, _ c: Int) -> (String, Double) {
        var s = ""
        var sum = 0.0, kept = 0, prev = -1
        weight.withUnsafeBufferPointer { wt in
            for t in 0..<steps {
                let o = p + t * c
                var best = 0
                var bv = o[0] * wt[0]
                for k in 1..<c { let v = o[k] * wt[k]; if v > bv { bv = v; best = k } }
                if best != 0 && best != prev {
                    s += chars[best]; sum += Double(o[best] * allowed[best]); kept += 1
                }
                prev = best
            }
        }
        return (s, kept > 0 ? sum / Double(kept) : 0)
    }

    /// Map points of the image turned by np.rot90(k = rot/90) back to the image before it.
    private func unrotate(_ q: [Float], _ rot: Int, _ bigW: Int, _ bigH: Int) -> [Float] {
        var o = q
        let W = Float(bigW), H = Float(bigH)
        for k in 0..<4 {
            let x = q[2 * k], y = q[2 * k + 1]
            switch rot {
            case 90: o[2 * k] = W - y; o[2 * k + 1] = x
            case 180: o[2 * k] = W - x; o[2 * k + 1] = H - y
            case 270: o[2 * k] = y; o[2 * k + 1] = H - x
            default: break
            }
        }
        return o
    }
}
