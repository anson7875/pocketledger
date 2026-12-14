package dev.pocketledger.pocketledger_mobile

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.provider.ContactsContract
import android.view.WindowManager
import androidx.biometric.BiometricManager
import androidx.biometric.BiometricPrompt
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

class MainActivity : FlutterFragmentActivity() {
    companion object {
        private const val OCR_CHANNEL_NAME = "pocketledger/offline_ocr"
        private const val FILES_CHANNEL_NAME = "pocketledger/local_files"
        private const val SECURITY_CHANNEL_NAME = "pocketledger/app_security"
        private const val REQ_CAMERA_PERMISSION = 4101
        private const val REQ_CAMERA_CAPTURE = 4102
        private const val REQ_GALLERY_PICK = 4103
        private const val REQ_CONTACT_PICK = 4201
        private const val REQ_CREATE_DOCUMENT = 4202
        private const val REQ_OPEN_DOCUMENT = 4203
        private const val REQ_QR_CAMERA_PERMISSION = 4204
        private const val REQ_QR_SCAN = 4205
    }

    private var pendingOcrResult: MethodChannel.Result? = null
    private var pendingFilesResult: MethodChannel.Result? = null
    private var pendingAuthResult: MethodChannel.Result? = null
    private var pendingSaveContent: String? = null
    private var filesChannel: MethodChannel? = null
    private var initialDeepLink: String? = null
    private val ioExecutor = Executors.newSingleThreadExecutor()

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        extractDeepLink(intent)?.let { initialDeepLink = it }

        MethodChannel(messenger, OCR_CHANNEL_NAME).setMethodCallHandler { call, result ->
            when (call.method) {
                "scanFromCamera" -> {
                    if (!beginPendingOcrCall(result)) {
                        return@setMethodCallHandler
                    }
                    startCameraFlow()
                }
                "scanFromGallery" -> {
                    if (!beginPendingOcrCall(result)) {
                        return@setMethodCallHandler
                    }
                    startGalleryFlow()
                }
                else -> result.notImplemented()
            }
        }

