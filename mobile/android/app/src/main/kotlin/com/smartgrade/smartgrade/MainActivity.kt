package com.smartgrade.smartgrade

import android.os.Handler
import android.os.Looper
import com.smartgrade.smartgrade.omr.OmrEngine
import com.smartgrade.smartgrade.omr.OmrException
import com.smartgrade.smartgrade.omr.PaperReader
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import org.opencv.android.OpenCVLoader
import org.opencv.core.Core
import org.opencv.core.MatOfInt
import org.opencv.imgcodecs.Imgcodecs
import java.util.concurrent.Executors
import java.util.concurrent.RejectedExecutionException

/**
 * Hosts the on-device OMR engine (OpenCV Android SDK, org.opencv:opencv) and
 * exposes it to Flutter over the "smartgrade/omr" MethodChannel.
 * Processing runs on a background thread so the UI never blocks; no network
 * is used.
 */
class MainActivity : FlutterActivity() {
    // Created lazily after OpenCVLoader.initLocal() succeeds so Activity launch
    // never touches OpenCV JNI before libopencv_java4.so is loaded.
    private var reader: PaperReader? = null
    private val executor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())
    private val openCvReady: Boolean by lazy {
        try {
            OpenCVLoader.initLocal()
        } catch (t: Throwable) {
            false
        }
    }

    private fun getOrCreateReader(): PaperReader {
        val existing = reader
        if (existing != null) return existing
        val created = PaperReader()
        reader = created
        return created
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "identifyPaper" -> {
                    val path = call.argument<String>("path")
                    if (path == null) {
                        result.error("BAD_ARGS", "path is required", null)
                        return@setMethodCallHandler
                    }
                    executor.execute {
                        try {
                            if (!openCvReady) {
                                throw OmrException("OpenCV native library failed to load on this device")
                            }
                            val output = getOrCreateReader().identify(path)
                            mainHandler.post { result.success(output) }
                        } catch (t: Throwable) {
                            try {
                                reader?.close()
                            } catch (_: Throwable) {
                            }
                            mainHandler.post { result.error("PAPER", t.message ?: t.toString(), null) }
                        }
                    }
                }

                "readPaper" -> {
                    val token = call.argument<String>("token")
                    val boxes = call.argument<List<Map<String, Any>>>("boxes")
                    if (token == null || boxes == null) {
                        result.error("BAD_ARGS", "token and boxes are required", null)
                        return@setMethodCallHandler
                    }
                    executor.execute {
                        try {
                            if (!openCvReady) {
                                throw OmrException("OpenCV native library failed to load on this device")
                            }
                            val output = getOrCreateReader().read(token, boxes)
                            mainHandler.post { result.success(output) }
                        } catch (t: Throwable) {
                            try {
                                reader?.close()
                            } catch (_: Throwable) {
                            }
                            mainHandler.post { result.error("PAPER", t.message ?: t.toString(), null) }
                        }
                    }
                }

                "closePaper" -> executor.execute {
                    try {
                        reader?.close()
                    } catch (_: Throwable) {
                    }
                    mainHandler.post { result.success(null) }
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
                        var engine: OmrEngine? = null
                        try {
                            if (!openCvReady) {
                                throw OmrException("OpenCV native library failed to load on this device")
                            }
                            engine = OmrEngine()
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
                        } finally {
                            try {
                                engine?.lastRectified?.release()
                                engine?.lastRectified = null
                            } catch (_: Throwable) {
                            }
                        }
                    }
                }

                else -> result.notImplemented()
            }
        }
    }

    override fun onDestroy() {
        val existing = reader
        if (existing != null) {
            try {
                executor.execute {
                    try {
                        existing.close()
                    } catch (_: Throwable) {
                    }
                }
            } catch (_: RejectedExecutionException) {
            }
        }
        executor.shutdown()
        super.onDestroy()
    }

    companion object {
        const val CHANNEL = "smartgrade/omr"
    }
}
