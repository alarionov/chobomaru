package dev.chobo.chobo_poc

// On-device port of receipts-tool/src/receipts_tool/ocr.py (PP-OCRv6, ONNX Runtime CPU).
// Pipeline: EXIF -> doc orientation (0/90/180/270) -> DB detection on strips -> quad crops ->
// textline 0/180 -> CTC recognition (cp932 mask, ※ boost) -> reading order -> coordinates
// back to the EXIF-upright image. No network code.

import ai.onnxruntime.OnnxTensor
import ai.onnxruntime.OrtEnvironment
import ai.onnxruntime.OrtLoggingLevel
import ai.onnxruntime.OrtSession
import ai.onnxruntime.TensorInfo
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import androidx.exifinterface.media.ExifInterface
import org.json.JSONArray
import org.json.JSONObject
import org.opencv.android.OpenCVLoader
import org.opencv.android.Utils
import org.opencv.core.Core
import org.opencv.core.CvType
import org.opencv.core.Mat
import org.opencv.core.MatOfPoint
import org.opencv.core.MatOfPoint2f
import org.opencv.core.Point
import org.opencv.core.RotatedRect
import org.opencv.core.Scalar
import org.opencv.core.Size
import org.opencv.imgproc.Imgproc
import java.io.File
import java.io.IOException
import java.math.BigDecimal
import java.math.RoundingMode
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.FloatBuffer
import java.security.MessageDigest
import kotlin.math.atan2
import kotlin.math.ceil
import kotlin.math.cos
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin
import kotlin.math.sqrt

class PpOcr(modelDir: File, private val threads: Int = 4) : AutoCloseable {
    companion object {
        const val OCR_FORMAT = 1
        const val ENGINE_NAME = "chobo-android PP-OCRv6 onnxruntime-android"
        const val DET_MODEL = "PP-OCRv6_small_det"
        const val REC_MODEL = "PP-OCRv6_small_rec"
        const val TL_MODEL = "PP-LCNet_x0_25_textline_ori"
        const val DOC_MODEL = "PP-LCNet_x1_0_doc_ori"
        // OcrConfig defaults
        const val DET_MAX_WIDTH = 1600
        const val DET_MIN_WIDTH = 960
        const val TILE_HEIGHT = 1280
        const val TILE_OVERLAP = 320
        const val DET_THRESH = 0.3f
        const val DET_BOX_THRESH = 0.6
        const val DET_UNCLIP_RATIO = 1.5
        const val REC_BATCH = 8
        const val TEXTLINE_ORI_THRESH = 0.9f
        const val DOC_ORI_THRESH = 0.6
        const val MIN_SCORE = 0.0
        val SYMBOL_BOOST = mapOf("※" to 20f)
        // Cap on one recogniser output copied to the Java heap; a batch is split into
        // sub-batches with the SAME padded width, so results equal the Python batching.
        private const val REC_OUT_BUDGET = 48L shl 20
        private val IMNET_MEAN = floatArrayOf(0.485f, 0.456f, 0.406f)
        private val IMNET_STD = floatArrayOf(0.229f, 0.224f, 0.225f)
        private val HALF = floatArrayOf(0.5f, 0.5f, 0.5f)
    }

    private val env: OrtEnvironment = OrtEnvironment.getEnvironment()
    private val info = JSONObject()
    private val sessions = ArrayList<OrtSession>()
    private val det: OrtSession
    private val rec: OrtSession
    private val tl: OrtSession
    private val doc: OrtSession
    private val chars: List<String>
    private val allowed: FloatArray      // 1 = character a cp932 printer has (blank always)
    private val weight: FloatArray       // allowed * boost, used for the argmax only
    @Volatile private var closed = false

