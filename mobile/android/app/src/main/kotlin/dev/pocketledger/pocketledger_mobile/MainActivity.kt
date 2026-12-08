package dev.pocketledger.pocketledger_mobile

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    companion object {
        private const val CHANNEL_NAME = "pocketledger/offline_ocr"
        private const val REQ_CAMERA_PERMISSION = 4101
        private const val REQ_CAMERA_CAPTURE = 4102
        private const val REQ_GALLERY_PICK = 4103
    }

    private var pendingResult: MethodChannel.Result? = null
    private val ioExecutor = Executors.newSingleThreadExecutor()

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            CHANNEL_NAME,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "scanFromCamera" -> {
                    if (!beginPendingCall(result)) {
                        return@setMethodCallHandler
                    }
                    startCameraFlow()
                }
                "scanFromGallery" -> {
                    if (!beginPendingCall(result)) {
                        return@setMethodCallHandler
                    }
                    startGalleryFlow()
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun onDestroy() {
        super.onDestroy()
        ioExecutor.shutdown()
    }

    private fun beginPendingCall(result: MethodChannel.Result): Boolean {
        if (pendingResult != null) {
            result.error("OCR_BUSY", "正在進行另一筆收據辨識，請稍候。", null)
            return false
        }
        pendingResult = result
        return true
    }

    private fun startCameraFlow() {
        val hasCamera = packageManager.hasSystemFeature(PackageManager.FEATURE_CAMERA_ANY)
        if (!hasCamera) {
            finishError("CAMERA_UNAVAILABLE", "目前裝置未偵測到相機。")
            return
        }
        val granted = ContextCompat.checkSelfPermission(
            this,
            Manifest.permission.CAMERA,
        ) == PackageManager.PERMISSION_GRANTED

        if (granted) {
            launchCameraActivity()
        } else {
            ActivityCompat.requestPermissions(
                this,
                arrayOf(Manifest.permission.CAMERA),
                REQ_CAMERA_PERMISSION,
            )
        }
    }

    private fun launchCameraActivity() {
        val intent = Intent(this, ReceiptCameraActivity::class.java)
        @Suppress("DEPRECATION")
        startActivityForResult(intent, REQ_CAMERA_CAPTURE)
    }

    private fun startGalleryFlow() {
        val intent = Intent(Intent.ACTION_GET_CONTENT).apply {
            type = "image/*"
            addCategory(Intent.CATEGORY_OPENABLE)
        }
        @Suppress("DEPRECATION")
        startActivityForResult(
            Intent.createChooser(intent, "選擇收據圖片"),
            REQ_GALLERY_PICK,
        )
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        if (requestCode == REQ_CAMERA_PERMISSION) {
            val granted = grantResults.isNotEmpty() &&
                grantResults[0] == PackageManager.PERMISSION_GRANTED
            if (granted) {
                launchCameraActivity()
            } else {
                finishError("PERMISSION_DENIED", "尚未取得相機權限。")
            }
            return
        }
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        when (requestCode) {
            REQ_CAMERA_CAPTURE -> {
                if (resultCode == Activity.RESULT_CANCELED || data == null) {
                    finishSuccess(null)
                    return
                }
                if (resultCode == Activity.RESULT_FIRST_USER) {
                    val code = data.getStringExtra(ReceiptCameraActivity.EXTRA_ERROR_CODE)
                        ?: "OCR_FAILED"
                    val msg = data.getStringExtra(ReceiptCameraActivity.EXTRA_ERROR_MESSAGE)
                        ?: "本地 OCR 辨識失敗。"
                    finishError(code, msg)
                    return
                }
                val rawJson = data.getStringExtra(ReceiptCameraActivity.EXTRA_OCR_BOXES_JSON)
                if (rawJson.isNullOrEmpty()) {
                    finishSuccess(emptyList<Map<String, Any>>())
                    return
                }
                try {
                    finishSuccess(OfflineOcrHelper.jsonToBoxes(rawJson))
                } catch (exc: Exception) {
                    finishError("OCR_FAILED", exc.message ?: "OCR 結果解析失敗。")
                }
                return
            }

            REQ_GALLERY_PICK -> {
                if (resultCode != Activity.RESULT_OK || data?.data == null) {
                    finishSuccess(null)
                    return
                }
                val uri = data.data!!
                ioExecutor.execute {
                    try {
                        val bytes = contentResolver.openInputStream(uri)?.use { it.readBytes() }
                        if (bytes == null || bytes.isEmpty()) {
                            runOnUiThread {
                                finishError("OCR_FAILED", "無法讀取所選圖片。")
                            }
                            return@execute
                        }
                        val bitmap = OfflineOcrHelper.decodeOrientedBitmap(bytes)
                        if (bitmap == null) {
                            runOnUiThread {
                                finishError("OCR_FAILED", "無法解碼圖片內容。")
                            }
                            return@execute
                        }
                        OfflineOcrHelper.recognizeBitmap(
                            applicationContext,
                            bitmap,
                            onSuccess = { boxes ->
                                if (!bitmap.isRecycled) {
                                    bitmap.recycle()
                                }
                                runOnUiThread { finishSuccess(boxes) }
                            },
                            onError = { exc ->
                                if (!bitmap.isRecycled) {
                                    bitmap.recycle()
                                }
                                runOnUiThread {
                                    finishError(
                                        "OCR_FAILED",
                                        exc.message ?: "本地 OCR 辨識失敗。",
                                    )
                                }
                            },
                        )
                    } catch (exc: Exception) {
                        runOnUiThread {
                            finishError("OCR_FAILED", exc.message ?: "讀取圖片失敗。")
                        }
                    }
                }
                return
            }
        }
        super.onActivityResult(requestCode, resultCode, data)
    }

    private fun finishSuccess(payload: Any?) {
        val result = pendingResult
        pendingResult = null
        result?.success(payload)
    }

    private fun finishError(code: String, message: String) {
        val result = pendingResult
        pendingResult = null
        result?.error(code, message, null)
    }
}
