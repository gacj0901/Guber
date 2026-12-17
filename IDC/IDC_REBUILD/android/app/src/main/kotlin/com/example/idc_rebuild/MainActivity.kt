package com.example.idc_rebuild

import com.googlecode.tesseract.android.TessBaseAPI
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private val ocrExecutor = Executors.newSingleThreadExecutor()

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "idc/tesseract_ocr")
            .setMethodCallHandler { call, result ->
                if (call.method != "recognize") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }

                val imagePath = call.argument<String>("imagePath")
                val dataPath = call.argument<String>("tessDataPath")
                val language = call.argument<String>("language") ?: "spa"
                if (imagePath.isNullOrBlank() || dataPath.isNullOrBlank()) {
                    result.error("OCR_ARGUMENT", "Falta la imagen o el modelo OCR.", null)
                    return@setMethodCallHandler
                }

                ocrExecutor.execute {
                    val engine = TessBaseAPI()
                    try {
                        if (!engine.init(dataPath, language)) {
                            throw IllegalStateException("No se pudo cargar el modelo $language.")
                        }
                        engine.setPageSegMode(TessBaseAPI.PageSegMode.PSM_SPARSE_TEXT)
                        engine.setVariable("preserve_interword_spaces", "1")
                        engine.setImage(File(imagePath))
                        val text = engine.getUTF8Text().orEmpty()
                        engine.stop()
                        runOnUiThread { result.success(text) }
                    } catch (error: Throwable) {
                        runOnUiThread {
                            result.error("TESSERACT_FAILED", error.message, null)
                        }
                    } finally {
                        engine.recycle()
                    }
                }
            }
    }

    override fun onDestroy() {
        ocrExecutor.shutdown()
        super.onDestroy()
    }
}