    init {
        check(OpenCVLoader.initLocal()) { "OpenCV native library (opencv_java4) failed to load" }
        Core.setNumThreads(1)
        try { env.setTelemetry(false) } catch (_: Throwable) {}
        try {
            det = session(modelDir, DET_MODEL, "det")
            rec = session(modelDir, REC_MODEL, "rec")
            val lines = File(modelDir, "$REC_MODEL.chars.txt").readText(Charsets.UTF_8).split("\n")
            chars = listOf("<blank>") + lines.dropLast(1) + listOf(" ")
            val nOut = (rec.outputInfo.values.first().info as TensorInfo).shape.last()
            if (nOut != chars.size.toLong())
                throw IllegalStateException("$REC_MODEL: model has $nOut classes, character list gives ${chars.size}")
            val enc = java.nio.charset.Charset.forName("windows-31j").newEncoder()
            allowed = FloatArray(chars.size) { i ->
                val c = chars[i]
                if (i == 0 || c == "¥" || c == " " || enc.canEncode(c)) 1f else 0f
            }
            weight = allowed.copyOf()
            for ((ch, f) in SYMBOL_BOOST) { val k = chars.indexOf(ch); if (k >= 0) weight[k] *= f }
            tl = session(modelDir, TL_MODEL, "textline_ori")
            doc = session(modelDir, DOC_MODEL, "doc_ori")
        } catch (t: Throwable) {
            sessions.forEach { runCatching { it.close() } }
            throw t
        }
    }

    fun models(): JSONObject = JSONObject(info.toString())

    @Synchronized
    override fun close() {
        if (closed) return
        closed = true
        sessions.forEach { runCatching { it.close() } }
        sessions.clear()
    }

    private fun session(dir: File, name: String, role: String): OrtSession {
        val f = File(dir, "$name.onnx")
        if (!f.isFile) throw IOException("missing model file $f")
        info.put(role, JSONObject().put("name", name).put("sha256", sha256(f)))
        OrtSession.SessionOptions().use { so ->
            so.setIntraOpNumThreads(threads)
            so.setInterOpNumThreads(1)
            so.setExecutionMode(OrtSession.SessionOptions.ExecutionMode.SEQUENTIAL)
            so.setOptimizationLevel(OrtSession.SessionOptions.OptLevel.ALL_OPT)
            so.setSessionLogLevel(OrtLoggingLevel.ORT_LOGGING_LEVEL_ERROR)
            so.setCPUArenaAllocator(false)
            so.addConfigEntry("session.intra_op.allow_spinning", "0")
            return env.createSession(f.path, so).also { sessions.add(it) }
        }
    }

