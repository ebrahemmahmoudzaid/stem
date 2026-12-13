package com.smartgrade.smartgrade

import android.os.Handler
import android.os.Looper
import com.smartgrade.smartgrade.omr.OmrEngine
import com.smartgrade.smartgrade.omr.OmrException
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import org.opencv.android.OpenCVLoader
import org.opencv.core.Core
import org.opencv.core.MatOfInt
import org.opencv.imgcodecs.Imgcodecs
import java.util.concurrent.Executors

/**
 * Hosts the on-device OMR engine (OpenCV Android SDK, org.opencv:opencv) and
 * exposes it to Flutter over the "smartgrade/omr" MethodChannel.
 * Processing runs on a background thread so the UI never blocks; no network
 * is used.
 */
class MainActivity : FlutterActivity() {
    private val reader = com.smartgrade.smartgrade.omr.PaperReader()
    private val executor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())
    private val openCvReady: Boolean by lazy {
        try {
            OpenCVLoader.initLocal()
        } catch (t: Throwable) {
            false
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "identifyPaper", "readPaper" -> executor.execute {
                    try {
                        check(openCvReady) { "OpenCV unavailable" }
                        val output: Any = if (call.method == "identifyPaper") {
                            reader.identify(call.argument<String>("path")!!)
                        } else {
                            reader.read(call.argument<String>("token")!!,
                                call.argument<List<Map<String, Any>>>("boxes")!!)
                        }
                        mainHandler.post { result.success(output) }
                    } catch (e: Exception) {
                        reader.close()
                        mainHandler.post { result.error("PAPER", e.message, null) }
                    }
                }
                "status" -> executor.execute {
                    val ok = openCvReady
                    val info = mapOf(
                        "opencv" to ok,
                        "version" to (if (ok) Core.VERSION else null),
                        "engine" to OmrEngine.CLASSIFIER_NAME,
                    )
                    mainHandler.post { result.success(info) }
                }

                "processSheet" -> {
                    val path = call.argument<String>("path")
                    val numQuestions = call.argument<Int>("numQuestions") ?: 100
                    val choicesCount = call.argument<Int>("choicesCount") ?: 4
                    val previewPath = call.argument<String>("previewPath")
                    if (path == null) {
                        result.error("BAD_ARGS", "path is required", null)
                        return@setMethodCallHandler
                    }
                    executor.execute {
                        try {
                            if (!openCvReady) {
                                throw OmrException("OpenCV native library failed to load on this device")
                            }
                            val engine = OmrEngine()
                            val r = engine.processFile(path, numQuestions, choicesCount)
                            val map = HashMap<String, Any?>(r.toMap())
                            val rect = engine.lastRectified
                            if (previewPath != null && rect != null &&
                                Imgcodecs.imwrite(previewPath, rect, MatOfInt(Imgcodecs.IMWRITE_JPEG_QUALITY, 80))
                            ) {
                                map["preview_path"] = previewPath
                            }
                            mainHandler.post { result.success(map) }
                        } catch (e: OmrException) {
                            mainHandler.post { result.error("OMR_ERROR", e.message, null) }
                        } catch (t: Throwable) {
                            mainHandler.post { result.error("OMR_CRASH", t.toString(), null) }
                        }
                    }
                }

                else -> result.notImplemented()
            }
        }
    }

    override fun onDestroy() {
        executor.execute { reader.close() }
        executor.shutdown()
        super.onDestroy()
    }

    companion object {
        const val CHANNEL = "smartgrade/omr"
    }
}
