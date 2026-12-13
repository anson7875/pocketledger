package dev.pocketledger.pocketledger_mobile

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Matrix
import androidx.exifinterface.media.ExifInterface
import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayInputStream
import kotlin.math.max
import kotlin.math.roundToInt

object OfflineOcrHelper {
    private const val MAX_OCR_DIMENSION = 1600

    @Volatile
    private var cachedEngine: RapidOcrCore? = null

    private fun getOrCreateEngine(context: Context): RapidOcrCore {
        cachedEngine?.let { return it }
        return synchronized(this) {
            cachedEngine ?: run {
                val assets = context.applicationContext.assets
                val detBytes = assets.open("ocr/ch_PP-OCRv4_det_infer.onnx").use { it.readBytes() }
                val clsBytes = assets.open("ocr/ch_ppocr_mobile_v2.0_cls_infer.onnx").use { it.readBytes() }
                val recBytes = assets.open("ocr/ch_PP-OCRv4_rec_infer.onnx").use { it.readBytes() }
                RapidOcrCore(detBytes, clsBytes, recBytes).also { cachedEngine = it }
            }
        }
    }

    fun recognizeBitmap(
        context: Context,
        bitmap: Bitmap,
        onSuccess: (List<HashMap<String, Any>>) -> Unit,
        onError: (Throwable) -> Unit,
    ) {
        try {
            val rgbImage = bitmapToRgbImage(bitmap)
            val boxes = getOrCreateEngine(context).recognizeAsChannelMaps(rgbImage)
            onSuccess(boxes)
        } catch (exc: Throwable) {
            onError(exc)
        }
    }

    private fun bitmapToRgbImage(bitmap: Bitmap): RgbImage {
        var working = downscaleIfNeeded(bitmap)
        var argbBitmap: Bitmap? = null
        try {
            val sourceForPixels = if (working.config == Bitmap.Config.ARGB_8888) {
                working
            } else {
                working.copy(Bitmap.Config.ARGB_8888, false).also { argbBitmap = it }
            }
            val w = sourceForPixels.width
            val h = sourceForPixels.height
            val rawPixels = IntArray(w * h)
            sourceForPixels.getPixels(rawPixels, 0, w, 0, 0, w, h)

            val rgbPixels = IntArray(w * h)
            for (i in rawPixels.indices) {
                val argb = rawPixels[i]
                val a = (argb ushr 24) and 0xFF
                if (a == 255) {
                    rgbPixels[i] = argb and 0x00FFFFFF
                } else if (a == 0) {
                    rgbPixels[i] = 0x00FFFFFF
                } else {
                    val r = (argb ushr 16) and 0xFF
                    val g = (argb ushr 8) and 0xFF
                    val b = argb and 0xFF
                    val invA = 255 - a
                    val outR = (r * a + 255 * invA) / 255
                    val outG = (g * a + 255 * invA) / 255
                    val outB = (b * a + 255 * invA) / 255
                    rgbPixels[i] = (outR shl 16) or (outG shl 8) or outB
                }
            }
            return RgbImage(width = w, height = h, pixels = rgbPixels)
        } finally {
            if (argbBitmap != null && argbBitmap !== working && !argbBitmap!!.isRecycled) {
                argbBitmap!!.recycle()
            }
            if (working !== bitmap && !working.isRecycled) {
                working.recycle()
            }
        }
    }

    fun decodeOrientedBitmap(
        bytes: ByteArray,
        fallbackRotationDegrees: Float = 0f,
    ): Bitmap? {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
        if (bounds.outWidth <= 0 || bounds.outHeight <= 0) {
            return null
        }

        var sampleSize = 1
        while (
            (bounds.outWidth / sampleSize) > MAX_OCR_DIMENSION ||
            (bounds.outHeight / sampleSize) > MAX_OCR_DIMENSION
        ) {
            sampleSize *= 2
        }

        val decodeOpts = BitmapFactory.Options().apply { inSampleSize = sampleSize }
        val decoded = BitmapFactory.decodeByteArray(bytes, 0, bytes.size, decodeOpts)
            ?: return null

        val orientation = try {
            ExifInterface(ByteArrayInputStream(bytes)).getAttributeInt(
                ExifInterface.TAG_ORIENTATION,
                ExifInterface.ORIENTATION_NORMAL,
            )
        } catch (_: Throwable) {
            ExifInterface.ORIENTATION_NORMAL
        }

        val rotationDegrees = when (orientation) {
            ExifInterface.ORIENTATION_ROTATE_90 -> 90f
            ExifInterface.ORIENTATION_ROTATE_180 -> 180f
            ExifInterface.ORIENTATION_ROTATE_270 -> 270f
            else -> fallbackRotationDegrees
        }
        val rotated = rotateBitmapIfNeeded(decoded, rotationDegrees)
        val scaled = downscaleIfNeeded(rotated)
        if (scaled !== rotated && !rotated.isRecycled) {
            rotated.recycle()
        }
        return scaled
    }

    fun rotateBitmapIfNeeded(source: Bitmap, rotationDegrees: Float): Bitmap {
        if (rotationDegrees == 0f) {
            return source
        }
        val matrix = Matrix().apply { postRotate(rotationDegrees) }
        val rotated = Bitmap.createBitmap(
            source,
            0,
            0,
            source.width,
            source.height,
            matrix,
            true,
        )
        if (rotated !== source && !source.isRecycled) {
            source.recycle()
        }
        return rotated
    }

    fun boxesToJson(boxes: List<Map<String, Any>>): String {
        val arr = JSONArray()
        for (box in boxes) {
            val obj = JSONObject()
            obj.put("text", box["text"])
            obj.put("xLeft", box["xLeft"])
            obj.put("xRight", box["xRight"])
            obj.put("yCenter", box["yCenter"])
            obj.put("height", box["height"])
            obj.put("score", box["score"])
            arr.put(obj)
        }
        return arr.toString()
    }

    fun jsonToBoxes(rawJson: String): List<HashMap<String, Any>> {
        val arr = JSONArray(rawJson)
        val out = ArrayList<HashMap<String, Any>>(arr.length())
        for (i in 0 until arr.length()) {
            val obj = arr.getJSONObject(i)
            val map = HashMap<String, Any>(6)
            map["text"] = obj.getString("text")
            map["xLeft"] = obj.getDouble("xLeft")
            map["xRight"] = obj.getDouble("xRight")
            map["yCenter"] = obj.getDouble("yCenter")
            map["height"] = obj.getDouble("height")
            map["score"] = obj.getDouble("score")
            out.add(map)
        }
        return out
    }

    internal fun downscaleIfNeeded(bitmap: Bitmap): Bitmap {
        val maxDim = max(bitmap.width, bitmap.height)
        if (maxDim <= MAX_OCR_DIMENSION) {
            return bitmap
        }
        val scale = MAX_OCR_DIMENSION.toFloat() / maxDim.toFloat()
        val targetW = max(1, (bitmap.width * scale).roundToInt())
        val targetH = max(1, (bitmap.height * scale).roundToInt())
        return Bitmap.createScaledBitmap(bitmap, targetW, targetH, true)
    }
}