    // ------------------------------------------------------------------ full run
    @Synchronized
    fun run(imagePath: String): JSONObject {
        check(!closed) { "PpOcr is closed" }
        val t0 = System.nanoTime()
        val timing = LinkedHashMap<String, Double>()
        val exif = ExifInterface(imagePath).getAttributeInt(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL)
        var img = applyExif(decodeBgr(imagePath), exif)
        timing["decode"] = ms(t0)
        val crops = ArrayList<Mat>()
        try {
            val bigH = img.rows(); val bigW = img.cols()
            var t = System.nanoTime()
            val (r0, rotP) = docRotation(img)
            val rot = if (rotP < DOC_ORI_THRESH) 0 else r0
            if (rot != 0) {   // label = counter-clockwise angle that makes the page upright (np.rot90)
                val code = when (rot) { 90 -> Core.ROTATE_90_COUNTERCLOCKWISE; 180 -> Core.ROTATE_180; else -> Core.ROTATE_90_CLOCKWISE }
                val r = Mat(); Core.rotate(img, r, code); img.release(); img = r
            }
            timing["doc_ori"] = ms(t)
            t = System.nanoTime()
            val (quads, detInfo) = detect(img)
            timing["det"] = ms(t)
            // TODO(straighten, iOS has it since 2026-12-13; Android deprioritised): keep this port in step with
            // iOS PpOcr.swift + ChoboOcrGeom/Straighten.swift (spec: eval/experiments/ocr-orientation, orient/geom.py
            // and orient/stepa.py _crop_box). Here: median long-box axis angle of `quads` (line_axis_deg, NO clamp);
            // if |angle| > 5 deg: rotate the image back by it (canvas grown, grey 128, INTER_LINEAR), crop to the
            // boxes' hull + 3 median box heights, doc orientation once more, detect again, then recognise; boxes
            // stay in that image (no unrotate) and it is written as a JPEG returned as `straightened: {path, ...}`
            // (the Dart side already adopts it: AppModel._adoptStraightened). Within 5 deg nothing changes.
            for ((q, _) in quads) crops.add(cropQuad(img, q))
            img.release()   // recognition needs only the crops from here on
            val flips = BooleanArray(crops.size)
            if (crops.isNotEmpty()) {
                t = System.nanoTime()
                textlineFlip(crops, flips)
                for (i in crops.indices) if (flips[i]) {
                    val f = Mat(); Core.flip(crops[i], f, -1); crops[i].release(); crops[i] = f
                }
                timing["textline_ori"] = ms(t)
            }
            t = System.nanoTime()
            val texts = if (crops.isNotEmpty()) recognise(crops) else emptyArray()
            timing["rec"] = ms(t)
            val lines = ArrayList<Line>()
            for (i in quads.indices) {
                val (text, score) = texts[i]
                if (text.isBlank() || score < MIN_SCORE) continue
                lines.add(Line(text, quads[i].first, rnd(score, 4), rnd(quads[i].second, 4)))
            }
            val (ordered, skew) = readingOrder(lines)
            val jl = JSONArray()
            for (ln in ordered) {
                val q = unrotate(ln.poly, rot, bigW, bigH)
                val xs = floatArrayOf(q[0], q[2], q[4], q[6]); val ys = floatArrayOf(q[1], q[3], q[5], q[7])
                val box = JSONArray().put(xs.min().toInt()).put(ys.min().toInt())
                    .put(ceil(xs.max().toDouble()).toInt()).put(ceil(ys.max().toDouble()).toInt())
                val poly = JSONArray()
                for (k in 0 until 4) poly.put(JSONArray().put(rnd(q[2 * k].toDouble(), 1)).put(rnd(q[2 * k + 1].toDouble(), 1)))
                jl.put(JSONObject().put("text", ln.text).put("box", box).put("poly", poly)
                    .put("score", ln.score).put("det_score", ln.detScore).put("row", ln.row))
            }
            val pre = JSONObject(detInfo.toString())
                .put("exif_orientation", exif)
                .put("doc_rotation", rot).put("doc_rotation_p", rotP)
                .put("lines_flipped", flips.count { it }).put("skew_deg", rnd(skew, 2))
            val tm = JSONObject(); for ((k, v) in timing) tm.put(k, rnd(v, 1))
            return JSONObject()
                .put("ocr_format", OCR_FORMAT)
                .put("engine", JSONObject().put("name", ENGINE_NAME).put("onnxruntime", ortVersion())
                    .put("threads", threads).put("config", configJson()))
                .put("models", models())
                .put("image_size", JSONArray().put(bigW).put(bigH))
                .put("preprocess", pre)
                .put("lines", jl)
                .put("elapsed_ms", rnd(ms(t0), 1))
                .put("timing_ms", tm)
        } finally {
            img.release()
            crops.forEach { it.release() }
        }
    }

    private fun configJson() = JSONObject()
        .put("det_model", DET_MODEL).put("rec_model", REC_MODEL).put("threads", threads)
        .put("use_textline_ori", true).put("use_doc_ori", true)
        .put("det_max_width", DET_MAX_WIDTH).put("det_min_width", DET_MIN_WIDTH)
        .put("tile_height", TILE_HEIGHT).put("tile_overlap", TILE_OVERLAP)
        .put("det_thresh", DET_THRESH.toDouble()).put("det_box_thresh", DET_BOX_THRESH)
        .put("det_unclip_ratio", DET_UNCLIP_RATIO).put("rec_batch", REC_BATCH)
        .put("textline_ori_thresh", TEXTLINE_ORI_THRESH.toDouble()).put("doc_ori_thresh", DOC_ORI_THRESH)
        .put("min_score", MIN_SCORE).put("mem_arena", false).put("charset", "cp932")
        .put("symbol_boost", JSONObject().apply { SYMBOL_BOOST.forEach { (k, v) -> put(k, v.toDouble()) } })

    private fun ortVersion(): String = try { env.version } catch (_: Throwable) { "unknown" }