        val channel = MethodChannel(messenger, FILES_CHANNEL_NAME)
        filesChannel = channel
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "pickContactName" -> {
                    if (!beginPendingFilesCall(result)) {
                        return@setMethodCallHandler
                    }
                    startContactPickFlow()
                }
                "saveTextFile" -> {
                    val filename = call.argument<String>("filename") ?: "pocketledger.txt"
                    val mimeType = call.argument<String>("mimeType") ?: "text/plain"
                    val content = call.argument<String>("content") ?: ""
                    if (!beginPendingFilesCall(result)) {
                        return@setMethodCallHandler
                    }
                    startCreateDocumentFlow(filename, mimeType, content)
                }
                "pickTextFile" -> {
                    val mimeTypes = call.argument<List<String>>("mimeTypes")
                        ?: listOf("application/json", "text/plain")
                    if (!beginPendingFilesCall(result)) {
                        return@setMethodCallHandler
                    }
                    startOpenDocumentFlow(mimeTypes)
                }
                "shareText" -> {
                    val text = call.argument<String>("text") ?: ""
                    val subject = call.argument<String>("subject")
                    val sendIntent = Intent(Intent.ACTION_SEND).apply {
                        type = "text/plain"
                        putExtra(Intent.EXTRA_TEXT, text)
                        if (!subject.isNullOrBlank()) {
                            putExtra(Intent.EXTRA_SUBJECT, subject)
                        }
                    }
                    startActivity(Intent.createChooser(sendIntent, subject ?: "分享內容"))
                    result.success(null)
                }
                "scanQrCode" -> {
                    if (!beginPendingFilesCall(result)) {
                        return@setMethodCallHandler
                    }
                    startQrScanFlow()
                }
                "getInitialDeepLink" -> {
                    val link = initialDeepLink
                    initialDeepLink = null
                    result.success(link)
                }
                else -> result.notImplemented()
            }
        }

        MethodChannel(messenger, SECURITY_CHANNEL_NAME).setMethodCallHandler { call, result ->
            when (call.method) {
                "canAuthenticate" -> {
                    val authenticators =
                        BiometricManager.Authenticators.BIOMETRIC_WEAK or
                            BiometricManager.Authenticators.DEVICE_CREDENTIAL
                    val status = BiometricManager.from(this).canAuthenticate(authenticators)
                    result.success(status == BiometricManager.BIOMETRIC_SUCCESS)
                }
                "authenticate" -> {
                    val reason = call.argument<String>("reason") ?: "請驗證身分以解鎖 PocketLedger"
                    startBiometricAuth(reason, result)
                }
                "setFlagSecure" -> {
                    val enabled = call.argument<Boolean>("enabled") ?: false
                    runOnUiThread {
                        if (enabled) {
                            window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
                        } else {
                            window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                        }
                    }
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        extractDeepLink(intent)?.let { deepLink ->
            initialDeepLink = deepLink
            filesChannel?.invokeMethod("onDeepLink", deepLink)
        }
    }

    private fun extractDeepLink(targetIntent: Intent?): String? {
        val uri = targetIntent?.data ?: return null
        return if (uri.scheme.equals("pocketledger", ignoreCase = true)) {
            uri.toString()
        } else {
            null
        }
    }

    override fun onDestroy() {
        super.onDestroy()
        ioExecutor.shutdown()
    }

    private fun beginPendingOcrCall(result: MethodChannel.Result): Boolean {
        if (pendingOcrResult != null) {
            result.error("OCR_BUSY", "正在進行另一筆收據辨識，請稍候。", null)
            return false
        }
        pendingOcrResult = result
        return true
    }

    private fun beginPendingFilesCall(result: MethodChannel.Result): Boolean {
        if (pendingFilesResult != null) {
            result.error("FILES_BUSY", "正在處理另一項檔案或聯絡人操作，請稍候。", null)
            return false
        }
        pendingFilesResult = result
        return true
    }

    private fun startCameraFlow() {
        val hasCamera = packageManager.hasSystemFeature(PackageManager.FEATURE_CAMERA_ANY)
        if (!hasCamera) {
            finishOcrError("CAMERA_UNAVAILABLE", "目前裝置未偵測到相機。")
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

    private fun startContactPickFlow() {
        try {
            val intent = Intent(Intent.ACTION_PICK, ContactsContract.Contacts.CONTENT_URI)
            @Suppress("DEPRECATION")
            startActivityForResult(intent, REQ_CONTACT_PICK)
        } catch (exc: Exception) {
            finishFilesError("CONTACT_UNAVAILABLE", exc.message ?: "目前裝置無法開啟聯絡人選擇器。")
        }
    }

    private fun startCreateDocumentFlow(filename: String, mimeType: String, content: String) {
        try {
            pendingSaveContent = content
            val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                addCategory(Intent.CATEGORY_OPENABLE)
                type = mimeType
                putExtra(Intent.EXTRA_TITLE, filename)
            }
            @Suppress("DEPRECATION")
            startActivityForResult(intent, REQ_CREATE_DOCUMENT)
        } catch (exc: Exception) {
            pendingSaveContent = null
            finishFilesError("SAVE_FAILED", exc.message ?: "無法開啟檔案儲存對話框。")
        }
    }

    private fun startOpenDocumentFlow(mimeTypes: List<String>) {
        try {
            val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                addCategory(Intent.CATEGORY_OPENABLE)
                type = "*/*"
                if (mimeTypes.isNotEmpty()) {
                    putExtra(Intent.EXTRA_MIME_TYPES, mimeTypes.toTypedArray())
                }
            }
            @Suppress("DEPRECATION")
            startActivityForResult(intent, REQ_OPEN_DOCUMENT)
        } catch (exc: Exception) {
            finishFilesError("OPEN_FAILED", exc.message ?: "無法開啟檔案選擇器。")
        }
    }

    private fun startQrScanFlow() {
        val hasCamera = packageManager.hasSystemFeature(PackageManager.FEATURE_CAMERA_ANY)
        if (!hasCamera) {
            finishFilesError("CAMERA_UNAVAILABLE", "目前裝置未偵測到相機，請改用貼上分享連結。")
            return
        }
        val granted = ContextCompat.checkSelfPermission(
            this,
            Manifest.permission.CAMERA,
        ) == PackageManager.PERMISSION_GRANTED
        if (granted) {
            launchQrScanActivity()
        } else {
            ActivityCompat.requestPermissions(
                this,
                arrayOf(Manifest.permission.CAMERA),
                REQ_QR_CAMERA_PERMISSION,
            )
        }
    }

    private fun launchQrScanActivity() {
        val intent = Intent(this, QrScanActivity::class.java)
        @Suppress("DEPRECATION")
        startActivityForResult(intent, REQ_QR_SCAN)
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
                finishOcrError("PERMISSION_DENIED", "尚未取得相機權限。")
            }
            return
        }
        if (requestCode == REQ_QR_CAMERA_PERMISSION) {
            val granted = grantResults.isNotEmpty() &&
                grantResults[0] == PackageManager.PERMISSION_GRANTED
            if (granted) {
                launchQrScanActivity()
            } else {
                finishFilesError("PERMISSION_DENIED", "尚未取得相機權限。")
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
                    finishOcrSuccess(null)
                    return
                }
                if (resultCode == Activity.RESULT_FIRST_USER) {
                    val code = data.getStringExtra(ReceiptCameraActivity.EXTRA_ERROR_CODE)
                        ?: "OCR_FAILED"
                    val msg = data.getStringExtra(ReceiptCameraActivity.EXTRA_ERROR_MESSAGE)
                        ?: "本地 OCR 辨識失敗。"
                    finishOcrError(code, msg)
                    return
                }
                val rawJson = data.getStringExtra(ReceiptCameraActivity.EXTRA_OCR_BOXES_JSON)
                if (rawJson.isNullOrEmpty()) {
                    finishOcrSuccess(emptyList<Map<String, Any>>())
                    return
                }
                try {
                    finishOcrSuccess(OfflineOcrHelper.jsonToBoxes(rawJson))
                } catch (exc: Exception) {
                    finishOcrError("OCR_FAILED", exc.message ?: "OCR 結果解析失敗。")
                }
                return
            }

            REQ_GALLERY_PICK -> {
                if (resultCode != Activity.RESULT_OK || data?.data == null) {
                    finishOcrSuccess(null)
                    return
                }
                val uri = data.data!!
                ioExecutor.execute {
                    try {
                        val bytes = contentResolver.openInputStream(uri)?.use { it.readBytes() }
                        if (bytes == null || bytes.isEmpty()) {
                            runOnUiThread {
                                finishOcrError("OCR_FAILED", "無法讀取所選圖片。")
                            }
                            return@execute
                        }
                        val bitmap = OfflineOcrHelper.decodeOrientedBitmap(bytes)
                        if (bitmap == null) {
                            runOnUiThread {
                                finishOcrError("OCR_FAILED", "無法解碼圖片內容。")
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
                                runOnUiThread { finishOcrSuccess(boxes) }
                            },
                            onError = { exc ->
                                if (!bitmap.isRecycled) {
                                    bitmap.recycle()
                                }
                                runOnUiThread {
                                    finishOcrError(
                                        "OCR_FAILED",
                                        exc.message ?: "本地 OCR 辨識失敗。",
                                    )
                                }
                            },
                        )
                    } catch (exc: Throwable) {
                        runOnUiThread {
                            finishOcrError("OCR_FAILED", exc.message ?: "讀取圖片失敗。")
                        }
                    }
                }
                return
            }

            REQ_CONTACT_PICK -> {
                if (resultCode != Activity.RESULT_OK || data?.data == null) {
                    finishFilesSuccess(null)
                    return
                }
                val contactUri = data.data!!
                ioExecutor.execute {
                    try {
                        var displayName: String? = null
                        val projection = arrayOf(ContactsContract.Contacts.DISPLAY_NAME)
                        contentResolver.query(contactUri, projection, null, null, null)?.use { cursor ->
                            if (cursor.moveToFirst()) {
                                val idx = cursor.getColumnIndex(ContactsContract.Contacts.DISPLAY_NAME)
                                if (idx >= 0) {
                                    displayName = cursor.getString(idx)?.trim()
                                }
                            }
                        }
                        runOnUiThread { finishFilesSuccess(displayName) }
                    } catch (exc: Exception) {
                        runOnUiThread {
                            finishFilesError("CONTACT_FAILED", exc.message ?: "無法讀取所選聯絡人名稱。")
                        }
                    }
                }
                return
            }

            REQ_CREATE_DOCUMENT -> {
                val content = pendingSaveContent
                pendingSaveContent = null
                if (resultCode != Activity.RESULT_OK || data?.data == null || content == null) {
                    finishFilesSuccess(false)
                    return
                }
                val uri = data.data!!
                ioExecutor.execute {
                    try {
                        contentResolver.openOutputStream(uri)?.use { stream ->
                            stream.write(content.toByteArray(Charsets.UTF_8))
                            stream.flush()
                        } ?: throw IllegalStateException("無法寫入目標檔案。")
                        runOnUiThread { finishFilesSuccess(true) }
                    } catch (exc: Exception) {
                        runOnUiThread {
                            finishFilesError("SAVE_FAILED", exc.message ?: "寫入檔案失敗。")
                        }
                    }
                }
                return
            }

            REQ_OPEN_DOCUMENT -> {
                if (resultCode != Activity.RESULT_OK || data?.data == null) {
                    finishFilesSuccess(null)
                    return
                }
                val uri = data.data!!
                ioExecutor.execute {
                    try {
                        val content = contentResolver.openInputStream(uri)
                            ?.bufferedReader(Charsets.UTF_8)
                            ?.use { it.readText() }
                            ?: throw IllegalStateException("無法讀取檔案內容。")
                        runOnUiThread { finishFilesSuccess(content) }
                    } catch (exc: Exception) {
                        runOnUiThread {
                            finishFilesError("OPEN_FAILED", exc.message ?: "讀取檔案失敗。")
                        }
                    }
                }
                return
            }

            REQ_QR_SCAN -> {
                if (resultCode != Activity.RESULT_OK || data == null) {
                    finishFilesSuccess(null)
                    return
                }
                val text = data.getStringExtra(QrScanActivity.EXTRA_QR_TEXT)?.trim()
                finishFilesSuccess(if (text.isNullOrEmpty()) null else text)
                return
            }
        }
        super.onActivityResult(requestCode, resultCode, data)
    }

    private fun finishOcrSuccess(payload: Any?) {
        val result = pendingOcrResult
        pendingOcrResult = null
        result?.success(payload)
    }

    private fun finishOcrError(code: String, message: String) {
        val result = pendingOcrResult
        pendingOcrResult = null
        result?.error(code, message, null)
    }

    private fun finishFilesSuccess(payload: Any?) {
        val result = pendingFilesResult
        pendingFilesResult = null
        result?.success(payload)
    }

    private fun finishFilesError(code: String, message: String) {
        val result = pendingFilesResult
        pendingFilesResult = null
        result?.error(code, message, null)
    }

    private fun startBiometricAuth(reason: String, result: MethodChannel.Result) {
        if (pendingAuthResult != null) {
            result.success("failed")
            return
        }
        val authenticators =
            BiometricManager.Authenticators.BIOMETRIC_WEAK or
                BiometricManager.Authenticators.DEVICE_CREDENTIAL
        val status = BiometricManager.from(this).canAuthenticate(authenticators)
        if (status != BiometricManager.BIOMETRIC_SUCCESS) {
            result.success("not_available")
            return
        }
        pendingAuthResult = result
        runOnUiThread {
            try {
                val prompt = BiometricPrompt(
                    this,
                    ContextCompat.getMainExecutor(this),
                    object : BiometricPrompt.AuthenticationCallback() {
                        override fun onAuthenticationSucceeded(
                            authResult: BiometricPrompt.AuthenticationResult,
                        ) {
                            finishAuth("authenticated")
                        }

                        override fun onAuthenticationError(
                            errorCode: Int,
                            errString: CharSequence,
                        ) {
                            finishAuth("failed")
                        }

                        override fun onAuthenticationFailed() {
                            // Keep prompt open for user retry until succeeded or error/cancelled.
                        }
                    },
                )
                val promptInfo = BiometricPrompt.PromptInfo.Builder()
                    .setTitle("解鎖 PocketLedger")
                    .setSubtitle(reason)
                    .setAllowedAuthenticators(authenticators)
                    .build()
                prompt.authenticate(promptInfo)
            } catch (_: Exception) {
                finishAuth("failed")
            }
        }
    }

    private fun finishAuth(outcome: String) {
        val result = pendingAuthResult
        pendingAuthResult = null
        result?.success(outcome)
    }
}
