package dev.pocketledger.pocketledger_mobile

import android.app.Activity
import android.content.Intent
import android.graphics.Color
import android.graphics.ImageFormat
import android.os.Bundle
import android.view.Gravity
import android.view.MotionEvent
import android.view.ViewGroup
import android.widget.Button
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.TextView
import androidx.activity.ComponentActivity
import androidx.camera.core.Camera
import androidx.camera.core.CameraSelector
import androidx.camera.core.FocusMeteringAction
import androidx.camera.core.ImageCapture
import androidx.camera.core.ImageCaptureException
import androidx.camera.core.ImageProxy
import androidx.camera.core.Preview
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.camera.view.PreviewView
import androidx.core.content.ContextCompat
import java.util.concurrent.Executors

class ReceiptCameraActivity : ComponentActivity() {
    companion object {
        const val EXTRA_OCR_BOXES_JSON = "extra_ocr_boxes_json"
        const val EXTRA_ERROR_CODE = "extra_error_code"
        const val EXTRA_ERROR_MESSAGE = "extra_error_message"
    }

    private lateinit var previewView: PreviewView
    private lateinit var statusLabel: TextView
    private lateinit var shutterButton: Button
    private lateinit var torchButton: Button
    private var imageCapture: ImageCapture? = null
    private var boundCamera: Camera? = null
    private var torchEnabled = false
    private val captureExecutor = Executors.newSingleThreadExecutor()
    private var capturing = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)

        val root = FrameLayout(this).apply {
            setBackgroundColor(Color.BLACK)
        }

        previewView = PreviewView(this).apply {
            layoutParams = FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT,
            )
            setOnTouchListener { _, event ->
                if (event.action == MotionEvent.ACTION_UP) {
                    focusAt(event.x, event.y)
                }
                true
            }
        }
        root.addView(previewView)

        statusLabel = TextView(this).apply {
            text = "輕觸畫面對焦・對準收據（純記憶體離線辨識，不保留原圖）"
            setTextColor(Color.WHITE)
            setBackgroundColor(0x88000000.toInt())
            setPadding(32, 20, 32, 20)
            gravity = Gravity.CENTER
        }
        root.addView(
            statusLabel,
            FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
                Gravity.TOP,
            ),
        )

        val controls = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER
            setBackgroundColor(0x99000000.toInt())
            setPadding(24, 28, 24, 48)
        }

        val cancelBtn = Button(this).apply {
            text = "取消"
            setOnClickListener {
                setResult(Activity.RESULT_CANCELED)
                finish()
            }
        }
        torchButton = Button(this).apply {
            text = "閃光燈"
            isEnabled = false
            setOnClickListener { toggleTorch() }
        }
        shutterButton = Button(this).apply {
            text = "拍攝收據"
            setOnClickListener { takeInMemoryPhoto() }
        }

        controls.addView(cancelBtn)
        controls.addView(
            android.view.View(this).apply {
                layoutParams = LinearLayout.LayoutParams(24, 1)
            },
        )
        controls.addView(torchButton)
        controls.addView(
            android.view.View(this).apply {
                layoutParams = LinearLayout.LayoutParams(24, 1)
            },
        )
        controls.addView(shutterButton)

        root.addView(
            controls,
            FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
                Gravity.BOTTOM,
            ),
        )

        setContentView(root)
        startCamera()
    }

    override fun onDestroy() {
        super.onDestroy()
        captureExecutor.shutdown()
    }

    private fun startCamera() {
        val providerFuture = ProcessCameraProvider.getInstance(this)
        providerFuture.addListener(
            {
                try {
                    val provider = providerFuture.get()
                    val preview = Preview.Builder().build().apply {
                        surfaceProvider = previewView.surfaceProvider
                    }
                    val capture = ImageCapture.Builder()
                        .setCaptureMode(ImageCapture.CAPTURE_MODE_MINIMIZE_LATENCY)
                        .build()
                    imageCapture = capture
                    provider.unbindAll()
                    val camera = provider.bindToLifecycle(
                        this,
                        CameraSelector.DEFAULT_BACK_CAMERA,
                        preview,
                        capture,
                    )
                    boundCamera = camera
                    val hasFlash = camera.cameraInfo.hasFlashUnit()
                    torchButton.isEnabled = hasFlash
                    torchButton.text = if (hasFlash) "閃光燈：關" else "無閃光燈"
                } catch (exc: Exception) {
                    finishWithError("CAMERA_UNAVAILABLE", exc.message ?: "無法開啟後置相機。")
                }
            },
            ContextCompat.getMainExecutor(this),
        )
    }

    private fun focusAt(x: Float, y: Float) {
        val camera = boundCamera ?: return
        val point = previewView.meteringPointFactory.createPoint(x, y)
        val action = FocusMeteringAction.Builder(
            point,
            FocusMeteringAction.FLAG_AF or FocusMeteringAction.FLAG_AE,
        ).build()
        camera.cameraControl.startFocusAndMetering(action)
    }

    private fun toggleTorch() {
        val camera = boundCamera ?: return
        if (!camera.cameraInfo.hasFlashUnit()) {
            return
        }
        torchEnabled = !torchEnabled
        camera.cameraControl.enableTorch(torchEnabled)
        torchButton.text = if (torchEnabled) "閃光燈：開" else "閃光燈：關"
    }

    private fun takeInMemoryPhoto() {
        val capture = imageCapture ?: return
        if (capturing) {
            return
        }
        capturing = true
        shutterButton.isEnabled = false
        torchButton.isEnabled = false
        statusLabel.text = "記憶體離線 PP-OCRv4 辨識中…"

        capture.takePicture(
            captureExecutor,
            object : ImageCapture.OnImageCapturedCallback() {
                override fun onCaptureSuccess(image: ImageProxy) {
                    var rawBitmap: android.graphics.Bitmap? = null
                    var oriented: android.graphics.Bitmap? = null
                    try {
                        val rotation = image.imageInfo.rotationDegrees.toFloat()
                        val targetBitmap: android.graphics.Bitmap = if (
                            image.format == ImageFormat.JPEG && image.planes.isNotEmpty()
                        ) {
                            val buffer = image.planes[0].buffer
                            val bytes = ByteArray(buffer.remaining())
                            buffer.get(bytes)
                            OfflineOcrHelper.decodeOrientedBitmap(
                                bytes,
                                fallbackRotationDegrees = rotation,
                            ) ?: throw IllegalStateException("無法解碼拍攝的收據影像。")
                        } else {
                            rawBitmap = image.toBitmap()
                            val downscaled = OfflineOcrHelper.downscaleIfNeeded(rawBitmap)
                            val rotated = OfflineOcrHelper.rotateBitmapIfNeeded(
                                downscaled,
                                rotation,
                            )
                            if (downscaled !== rawBitmap && downscaled !== rotated && !downscaled.isRecycled) {
                                downscaled.recycle()
                            }
                            rotated
                        }
                        oriented = targetBitmap
                        OfflineOcrHelper.recognizeBitmap(
                            applicationContext,
                            targetBitmap,
                            onSuccess = { boxes ->
                                runOnUiThread {
                                    val resultIntent = Intent().apply {
                                        putExtra(
                                            EXTRA_OCR_BOXES_JSON,
                                            OfflineOcrHelper.boxesToJson(boxes),
                                        )
                                    }
                                    setResult(Activity.RESULT_OK, resultIntent)
                                    finish()
                                }
                            },
                            onError = { exc ->
                                runOnUiThread {
                                    finishWithError(
                                        "OCR_FAILED",
                                        exc.message ?: "本地 OCR 辨識失敗。",
                                    )
                                }
                            },
                        )
                    } catch (exc: Throwable) {
                        runOnUiThread {
                            finishWithError("OCR_FAILED", exc.message ?: "影像記憶體處理失敗。")
                        }
                    } finally {
                        if (oriented != null && !oriented.isRecycled) {
                            oriented.recycle()
                        }
                        if (rawBitmap != null && rawBitmap !== oriented && !rawBitmap.isRecycled) {
                            rawBitmap.recycle()
                        }
                        image.close()
                    }
                }

                override fun onError(exception: ImageCaptureException) {
                    runOnUiThread {
                        finishWithError(
                            "CAMERA_CAPTURE_FAILED",
                            exception.message ?: "拍照失敗。",
                        )
                    }
                }
            },
        )
    }

    private fun finishWithError(code: String, message: String) {
        val data = Intent().apply {
            putExtra(EXTRA_ERROR_CODE, code)
            putExtra(EXTRA_ERROR_MESSAGE, message)
        }
        setResult(Activity.RESULT_FIRST_USER, data)
        finish()
    }
}