    // ------------------------------------------------------------------ image input
    private fun decodeBgr(path: String): Mat {
        val opts = BitmapFactory.Options().apply { inPreferredConfig = Bitmap.Config.ARGB_8888; inScaled = false }
        val bmp = BitmapFactory.decodeFile(path, opts) ?: throw IOException("cannot decode image $path")
        val rgba = Mat()
        try {
            Utils.bitmapToMat(bmp, rgba)
        } finally { bmp.recycle() }
        val bgr = Mat()
        Imgproc.cvtColor(rgba, bgr, Imgproc.COLOR_RGBA2BGR)
        rgba.release()
        return bgr
    }

    /** Make the image upright as a gallery shows it; releases [src] when a new Mat is made. */
    private fun applyExif(src: Mat, o: Int): Mat {
        if (o <= 1 || o > 8) return src
        val dst = Mat()
        when (o) {
            ExifInterface.ORIENTATION_FLIP_HORIZONTAL -> Core.flip(src, dst, 1)
            ExifInterface.ORIENTATION_ROTATE_180 -> Core.rotate(src, dst, Core.ROTATE_180)
            ExifInterface.ORIENTATION_FLIP_VERTICAL -> Core.flip(src, dst, 0)
            ExifInterface.ORIENTATION_TRANSPOSE -> Core.transpose(src, dst)
            ExifInterface.ORIENTATION_ROTATE_90 -> Core.rotate(src, dst, Core.ROTATE_90_CLOCKWISE)
            ExifInterface.ORIENTATION_TRANSVERSE -> { val t = Mat(); Core.transpose(src, t); Core.flip(t, dst, -1); t.release() }
            ExifInterface.ORIENTATION_ROTATE_270 -> Core.rotate(src, dst, Core.ROTATE_90_COUNTERCLOCKWISE)
        }
        src.release()
        return dst
    }

    // ------------------------------------------------------------------ tensors
    private fun direct(n: Int): FloatBuffer =
        ByteBuffer.allocateDirect(n * 4).order(ByteOrder.nativeOrder()).asFloatBuffer()

    /** HWC uint8 BGR -> CHW float at [off], row stride [outW] (zero padding beyond the image).
     *  rgb=true swaps to RGB first; out = (v/255 - mean[c]) / std[c] in float32 as numpy. */
    private fun chw(m: Mat, out: FloatBuffer, off: Int, outW: Int, rgb: Boolean, mean: FloatArray, std: FloatArray) {
        val h = m.rows(); val w = m.cols()
        val px = ByteArray(h * w * 3)
        if (m.isContinuous) m.get(0, 0, px) else m.clone().let { it.get(0, 0, px); it.release() }
        val plane = h * outW
        for (y in 0 until h) for (x in 0 until w) {
            val s = (y * w + x) * 3
            for (c in 0 until 3) {
                val v = (px[s + if (rgb) 2 - c else c].toInt() and 0xff) / 255f
                out.put(off + c * plane + y * outW + x, (v - mean[c]) / std[c])
            }
        }
    }

    /** Runs [s] on one float input "x" and hands the first output (data, shape) to [f]. */
    private inline fun <T> infer(s: OrtSession, x: FloatBuffer, shape: LongArray, f: (FloatArray, Int, LongArray) -> T): T =
        OnnxTensor.createTensor(env, x, shape).use { tx ->
            s.run(mapOf("x" to tx)).use { res ->
                val o = res.get(0) as OnnxTensor
                val fb = o.floatBuffer
                val arr: FloatArray; val base: Int
                if (fb.hasArray()) { arr = fb.array(); base = fb.arrayOffset() + fb.position() }
                else { arr = FloatArray(fb.remaining()); fb.get(arr); base = 0 }
                f(arr, base, o.info.shape)
            }
        }

    // ------------------------------------------------------------------ steps
    private fun docRotation(img: Mat): Pair<Int, Double> {
        val h = img.rows(); val w = img.cols()
        val s = 256.0 / min(h, w)
        val rw = max(224, Math.rint(w * s).toInt()); val rh = max(224, Math.rint(h * s).toInt())
        val r = Mat()
        try {
            Imgproc.resize(img, r, Size(rw.toDouble(), rh.toDouble()), 0.0, 0.0, Imgproc.INTER_LINEAR)
            val y0 = (rh - 224) / 2; val x0 = (rw - 224) / 2
            val buf = direct(3 * 224 * 224)
            val crop = r.submat(y0, y0 + 224, x0, x0 + 224)
            try { chw(crop, buf, 0, 224, true, IMNET_MEAN, IMNET_STD) } finally { crop.release() }
            return infer(doc, buf, longArrayOf(1, 3, 224, 224)) { p, b, _ ->
                var k = 0
                for (i in 1 until 4) if (p[b + i] > p[b + k]) k = i
                intArrayOf(0, 90, 180, 270)[k] to p[b + k].toDouble()
            }
        } finally { r.release() }
    }

