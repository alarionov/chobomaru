package dev.chobo.chobo_poc

import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject
import java.io.File
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

/** MethodChannel "chobo/ocr": init {modelDir, threads} -> {ok, models}; run {path} -> JSON string; close. */
class OcrChannel(messenger: BinaryMessenger) : MethodChannel.MethodCallHandler {
    private val channel = MethodChannel(messenger, "chobo/ocr")
    private val worker: ExecutorService = Executors.newSingleThreadExecutor { r -> Thread(r, "chobo-ocr") }
    private val main = Handler(Looper.getMainLooper())
    private var ocr: PpOcr? = null   // touched only on the worker thread

    init { channel.setMethodCallHandler(this) }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "init" -> {
                val dir = call.argument<String>("modelDir")
                    ?: return result.error("bad_args", "modelDir is required", null)
                val threads = call.argument<Int>("threads") ?: 4
                submit(result, "init_failed") {
                    ocr?.close(); ocr = null
                    val o = PpOcr(File(dir), threads)
                    ocr = o
                    mapOf("ok" to true, "engines" to listOf("ppocr"), "models" to toMap(o.models()))
                }
            }
            "run" -> {
                val path = call.argument<String>("path")
                    ?: return result.error("bad_args", "path is required", null)
                submit(result, "run_failed") {
                    val o = ocr ?: throw NotInitialized()
                    o.run(path).toString()
                }
            }
            // Platform contract (docs/platform-contract.md): ocr {path, engine} -> JSON string
            // {engine, ms, image_size, lines: [{text, box, conf, ...}], detail}. Android has "ppocr" only.
            "ocr" -> {
                val path = call.argument<String>("path")
                    ?: return result.error("bad_args", "path is required", null)
                val engine = call.argument<String>("engine") ?: "ppocr"
                if (engine != "ppocr") return result.error("unsupported_engine", "engine $engine is not available on Android", null)
                submit(result, "run_failed") {
                    val o = ocr ?: throw NotInitialized()
                    val doc = o.run(path)
                    val src = doc.getJSONArray("lines")
                    val lines = org.json.JSONArray()
                    for (i in 0 until src.length()) {
                        val l = src.getJSONObject(i)
                        lines.put(JSONObject(l.toString()).put("conf", l.getDouble("score")))
                    }
                    val detail = JSONObject(doc.toString()); detail.remove("lines")
                    JSONObject()
                        .put("engine", "ppocr")
                        .put("ms", doc.getDouble("elapsed_ms"))
                        .put("image_size", doc.getJSONArray("image_size"))
                        .put("lines", lines)
                        .put("detail", detail)
                        .toString()
                }
            }
            "close" -> submit(result, "close_failed") { ocr?.close(); ocr = null; null }
            else -> result.notImplemented()
        }
    }

    private class NotInitialized : IllegalStateException("call init first")

    private fun submit(result: MethodChannel.Result, code: String, work: () -> Any?) {
        worker.execute {
            try {
                val v = work()
                main.post { result.success(v) }
            } catch (t: Throwable) {   // includes OutOfMemoryError on very large images
                val c = if (t is NotInitialized) "not_initialized" else code
                val msg = "${t.javaClass.simpleName}: ${t.message}"
                main.post { result.error(c, msg, null) }
            }
        }
    }

    private fun toMap(o: JSONObject): Map<String, Any?> =
        o.keys().asSequence().associateWith { k -> o.get(k).let { if (it is JSONObject) toMap(it) else it } }

    /** Call from cleanUpFlutterEngine: detaches the handler and frees the models. */
    fun dispose() {
        channel.setMethodCallHandler(null)
        worker.execute { ocr?.close(); ocr = null }
        worker.shutdown()
    }
}