    private fun r32(v: Double) = max(32, Math.rint(v / 32).toInt() * 32)

    private fun detect(img: Mat): Pair<List<Pair<FloatArray, Double>>, JSONObject> {
        val h = img.rows(); val w = img.cols()
        var s = 1.0
        if (w > DET_MAX_WIDTH) s = DET_MAX_WIDTH.toDouble() / w
        else if (w < DET_MIN_WIDTH) s = min(2.0, DET_MIN_WIDTH.toDouble() / w)
        val sw = r32(w * s); val sh = r32(h * s)
        val sx = (sw.toDouble() / w).toFloat(); val sy = (sh.toDouble() / h).toFloat()
        val th = TILE_HEIGHT; val ov = TILE_OVERLAP
        val tiles: List<Pair<Int, Int>> = if (sh <= th) listOf(0 to sh) else
            ((0 until sh - th step th - ov).toList() + (sh - th)).distinct().sorted().map { it to it + th }
        val cuts = ArrayList<Double>().apply {
            add(0.0)
            for (i in 0 until tiles.size - 1) add((tiles[i + 1].first + tiles[i].second) / 2.0)
            add(sh.toDouble())
        }
        val found = ArrayList<Pair<FloatArray, Double>>()
        val simg = Mat()
        try {
            Imgproc.resize(img, simg, Size(sw.toDouble(), sh.toDouble()), 0.0, 0.0,
                if (s < 1) Imgproc.INTER_AREA else Imgproc.INTER_LINEAR)
            for ((ti, tile) in tiles.withIndex()) {
                val (y0, y1) = tile
                val buf = direct(3 * (y1 - y0) * sw)
                val strip = simg.submat(y0, y1, 0, sw)
                try { chw(strip, buf, 0, sw, false, IMNET_MEAN, IMNET_STD) } finally { strip.release() }
                val boxes = infer(det, buf, longArrayOf(1, 3, (y1 - y0).toLong(), sw.toLong())) { p, b, shp ->
                    val ph = shp[2].toInt(); val pw = shp[3].toInt()
                    dbPostprocess(if (b == 0 && p.size == ph * pw) p else p.copyOfRange(b, b + ph * pw), ph, pw)
                }
                val core0 = cuts[ti]; val core1 = cuts[ti + 1]
                for ((quad, score) in boxes) {
                    val cy = (quad[1] + quad[3] + quad[5] + quad[7]) / 4f + y0
                    if (tiles.size > 1 && !(core0 <= cy && cy < core1)) continue
                    val q = FloatArray(8)
                    for (k in 0 until 4) {
                        q[2 * k] = (quad[2 * k] / sx).coerceIn(0f, w.toFloat())
                        q[2 * k + 1] = ((quad[2 * k + 1] + y0) / sy).coerceIn(0f, h.toFloat())
                    }
                    found.add(q to score)
                }
            }
        } finally { simg.release() }
        val detInfo = JSONObject().put("det_input", JSONArray().put(sw).put(sh))
            .put("det_scale", rnd(s, 4)).put("tiles", tiles.size)
        return found to detInfo
    }

    /** DB probability map -> [(quad TL,TR,BR,BL in map pixels, score)] (closed-form unclip). */
    private fun dbPostprocess(pred: FloatArray, h: Int, w: Int): List<Pair<FloatArray, Double>> {
        val out = ArrayList<Pair<FloatArray, Double>>()
        val predMat = Mat(h, w, CvType.CV_32FC1).also { it.put(0, 0, pred) }
        val bitmap = Mat(h, w, CvType.CV_8UC1).also { m ->
            m.put(0, 0, ByteArray(h * w) { if (pred[it] > DET_THRESH) 255.toByte() else 0 })
        }
        val contours = ArrayList<MatOfPoint>()
        val hier = Mat()
        try {
            Imgproc.findContours(bitmap, contours, hier, Imgproc.RETR_LIST, Imgproc.CHAIN_APPROX_SIMPLE)
            for (c in contours.take(1000)) {
                val f = MatOfPoint2f()
                val rect = try { c.convertTo(f, CvType.CV_32F); Imgproc.minAreaRect(f) } finally { f.release() }
                if (min(rect.size.width, rect.size.height) < 3) continue
                val quad = orderQuad(boxPoints(rect))
                val score = boxScore(predMat, h, w, quad)
                if (score < DET_BOX_THRESH) continue
                val rw = rect.size.width; val rh = rect.size.height
                val d = rw * rh * DET_UNCLIP_RATIO / (2 * (rw + rh))
                val grown = RotatedRect(rect.center, Size(rw + 2 * d, rh + 2 * d), rect.angle)
                if (min(grown.size.width, grown.size.height) < 3 + 2) continue
                out.add(orderQuad(boxPoints(grown)) to score)
            }
        } finally {
            predMat.release(); bitmap.release(); hier.release(); contours.forEach { it.release() }
        }
        return out
    }

    private fun boxPoints(r: RotatedRect): FloatArray {
        val m = Mat()
        try { Imgproc.boxPoints(r, m); return FloatArray(8).also { m.get(0, 0, it) } } finally { m.release() }
    }

    /** 4 points -> TL, TR, BR, BL (PaddleOCR get_mini_boxes ordering). */
    private fun orderQuad(p: FloatArray): FloatArray {
        val pts = (0 until 4).map { p[2 * it] to p[2 * it + 1] }.sortedBy { it.first }
        val left = pts.subList(0, 2).sortedBy { it.second }
        val right = pts.subList(2, 4).sortedBy { it.second }
        return floatArrayOf(left[0].first, left[0].second, right[0].first, right[0].second,
            right[1].first, right[1].second, left[1].first, left[1].second)
    }

    private fun boxScore(pred: Mat, h: Int, w: Int, q: FloatArray): Double {
        val xs = floatArrayOf(q[0], q[2], q[4], q[6]); val ys = floatArrayOf(q[1], q[3], q[5], q[7])
        val xmin = max(0, min(floor(xs.min()).toInt(), w - 1)); val xmax = max(0, min(ceil(xs.max()).toInt(), w - 1))
        val ymin = max(0, min(floor(ys.min()).toInt(), h - 1)); val ymax = max(0, min(ceil(ys.max()).toInt(), h - 1))
        val mask = Mat.zeros(ymax - ymin + 1, xmax - xmin + 1, CvType.CV_8UC1)
        val poly = MatOfPoint(*Array(4) { Point((xs[it] - xmin).toInt().toDouble(), (ys[it] - ymin).toInt().toDouble()) })
        val sub = pred.submat(ymin, ymax + 1, xmin, xmax + 1)
        try {
            Imgproc.fillPoly(mask, listOf(poly), Scalar(1.0))
            return Core.mean(sub, mask).`val`[0]
        } finally { mask.release(); poly.release(); sub.release() }
    }

    private fun dist(ax: Float, ay: Float, bx: Float, by: Float): Float {
        val dx = ax - bx; val dy = ay - by; return sqrt(dx * dx + dy * dy)
    }

    /** Perspective crop of a text quad (PaddleOCR get_rotate_crop_image). */
    private fun cropQuad(img: Mat, q: FloatArray): Mat {
        val w = max(1, max(dist(q[0], q[1], q[2], q[3]), dist(q[4], q[5], q[6], q[7])).toInt())
        val h = max(1, max(dist(q[0], q[1], q[6], q[7]), dist(q[2], q[3], q[4], q[5])).toInt())
        val src = MatOfPoint2f(Point(q[0].toDouble(), q[1].toDouble()), Point(q[2].toDouble(), q[3].toDouble()),
            Point(q[4].toDouble(), q[5].toDouble()), Point(q[6].toDouble(), q[7].toDouble()))
        val dst = MatOfPoint2f(Point(0.0, 0.0), Point(w.toDouble(), 0.0), Point(w.toDouble(), h.toDouble()), Point(0.0, h.toDouble()))
        val m = Imgproc.getPerspectiveTransform(src, dst)
        val out = Mat()
        try {
            Imgproc.warpPerspective(img, out, m, Size(w.toDouble(), h.toDouble()), Imgproc.INTER_CUBIC, Core.BORDER_REPLICATE)
        } finally { src.release(); dst.release(); m.release() }
        if (out.rows().toDouble() / out.cols() >= 1.5) {   // vertical text: read it rotated (np.rot90)
            val r = Mat(); Core.rotate(out, r, Core.ROTATE_90_COUNTERCLOCKWISE); out.release(); return r
        }
        return out
    }

    private fun textlineFlip(crops: List<Mat>, flips: BooleanArray) {
        val per = 3 * 80 * 160
        for (b in crops.indices step 16) {
            val n = min(16, crops.size - b)
            val buf = direct(n * per)
            val r = Mat()
            try {
                for (j in 0 until n) {
                    Imgproc.resize(crops[b + j], r, Size(160.0, 80.0), 0.0, 0.0, Imgproc.INTER_LINEAR)
                    chw(r, buf, j * per, 160, true, IMNET_MEAN, IMNET_STD)
                }
            } finally { r.release() }
            infer(tl, buf, longArrayOf(n.toLong(), 3, 80, 160)) { p, base, shp ->
                val k = shp[1].toInt()
                for (j in 0 until n) flips[b + j] = p[base + j * k + 1] > TEXTLINE_ORI_THRESH
            }
        }
    }

    private fun recognise(crops: List<Mat>): Array<Pair<String, Double>> {
        val n = crops.size
        val out = arrayOfNulls<Pair<String, Double>>(n)
        val ratios = DoubleArray(n) { crops[it].cols().toDouble() / max(1, crops[it].rows()) }
        val order = (0 until n).sortedBy { ratios[it] }   // stable; numpy argsort's tie order may differ
        val nc = chars.size
        for (b in 0 until n step REC_BATCH) {
            val idx = order.subList(b, min(n, b + REC_BATCH))
            val maxR = max(320.0 / 48, idx.maxOf { ratios[it] })
            val iw = min(3200, (48 * maxR).toInt())
            val per = max(1L, REC_OUT_BUDGET / ((iw / 8 + 1).toLong() * nc * 4)).toInt()
            for (s0 in idx.indices step per) {
                val sub = idx.subList(s0, min(idx.size, s0 + per))
                val plane = 3 * 48 * iw
                val buf = direct(sub.size * plane)   // zero-filled = Python's zero padding
                val r = Mat()
                try {
                    for ((j, i) in sub.withIndex()) {
                        val rw = min(iw, ceil(48 * ratios[i]).toInt())
                        Imgproc.resize(crops[i], r, Size(max(1, rw).toDouble(), 48.0), 0.0, 0.0, Imgproc.INTER_LINEAR)
                        chw(r, buf, j * plane, iw, false, HALF, HALF)
                    }
                } finally { r.release() }
                infer(rec, buf, longArrayOf(sub.size.toLong(), 3, 48, iw.toLong())) { p, base, shp ->
                    val steps = shp[1].toInt(); val c = shp[2].toInt()
                    for ((j, i) in sub.withIndex()) out[i] = ctcDecode(p, base + j * steps * c, steps, c)
                }
            }
        }
        @Suppress("UNCHECKED_CAST")
        return out as Array<Pair<String, Double>>
    }

    /** Greedy CTC: argmax of probs*allowed*boost; score = mean (probs*allowed) of kept steps. */
    private fun ctcDecode(p: FloatArray, off: Int, steps: Int, c: Int): Pair<String, Double> {
        val sb = StringBuilder()
        var sum = 0.0; var kept = 0; var prev = -1
        for (t in 0 until steps) {
            val o = off + t * c
            var best = 0; var bv = p[o] * weight[0]
            for (k in 1 until c) { val v = p[o + k] * weight[k]; if (v > bv) { bv = v; best = k } }
            if (best != 0 && best != prev) {
                sb.append(chars[best]); sum += p[o + best] * allowed[best]; kept++
            }
            prev = best
        }
        return sb.toString() to (if (kept > 0) sum / kept else 0.0)
    }

    // ------------------------------------------------------------------ reading order
    private class Line(val text: String, val poly: FloatArray, val score: Double, val detScore: Double, var row: Int = 0)

    private fun median(v: List<Double>): Double {
        val s = v.sorted(); val m = s.size / 2
        return if (s.size % 2 == 1) s[m] else (s[m - 1] + s[m]) / 2
    }

    private fun norm(x: Double, y: Double) = sqrt(x * x + y * y)

    /** Rows top to bottom in de-skewed coordinates, left to right within a row. */
    private fun readingOrder(lines: List<Line>): Pair<List<Line>, Double> {
        if (lines.isEmpty()) return lines to 0.0
        val angs = ArrayList<Double>()
        for (ln in lines) {
            val p = DoubleArray(8) { ln.poly[it].toDouble() }
            val tx = p[2] - p[0]; val ty = p[3] - p[1]
            val hgt = norm(p[6] - p[0], p[7] - p[1])
            if (norm(tx, ty) > 2.5 * max(hgt, 1.0)) angs.add(atan2(ty, tx))
        }
        val a = (if (angs.isEmpty()) 0.0 else median(angs)).coerceIn(-0.3, 0.3)
        val ux = cos(a); val uy = sin(a); val nx = -sin(a); val ny = cos(a)
        class It(val nc: Double, val uc: Double, val h: Double, val ln: Line)
        val items = lines.map { ln ->
            val p = DoubleArray(8) { ln.poly[it].toDouble() }
            val cx = (p[0] + p[2] + p[4] + p[6]) / 4; val cy = (p[1] + p[3] + p[5] + p[7]) / 4
            val h = max(1.0, (norm(p[6] - p[0], p[7] - p[1]) + norm(p[4] - p[2], p[5] - p[3])) / 2)
            It(nx * cx + ny * cy, ux * cx + uy * cy, h, ln)
        }.sortedBy { it.nc }
        val rows = ArrayList<ArrayList<It>>()
        for (it in items) {
            val r = rows.lastOrNull()
            if (r != null) {
                val ry = r.sumOf { t -> t.nc } / r.size
                val rh = median(r.map { t -> t.h })
                if (Math.abs(it.nc - ry) < 0.5 * min(rh, it.h) + 0.1 * max(rh, it.h)) { r.add(it); continue }
            }
            rows.add(arrayListOf(it))
        }
        val out = ArrayList<Line>()
        for ((ri, r) in rows.withIndex()) for (it in r.sortedBy { t -> t.uc }) { it.ln.row = ri; out.add(it.ln) }
        return out to Math.toDegrees(a)
    }

    /** Map points of the image rotated by np.rot90(k=rot/90) back to the original image. */
    private fun unrotate(q: FloatArray, rot: Int, bigW: Int, bigH: Int): FloatArray {
        val o = q.copyOf()
        for (k in 0 until 4) {
            val x = q[2 * k]; val y = q[2 * k + 1]
            when (rot) {
                90 -> { o[2 * k] = bigW - y; o[2 * k + 1] = x }
                180 -> { o[2 * k] = bigW - x; o[2 * k + 1] = bigH - y }
                270 -> { o[2 * k] = y; o[2 * k + 1] = bigH - x }
            }
        }
        return o
    }

    // ------------------------------------------------------------------ misc
    private fun ms(t: Long) = (System.nanoTime() - t) / 1e6

    /** Python round(x, n): exact value, half to even. */
    private fun rnd(x: Double, n: Int): Double =
        if (x.isFinite()) BigDecimal(x).setScale(n, RoundingMode.HALF_EVEN).toDouble() else x

    private fun sha256(f: File): String {
        val md = MessageDigest.getInstance("SHA-256")
        f.inputStream().use { s ->
            val b = ByteArray(1 shl 20)
            while (true) { val n = s.read(b); if (n < 0) break; md.update(b, 0, n) }
        }
        return md.digest().joinToString("") { "%02x".format(it) }
    }
}
