package dev.pocketledger.pocketledger_mobile

import ai.onnxruntime.OnnxTensor
import ai.onnxruntime.OrtEnvironment
import ai.onnxruntime.OrtSession
import java.nio.FloatBuffer
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.cos
import kotlin.math.floor
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt
import kotlin.math.sin

data class RgbImage(
    val width: Int,
    val height: Int,
    val pixels: IntArray, // packed 0x00RRGGBB
)

data class OcrPoint(
    val x: Float,
    val y: Float,
)

data class RapidOcrBox(
    val quad: List<OcrPoint>, // 4 points clockwise: TL, TR, BR, BL
    val text: String,
    val score: Double,
)

/**
 * Pure-Kotlin CPU implementation of RapidOCR (PP-OCRv4 det + mobile v2 cls + PP-OCRv4 rec)
 * with zero `android.*` dependencies so it runs identically on Android and JVM tests.
 */
class RapidOcrCore(
    detModelBytes: ByteArray,
    clsModelBytes: ByteArray,
    recModelBytes: ByteArray,
) : AutoCloseable {

    companion object {
        private const val MAX_SIDE_LEN = 1600
        private const val MIN_SIDE_LEN = 30
        private const val MIN_HEIGHT = 30
        private const val WIDTH_HEIGHT_RATIO = 8.0f

        private const val DET_LIMIT_SIDE_LEN = 736
        private const val DET_MAX_SIDE_LEN = 1280
        private const val DET_THRESH = 0.3f
        private const val DET_BOX_THRESH = 0.5f
        private const val DET_UNCLIP_RATIO = 1.6f
        private const val DET_MIN_SIZE = 3.0f
        private const val DET_MAX_CANDIDATES = 1000

        private const val CLS_IMG_H = 48
        private const val CLS_IMG_W = 192
        private const val CLS_BATCH_NUM = 6
        private const val CLS_THRESH = 0.9f

        private const val REC_IMG_H = 48
        private const val REC_IMG_W = 320
        private const val REC_BATCH_NUM = 6

        private const val TEXT_SCORE_THRESH = 0.5f
        private const val MIN_SKEW_DEGREES = 1.5
        private const val MAX_SKEW_DEGREES = 35.0
    }

    private val env: OrtEnvironment = OrtEnvironment.getEnvironment()
    private val detSession: OrtSession
    private val clsSession: OrtSession
    private val recSession: OrtSession
    private val detInputName: String
    private val clsInputName: String
    private val recInputName: String
    private val charList: List<String>

    init {
        val threads = min(4, Runtime.getRuntime().availableProcessors().coerceAtLeast(1))
        val sessionOptions = OrtSession.SessionOptions().apply {
            setOptimizationLevel(OrtSession.SessionOptions.OptLevel.ALL_OPT)
            setIntraOpNumThreads(threads)
        }
        try {
            detSession = env.createSession(detModelBytes, sessionOptions)
            clsSession = env.createSession(clsModelBytes, sessionOptions)
            recSession = env.createSession(recModelBytes, sessionOptions)
            detInputName = detSession.inputNames.first()
            clsInputName = clsSession.inputNames.first()
            recInputName = recSession.inputNames.first()

            val rawCharMeta = extractCharacterDictFromOnnxBytes(recModelBytes)
                ?: recSession.metadata.customMetadata["character"]
                ?: error("PP-OCRv4 recognition ONNX model is missing 'character' metadata.")
            val trimmed = if (rawCharMeta.endsWith("\n")) {
                rawCharMeta.dropLast(1)
            } else {
                rawCharMeta
            }
            val baseChars = trimmed.split('\n').map { it.trimEnd('\r') }
            charList = ArrayList<String>(baseChars.size + 2).apply {
                add("blank")
                addAll(baseChars)
                add(" ")
            }
            require(charList.size == 6625) {
                "Unexpected PP-OCRv4 character vocabulary size: ${charList.size} (expected 6625)."
            }
        } finally {
            sessionOptions.close()
        }
    }

    private fun extractCharacterDictFromOnnxBytes(modelBytes: ByteArray): String? {
        val marker = byteArrayOf(
            0x0A, 0x09,
            'c'.code.toByte(), 'h'.code.toByte(), 'a'.code.toByte(), 'r'.code.toByte(),
            'a'.code.toByte(), 'c'.code.toByte(), 't'.code.toByte(), 'e'.code.toByte(), 'r'.code.toByte(),
            0x12,
        )
        val limit = modelBytes.size - marker.size
        var matchIdx = -1
        for (i in 0..limit) {
            var matched = true
            for (j in marker.indices) {
                if (modelBytes[i + j] != marker[j]) {
                    matched = false
                    break
                }
            }
            if (matched) {
                matchIdx = i
                break
            }
        }
        if (matchIdx < 0) {
            return null
        }
        var pos = matchIdx + marker.size
        var length = 0
        var shift = 0
        while (pos < modelBytes.size) {
            val b = modelBytes[pos].toInt() and 0xFF
            pos++
            length = length or ((b and 0x7F) shl shift)
            if ((b and 0x80) == 0) {
                break
            }
            shift += 7
            if (shift > 28) {
                return null
            }
        }
        if (length <= 0 || pos + length > modelBytes.size) {
            return null
        }
        return String(modelBytes, pos, length, Charsets.UTF_8)
    }

    override fun close() {
        detSession.close()
        clsSession.close()
        recSession.close()
    }

    fun recognizeBoxes(image: RgbImage): List<RapidOcrBox> {
        if (image.width <= 0 || image.height <= 0 || image.pixels.isEmpty()) {
            return emptyList()
        }
        var results = runSinglePass(image)
        if (results.isNotEmpty()) {
            val skewDeg = estimateSkewAngleDeg(results)
            if (abs(skewDeg) >= MIN_SKEW_DEGREES) {
                val rotated = rotateImageCcw(image, skewDeg)
                val secondPass = runSinglePass(rotated)
                if (secondPass.isNotEmpty()) {
                    results = secondPass
                }
            }
        }
        return results
    }

    fun recognizeAsChannelMaps(image: RgbImage): List<HashMap<String, Any>> {
        val boxes = recognizeBoxes(image)
        val out = ArrayList<HashMap<String, Any>>(boxes.size)
        for (box in boxes) {
            val text = box.text.trim()
            if (text.isEmpty() || box.quad.size < 4) {
                continue
            }
            val p0 = box.quad[0]
            val p1 = box.quad[1]
            val p2 = box.quad[2]
            val p3 = box.quad[3]

            var xLeft = Float.POSITIVE_INFINITY
            var xRight = Float.NEGATIVE_INFINITY
            var ySum = 0.0
            for (pt in box.quad) {
                if (pt.x < xLeft) xLeft = pt.x
                if (pt.x > xRight) xRight = pt.x
                ySum += pt.y
            }
            val yCenter = ySum / box.quad.size
            val leftH = hypot((p3.x - p0.x).toDouble(), (p3.y - p0.y).toDouble())
            val rightH = hypot((p2.x - p1.x).toDouble(), (p2.y - p1.y).toDouble())
            val height = max(1.0, (leftH + rightH) / 2.0)

            val map = HashMap<String, Any>(6)
            map["text"] = text
            map["xLeft"] = xLeft.toDouble()
            map["xRight"] = xRight.toDouble()
            map["yCenter"] = yCenter
            map["height"] = height
            map["score"] = box.score
            out.add(map)
        }
        return out
    }

    private fun runSinglePass(rawImage: RgbImage): List<RapidOcrBox> {
        val rawH = rawImage.height
        val rawW = rawImage.width

        val (preImg, ratioW, ratioH) = preprocessSideLengths(rawImage)
        val (paddedImg, padTop) = maybeAddLetterbox(preImg)

        val detBoxes = runTextDetector(paddedImg)
        if (detBoxes.isEmpty()) {
            return emptyList()
        }
        val sortedDetBoxes = sortBoxes(detBoxes)
        val crops = ArrayList<RgbImage>(sortedDetBoxes.size)
        for (quad in sortedDetBoxes) {
            crops.add(warpPerspectiveCrop(paddedImg, quad))
        }

        val orientedCrops = runTextClassifier(crops)
        val recResults = runTextRecognizer(orientedCrops)

        val finalBoxes = ArrayList<RapidOcrBox>(sortedDetBoxes.size)
        for (i in sortedDetBoxes.indices) {
            val (text, score) = recResults[i]
            if (score < TEXT_SCORE_THRESH || text.isBlank()) {
                continue
            }
            val origQuad = sortedDetBoxes[i].map { pt ->
                val ox = ((pt.x) * ratioW).coerceIn(0f, rawW.toFloat())
                val oy = ((pt.y - padTop) * ratioH).coerceIn(0f, rawH.toFloat())
                OcrPoint(ox, oy)
            }
            finalBoxes.add(RapidOcrBox(quad = origQuad, text = text, score = score.toDouble()))
        }
        return finalBoxes
    }

    private fun preprocessSideLengths(img: RgbImage): Triple<RgbImage, Float, Float> {
        var cur = img
        val maxVal = max(cur.width, cur.height)
        var ratioW = 1.0f
        var ratioH = 1.0f
        if (maxVal > MAX_SIDE_LEN) {
            val scale = MAX_SIDE_LEN.toFloat() / maxVal.toFloat()
            val newW = max(1, (cur.width * scale).roundToInt())
            val newH = max(1, (cur.height * scale).roundToInt())
            cur = resizeBilinear(cur, newW, newH)
            ratioW = img.width.toFloat() / cur.width.toFloat()
            ratioH = img.height.toFloat() / cur.height.toFloat()
        }
        val minVal = min(cur.width, cur.height)
        if (minVal < MIN_SIDE_LEN) {
            val scale = MIN_SIDE_LEN.toFloat() / minVal.toFloat()
            val newW = max(1, (cur.width * scale).roundToInt())
            val newH = max(1, (cur.height * scale).roundToInt())
            cur = resizeBilinear(cur, newW, newH)
            ratioW = img.width.toFloat() / cur.width.toFloat()
            ratioH = img.height.toFloat() / cur.height.toFloat()
        }
        return Triple(cur, ratioW, ratioH)
    }

    private fun maybeAddLetterbox(img: RgbImage): Pair<RgbImage, Int> {
        val h = img.height
        val w = img.width
        val tooWide = w.toFloat() / max(1, h).toFloat() > WIDTH_HEIGHT_RATIO
        if (h > MIN_HEIGHT && !tooWide) {
            return img to 0
        }
        val newH = max((w / WIDTH_HEIGHT_RATIO).toInt(), MIN_HEIGHT) * 2
        val padTop = abs(newH - h) / 2
        if (padTop <= 0) {
            return img to 0
        }
        val dstH = h + padTop * 2
        val outPixels = IntArray(w * dstH) { 0x00FFFFFF }
        System.arraycopy(img.pixels, 0, outPixels, padTop * w, w * h)
        return RgbImage(w, dstH, outPixels) to padTop
    }

    private fun runTextDetector(img: RgbImage): List<List<OcrPoint>> {
        val oriH = img.height
        val oriW = img.width
        val maxDim = max(oriH, oriW)
        val minDim = min(oriH, oriW)
        var ratio = when {
            maxDim > DET_MAX_SIDE_LEN -> DET_MAX_SIDE_LEN.toFloat() / max(1, maxDim).toFloat()
            minDim < DET_LIMIT_SIDE_LEN -> DET_LIMIT_SIDE_LEN.toFloat() / max(1, minDim).toFloat()
            else -> 1.0f
        }
        if (maxDim * ratio > DET_MAX_SIDE_LEN) {
            ratio = DET_MAX_SIDE_LEN.toFloat() / max(1, maxDim).toFloat()
        }
        val resizeH = max(32, ((oriH * ratio) / 32.0f).roundToInt() * 32)
        val resizeW = max(32, ((oriW * ratio) / 32.0f).roundToInt() * 32)

        val resized = if (resizeW == oriW && resizeH == oriH) {
            img
        } else {
            resizeBilinear(img, resizeW, resizeH)
        }

        val inputData = imageToBgrNchwSingle(resized)
        val shape = longArrayOf(1L, 3L, resizeH.toLong(), resizeW.toLong())
        val predMap: FloatArray
        OnnxTensor.createTensor(env, FloatBuffer.wrap(inputData), shape).use { tensor ->
            detSession.run(mapOf(detInputName to tensor)).use { result ->
                val outTensor = result[0] as OnnxTensor
                val buf = outTensor.floatBuffer
                predMap = FloatArray(buf.remaining())
                buf.get(predMap)
            }
        }

        val rawBoxes = dbPostProcess(predMap, resizeW, resizeH, oriW, oriH)
        val filtered = ArrayList<List<OcrPoint>>(rawBoxes.size)
        for (box in rawBoxes) {
            val ordered = orderPointsClockwise(box).map { pt ->
                OcrPoint(
                    pt.x.coerceIn(0f, (oriW - 1).toFloat()),
                    pt.y.coerceIn(0f, (oriH - 1).toFloat()),
                )
            }
            val rectW = hypot((ordered[1].x - ordered[0].x).toDouble(), (ordered[1].y - ordered[0].y).toDouble()).toInt()
            val rectH = hypot((ordered[3].x - ordered[0].x).toDouble(), (ordered[3].y - ordered[0].y).toDouble()).toInt()
            if (rectW <= 3 || rectH <= 3) {
                continue
            }
            filtered.add(ordered)
        }
        return filtered
    }

    internal fun dbPostProcess(
        predMap: FloatArray,
        mapW: Int,
        mapH: Int,
        destW: Int,
        destH: Int,
    ): List<List<OcrPoint>> {
        val total = mapW * mapH
        if (predMap.size < total || mapW <= 0 || mapH <= 0) {
            return emptyList()
        }

        val seg = BooleanArray(total)
        for (i in 0 until total) {
            seg[i] = predMap[i] > DET_THRESH
        }

        // 2x2 dilation matching OpenCV default anchor (1, 1)
        val dilated = BooleanArray(total)
        for (y in 0 until mapH) {
            val rowOff = y * mapW
            val prevRowOff = (y - 1) * mapW
            for (x in 0 until mapW) {
                var hit = seg[rowOff + x]
                if (!hit && x > 0) hit = seg[rowOff + x - 1]
                if (!hit && y > 0) hit = seg[prevRowOff + x]
                if (!hit && x > 0 && y > 0) hit = seg[prevRowOff + x - 1]
                dilated[rowOff + x] = hit
            }
        }

        val visited = BooleanArray(total)
        val queue = IntArray(total)
        val dxs = intArrayOf(-1, 0, 1, -1, 1, -1, 0, 1)
        val dys = intArrayOf(-1, -1, -1, 0, 0, 1, 1, 1)

        val outBoxes = ArrayList<List<OcrPoint>>()
        var candidateCount = 0

        for (startIdx in 0 until total) {
            if (!dilated[startIdx] || visited[startIdx]) {
                continue
            }
            if (candidateCount >= DET_MAX_CANDIDATES) {
                break
            }

            // BFS over 8-connected foreground component
            var head = 0
            var tail = 0
            queue[tail++] = startIdx
            visited[startIdx] = true
            val boundary = ArrayList<OcrPoint>()
            var compMinX = mapW
            var compMaxX = -1
            var compMinY = mapH
            var compMaxY = -1

            while (head < tail) {
                val cur = queue[head++]
                val cx = cur % mapW
                val cy = cur / mapW
                if (cx < compMinX) compMinX = cx
                if (cx > compMaxX) compMaxX = cx
                if (cy < compMinY) compMinY = cy
                if (cy > compMaxY) compMaxY = cy

                var isBoundary = cx == 0 || cy == 0 || cx == mapW - 1 || cy == mapH - 1
                if (!isBoundary) {
                    if (!dilated[cur - 1] || !dilated[cur + 1] ||
                        !dilated[cur - mapW] || !dilated[cur + mapW]
                    ) {
                        isBoundary = true
                    }
                }
                if (isBoundary) {
                    boundary.add(OcrPoint(cx.toFloat(), cy.toFloat()))
                }

                for (k in 0 until 8) {
                    val nx = cx + dxs[k]
                    val ny = cy + dys[k]
                    if (nx in 0 until mapW && ny in 0 until mapH) {
                        val nIdx = ny * mapW + nx
                        if (dilated[nIdx] && !visited[nIdx]) {
                            visited[nIdx] = true
                            queue[tail++] = nIdx
                        }
                    }
                }
            }

            if (tail < 4 || (compMaxX - compMinX) < 2 && (compMaxY - compMinY) < 2) {
                continue
            }
            candidateCount++

            val rect = minAreaRect(boundary) ?: continue
            val sside = min(rect.width, rect.height)
            if (sside < DET_MIN_SIZE) {
                continue
            }

            val miniBox = orderMiniBoxCorners(rect.corners)
            val score = boxScoreFast(predMap, mapW, mapH, miniBox)
            if (score < DET_BOX_THRESH) {
                continue
            }

            val area = rect.width * rect.height
            val perimeter = 2.0f * (rect.width + rect.height)
            if (perimeter <= 0f) {
                continue
            }
            val expandDist = area * DET_UNCLIP_RATIO / perimeter
            val unclippedW = rect.width + 2.0f * expandDist
            val unclippedH = rect.height + 2.0f * expandDist
            if (min(unclippedW, unclippedH) < DET_MIN_SIZE + 2.0f) {
                continue
            }

            val unclippedRect = expandMinAreaRect(rect, expandDist)
            val orderedUnclipped = orderMiniBoxCorners(unclippedRect.corners)
            val mapped = orderedUnclipped.map { pt ->
                val mx = (pt.x / mapW.toFloat() * destW.toFloat()).roundToInt().coerceIn(0, destW).toFloat()
                val my = (pt.y / mapH.toFloat() * destH.toFloat()).roundToInt().coerceIn(0, destH).toFloat()
                OcrPoint(mx, my)
            }
            outBoxes.add(mapped)
        }
        return outBoxes
    }

    private fun runTextClassifier(crops: List<RgbImage>): List<RgbImage> {
        if (crops.isEmpty()) {
            return emptyList()
        }
        val out = crops.toMutableList()
        val indices = crops.indices.sortedBy {
            val c = crops[it]
            c.width.toFloat() / max(1, c.height).toFloat()
        }

        val planeSize = CLS_IMG_H * CLS_IMG_W
        val sampleStride = 3 * planeSize

        for (beg in indices.indices step CLS_BATCH_NUM) {
            val end = min(indices.size, beg + CLS_BATCH_NUM)
            val batchSize = end - beg
            val batchBuf = FloatArray(batchSize * sampleStride)

            for (b in 0 until batchSize) {
                val crop = crops[indices[beg + b]]
                val ratio = crop.width.toFloat() / max(1, crop.height).toFloat()
                val resizedW = min(CLS_IMG_W, max(1, ceil((CLS_IMG_H * ratio).toDouble()).toInt()))
                val resized = resizeBilinear(crop, resizedW, CLS_IMG_H)
                writeBgrPaddedSample(resized, CLS_IMG_H, CLS_IMG_W, batchBuf, b * sampleStride)
            }

            val shape = longArrayOf(batchSize.toLong(), 3L, CLS_IMG_H.toLong(), CLS_IMG_W.toLong())
            val probs: FloatArray
            OnnxTensor.createTensor(env, FloatBuffer.wrap(batchBuf), shape).use { tensor ->
                clsSession.run(mapOf(clsInputName to tensor)).use { result ->
                    val outTensor = result[0] as OnnxTensor
                    val buf = outTensor.floatBuffer
                    probs = FloatArray(buf.remaining())
                    buf.get(probs)
                }
            }

            for (b in 0 until batchSize) {
                val p0 = probs[b * 2]
                val p180 = probs[b * 2 + 1]
                if (p180 > p0 && p180 > CLS_THRESH) {
                    val origIdx = indices[beg + b]
                    out[origIdx] = rotate180(out[origIdx])
                }
            }
        }
        return out
    }

    private fun runTextRecognizer(crops: List<RgbImage>): List<Pair<String, Float>> {
        if (crops.isEmpty()) {
            return emptyList()
        }
        val recRes = Array(crops.size) { "" to 0.0f }
        val indices = crops.indices.sortedBy {
            val c = crops[it]
            c.width.toFloat() / max(1, c.height).toFloat()
        }
        val baseWhRatio = REC_IMG_W.toFloat() / REC_IMG_H.toFloat()

        for (beg in indices.indices step REC_BATCH_NUM) {
            val end = min(indices.size, beg + REC_BATCH_NUM)
            val batchSize = end - beg

            var maxWhRatio = baseWhRatio
            for (b in 0 until batchSize) {
                val crop = crops[indices[beg + b]]
                val ratio = crop.width.toFloat() / max(1, crop.height).toFloat()
                if (ratio > maxWhRatio) {
                    maxWhRatio = ratio
                }
            }

            val batchImgW = max(1, (REC_IMG_H * maxWhRatio).toInt())
            val sampleStride = 3 * REC_IMG_H * batchImgW
            val batchBuf = FloatArray(batchSize * sampleStride)

            for (b in 0 until batchSize) {
                val crop = crops[indices[beg + b]]
                val ratio = crop.width.toFloat() / max(1, crop.height).toFloat()
                val resizedW = min(batchImgW, max(1, ceil((REC_IMG_H * ratio).toDouble()).toInt()))
                val resized = resizeBilinear(crop, resizedW, REC_IMG_H)
                writeBgrPaddedSample(resized, REC_IMG_H, batchImgW, batchBuf, b * sampleStride)
            }

            val shape = longArrayOf(batchSize.toLong(), 3L, REC_IMG_H.toLong(), batchImgW.toLong())
            val preds: FloatArray
            val outShape: LongArray
            OnnxTensor.createTensor(env, FloatBuffer.wrap(batchBuf), shape).use { tensor ->
                recSession.run(mapOf(recInputName to tensor)).use { result ->
                    val outTensor = result[0] as OnnxTensor
                    outShape = outTensor.info.shape
                    val buf = outTensor.floatBuffer
                    preds = FloatArray(buf.remaining())
                    buf.get(preds)
                }
            }

            val timeSteps = outShape[1].toInt()
            val numClasses = outShape[2].toInt()
            val decoded = decodeCtcBatch(preds, batchSize, timeSteps, numClasses)
            for (b in 0 until batchSize) {
                recRes[indices[beg + b]] = decoded[b]
            }
        }
        return recRes.toList()
    }

    internal fun decodeCtcBatch(
        preds: FloatArray,
        batchSize: Int,
        timeSteps: Int,
        numClasses: Int,
    ): List<Pair<String, Float>> {
        val results = ArrayList<Pair<String, Float>>(batchSize)
        val sb = StringBuilder()
        val vocabSize = min(numClasses, charList.size)

        for (b in 0 until batchSize) {
            sb.setLength(0)
            var probSum = 0.0
            var probCount = 0
            var prevIdx = -1
            val batchBase = b * timeSteps * numClasses

            for (t in 0 until timeSteps) {
                val stepBase = batchBase + t * numClasses
                var bestIdx = 0
                var bestProb = preds[stepBase]
                for (c in 1 until vocabSize) {
                    val p = preds[stepBase + c]
                    if (p > bestProb) {
                        bestProb = p
                        bestIdx = c
                    }
                }
                if (bestIdx != 0 && bestIdx != prevIdx) {
                    sb.append(charList[bestIdx])
                    probSum += bestProb
                    probCount++
                }
                prevIdx = bestIdx
            }
            val avgScore = if (probCount > 0) (probSum / probCount).toFloat() else 0.0f
            results.add(sb.toString() to avgScore)
        }
        return results
    }

    private fun imageToBgrNchwSingle(img: RgbImage): FloatArray {
        val w = img.width
        val h = img.height
        val planeSize = w * h
        val out = FloatArray(3 * planeSize)
        val gOffset = planeSize
        val rOffset = 2 * planeSize
        val pixels = img.pixels
        for (i in 0 until planeSize) {
            val rgb = pixels[i]
            val r = (rgb ushr 16) and 0xFF
            val g = (rgb ushr 8) and 0xFF
            val b = rgb and 0xFF
            out[i] = b / 127.5f - 1.0f
            out[gOffset + i] = g / 127.5f - 1.0f
            out[rOffset + i] = r / 127.5f - 1.0f
        }
        return out
    }

    private fun writeBgrPaddedSample(
        resized: RgbImage,
        targetH: Int,
        targetW: Int,
        dst: FloatArray,
        dstOffset: Int,
    ) {
        val srcW = resized.width
        val srcH = min(targetH, resized.height)
        val planeSize = targetH * targetW
        val gOffset = dstOffset + planeSize
        val rOffset = dstOffset + 2 * planeSize
        val pixels = resized.pixels
        val copyW = min(srcW, targetW)

        for (y in 0 until srcH) {
            val srcRow = y * srcW
            val dstRow = y * targetW
            for (x in 0 until copyW) {
                val rgb = pixels[srcRow + x]
                val r = (rgb ushr 16) and 0xFF
                val g = (rgb ushr 8) and 0xFF
                val b = rgb and 0xFF
                val pIdx = dstRow + x
                dst[dstOffset + pIdx] = b / 127.5f - 1.0f
                dst[gOffset + pIdx] = g / 127.5f - 1.0f
                dst[rOffset + pIdx] = r / 127.5f - 1.0f
            }
        }
    }

    internal data class OrientedRect(
        val corners: List<OcrPoint>,
        val width: Float,
        val height: Float,
        val ux: Float,
        val uy: Float,
        val vx: Float,
        val vy: Float,
        val centerX: Float,
        val centerY: Float,
    )

    internal fun minAreaRect(points: List<OcrPoint>): OrientedRect? {
        val hull = convexHull(points)
        if (hull.size < 3) {
            return null
        }

        var bestArea = Float.POSITIVE_INFINITY
        var bestW = 0f
        var bestH = 0f
        var bestUx = 1f
        var bestUy = 0f
        var bestVx = 0f
        var bestVy = 1f
        var bestMinU = 0f
        var bestMaxU = 0f
        var bestMinV = 0f
        var bestMaxV = 0f

        for (i in hull.indices) {
            val a = hull[i]
            val b = hull[(i + 1) % hull.size]
            val dx = b.x - a.x
            val dy = b.y - a.y
            val len = hypot(dx.toDouble(), dy.toDouble()).toFloat()
            if (len < 1e-6f) {
                continue
            }
            val ux = dx / len
            val uy = dy / len
            val vx = -uy
            val vy = ux

            var minU = Float.POSITIVE_INFINITY
            var maxU = Float.NEGATIVE_INFINITY
            var minV = Float.POSITIVE_INFINITY
            var maxV = Float.NEGATIVE_INFINITY
            for (p in hull) {
                val pu = p.x * ux + p.y * uy
                val pv = p.x * vx + p.y * vy
                if (pu < minU) minU = pu
                if (pu > maxU) maxU = pu
                if (pv < minV) minV = pv
                if (pv > maxV) maxV = pv
            }
            val w = maxU - minU
            val h = maxV - minV
            val area = w * h
            if (area < bestArea) {
                bestArea = area
                bestW = w
                bestH = h
                bestUx = ux
                bestUy = uy
                bestVx = vx
                bestVy = vy
                bestMinU = minU
                bestMaxU = maxU
                bestMinV = minV
                bestMaxV = maxV
            }
        }

        if (!bestArea.isFinite()) {
            return null
        }
        val midU = (bestMinU + bestMaxU) * 0.5f
        val midV = (bestMinV + bestMaxV) * 0.5f
        val cx = midU * bestUx + midV * bestVx
        val cy = midU * bestUy + midV * bestVy

        val corners = listOf(
            OcrPoint(bestMinU * bestUx + bestMinV * bestVx, bestMinU * bestUy + bestMinV * bestVy),
            OcrPoint(bestMaxU * bestUx + bestMinV * bestVx, bestMaxU * bestUy + bestMinV * bestVy),
            OcrPoint(bestMaxU * bestUx + bestMaxV * bestVx, bestMaxU * bestUy + bestMaxV * bestVy),
            OcrPoint(bestMinU * bestUx + bestMaxV * bestVx, bestMinU * bestUy + bestMaxV * bestVy),
        )
        return OrientedRect(
            corners = corners,
            width = bestW,
            height = bestH,
            ux = bestUx,
            uy = bestUy,
            vx = bestVx,
            vy = bestVy,
            centerX = cx,
            centerY = cy,
        )
    }

    private fun expandMinAreaRect(rect: OrientedRect, d: Float): OrientedRect {
        val halfW = rect.width * 0.5f + d
        val halfH = rect.height * 0.5f + d
        val cx = rect.centerX
        val cy = rect.centerY
        val ux = rect.ux
        val uy = rect.uy
        val vx = rect.vx
        val vy = rect.vy
        val corners = listOf(
            OcrPoint(cx - halfW * ux - halfH * vx, cy - halfW * uy - halfH * vy),
            OcrPoint(cx + halfW * ux - halfH * vx, cy + halfW * uy - halfH * vy),
            OcrPoint(cx + halfW * ux + halfH * vx, cy + halfW * uy + halfH * vy),
            OcrPoint(cx - halfW * ux + halfH * vx, cy - halfW * uy + halfH * vy),
        )
        return OrientedRect(
            corners = corners,
            width = halfW * 2.0f,
            height = halfH * 2.0f,
            ux = ux,
            uy = uy,
            vx = vx,
            vy = vy,
            centerX = cx,
            centerY = cy,
        )
    }

    private fun convexHull(points: List<OcrPoint>): List<OcrPoint> {
        val sorted = points.sortedWith(compareBy<OcrPoint> { it.x }.thenBy { it.y })
        val distinct = ArrayList<OcrPoint>(sorted.size)
        for (p in sorted) {
            if (distinct.isEmpty() || distinct.last().x != p.x || distinct.last().y != p.y) {
                distinct.add(p)
            }
        }
        if (distinct.size < 3) {
            return distinct
        }

        val lower = ArrayList<OcrPoint>()
        for (p in distinct) {
            while (lower.size >= 2 && cross(lower[lower.size - 2], lower[lower.size - 1], p) <= 0.0) {
                lower.removeAt(lower.size - 1)
            }
            lower.add(p)
        }

        val upper = ArrayList<OcrPoint>()
        for (i in distinct.indices.reversed()) {
            val p = distinct[i]
            while (upper.size >= 2 && cross(upper[upper.size - 2], upper[upper.size - 1], p) <= 0.0) {
                upper.removeAt(upper.size - 1)
            }
            upper.add(p)
        }

        lower.removeAt(lower.size - 1)
        upper.removeAt(upper.size - 1)
        lower.addAll(upper)
        return lower
    }

    private fun cross(o: OcrPoint, a: OcrPoint, b: OcrPoint): Double {
        return ((a.x - o.x).toDouble() * (b.y - o.y).toDouble()) -
            ((a.y - o.y).toDouble() * (b.x - o.x).toDouble())
    }

    private fun orderMiniBoxCorners(pts: List<OcrPoint>): List<OcrPoint> {
        val sortedX = pts.sortedBy { it.x }
        val (tl, bl) = if (sortedX[1].y > sortedX[0].y) {
            sortedX[0] to sortedX[1]
        } else {
            sortedX[1] to sortedX[0]
        }
        val (tr, br) = if (sortedX[3].y > sortedX[2].y) {
            sortedX[2] to sortedX[3]
        } else {
            sortedX[3] to sortedX[2]
        }
        return listOf(tl, tr, br, bl)
    }

    private fun orderPointsClockwise(pts: List<OcrPoint>): List<OcrPoint> = orderMiniBoxCorners(pts)

    private fun boxScoreFast(
        predMap: FloatArray,
        w: Int,
        h: Int,
        quad: List<OcrPoint>,
    ): Float {
        var minX = Float.POSITIVE_INFINITY
        var maxX = Float.NEGATIVE_INFINITY
        var minY = Float.POSITIVE_INFINITY
        var maxY = Float.NEGATIVE_INFINITY
        for (p in quad) {
            if (p.x < minX) minX = p.x
            if (p.x > maxX) maxX = p.x
            if (p.y < minY) minY = p.y
            if (p.y > maxY) maxY = p.y
        }
        val x0 = floor(minX.toDouble()).toInt().coerceIn(0, w - 1)
        val x1 = ceil(maxX.toDouble()).toInt().coerceIn(0, w - 1)
        val y0 = floor(minY.toDouble()).toInt().coerceIn(0, h - 1)
        val y1 = ceil(maxY.toDouble()).toInt().coerceIn(0, h - 1)

        var sum = 0.0
        var count = 0
        for (y in y0..y1) {
            val rowOff = y * w
            val py = y.toFloat()
            for (x in x0..x1) {
                if (pointInConvexQuad(x.toFloat(), py, quad)) {
                    sum += predMap[rowOff + x]
                    count++
                }
            }
        }
        return if (count > 0) (sum / count).toFloat() else 0.0f
    }

    private fun pointInConvexQuad(px: Float, py: Float, quad: List<OcrPoint>): Boolean {
        var hasPos = false
        var hasNeg = false
        for (i in 0 until 4) {
            val a = quad[i]
            val b = quad[(i + 1) % 4]
            val d = (b.x - a.x) * (py - a.y) - (b.y - a.y) * (px - a.x)
            if (d > 1e-4f) hasPos = true
            if (d < -1e-4f) hasNeg = true
            if (hasPos && hasNeg) return false
        }
        return true
    }

    private fun sortBoxes(boxes: List<List<OcrPoint>>): List<List<OcrPoint>> {
        val sorted = boxes.sortedWith(compareBy<List<OcrPoint>> { it[0].y }.thenBy { it[0].x })
            .toMutableList()
        for (i in 0 until sorted.size - 1) {
            for (j in i downTo 0) {
                if (abs(sorted[j + 1][0].y - sorted[j][0].y) < 10.0f &&
                    sorted[j + 1][0].x < sorted[j][0].x
                ) {
                    val tmp = sorted[j]
                    sorted[j] = sorted[j + 1]
                    sorted[j + 1] = tmp
                } else {
                    break
                }
            }
        }
        return sorted
    }

    private fun warpPerspectiveCrop(img: RgbImage, quad: List<OcrPoint>): RgbImage {
        val cropW = max(
            1,
            max(
                hypot((quad[0].x - quad[1].x).toDouble(), (quad[0].y - quad[1].y).toDouble()),
                hypot((quad[2].x - quad[3].x).toDouble(), (quad[2].y - quad[3].y).toDouble()),
            ).toInt(),
        )
        val cropH = max(
            1,
            max(
                hypot((quad[0].x - quad[3].x).toDouble(), (quad[0].y - quad[3].y).toDouble()),
                hypot((quad[1].x - quad[2].x).toDouble(), (quad[1].y - quad[2].y).toDouble()),
            ).toInt(),
        )

        val dstPts = arrayOf(
            OcrPoint(0f, 0f),
            OcrPoint(cropW.toFloat(), 0f),
            OcrPoint(cropW.toFloat(), cropH.toFloat()),
            OcrPoint(0f, cropH.toFloat()),
        )
        val hMat = computeHomography(dstPts, quad.toTypedArray())
        val out = IntArray(cropW * cropH)
        val srcW = img.width
        val srcH = img.height
        val srcPx = img.pixels

        for (dy in 0 until cropH) {
            val y = dy.toDouble()
            for (dx in 0 until cropW) {
                val x = dx.toDouble()
                val denom = hMat[6] * x + hMat[7] * y + 1.0
                val sx = (hMat[0] * x + hMat[1] * y + hMat[2]) / denom
                val sy = (hMat[3] * x + hMat[4] * y + hMat[5]) / denom
                out[dy * cropW + dx] = sampleBilinearClamp(srcPx, srcW, srcH, sx, sy)
            }
        }

        val cropped = RgbImage(cropW, cropH, out)
        return if (cropH.toFloat() / cropW.toFloat() >= 1.5f) {
            rotate90Ccw(cropped)
        } else {
            cropped
        }
    }

    private fun computeHomography(src: Array<OcrPoint>, dst: Array<OcrPoint>): DoubleArray {
        val a = Array(8) { DoubleArray(9) }
        for (i in 0 until 4) {
            val x = src[i].x.toDouble()
            val y = src[i].y.toDouble()
            val u = dst[i].x.toDouble()
            val v = dst[i].y.toDouble()

            val r1 = 2 * i
            a[r1][0] = x
            a[r1][1] = y
            a[r1][2] = 1.0
            a[r1][3] = 0.0
            a[r1][4] = 0.0
            a[r1][5] = 0.0
            a[r1][6] = -u * x
            a[r1][7] = -u * y
            a[r1][8] = u

            val r2 = r1 + 1
            a[r2][0] = 0.0
            a[r2][1] = 0.0
            a[r2][2] = 0.0
            a[r2][3] = x
            a[r2][4] = y
            a[r2][5] = 1.0
            a[r2][6] = -v * x
            a[r2][7] = -v * y
            a[r2][8] = v
        }

        // Gaussian elimination with partial pivoting
        for (col in 0 until 8) {
            var pivot = col
            var maxAbs = abs(a[col][col])
            for (row in col + 1 until 8) {
                val candidate = abs(a[row][col])
                if (candidate > maxAbs) {
                    maxAbs = candidate
                    pivot = row
                }
            }
            if (pivot != col) {
                val tmp = a[col]
                a[col] = a[pivot]
                a[pivot] = tmp
            }
            val div = a[col][col]
            if (abs(div) < 1e-12) {
                continue
            }
            for (k in col until 9) {
                a[col][k] /= div
            }
            for (row in 0 until 8) {
                if (row == col) continue
                val factor = a[row][col]
                if (factor == 0.0) continue
                for (k in col until 9) {
                    a[row][k] -= factor * a[col][k]
                }
            }
        }
        return DoubleArray(8) { a[it][8] }
    }

    internal fun resizeBilinear(img: RgbImage, dstW: Int, dstH: Int): RgbImage {
        val srcW = img.width
        val srcH = img.height
        val srcPx = img.pixels
        val out = IntArray(dstW * dstH)

        val scaleX = srcW.toDouble() / dstW.toDouble()
        val scaleY = srcH.toDouble() / dstH.toDouble()

        for (dy in 0 until dstH) {
            val sy = (dy + 0.5) * scaleY - 0.5
            for (dx in 0 until dstW) {
                val sx = (dx + 0.5) * scaleX - 0.5
                out[dy * dstW + dx] = sampleBilinearClamp(srcPx, srcW, srcH, sx, sy)
            }
        }
        return RgbImage(dstW, dstH, out)
    }

    private fun sampleBilinearClamp(
        pixels: IntArray,
        w: Int,
        h: Int,
        sx: Double,
        sy: Double,
    ): Int {
        val cx = sx.coerceIn(0.0, (w - 1).toDouble())
        val cy = sy.coerceIn(0.0, (h - 1).toDouble())
        val x0 = floor(cx).toInt()
        val y0 = floor(cy).toInt()
        val x1 = min(w - 1, x0 + 1)
        val y1 = min(h - 1, y0 + 1)
        val fx = cx - x0
        val fy = cy - y0

        val p00 = pixels[y0 * w + x0]
        val p10 = pixels[y0 * w + x1]
        val p01 = pixels[y1 * w + x0]
        val p11 = pixels[y1 * w + x1]

        val w00 = (1.0 - fx) * (1.0 - fy)
        val w10 = fx * (1.0 - fy)
        val w01 = (1.0 - fx) * fy
        val w11 = fx * fy

        val r = (((p00 ushr 16) and 0xFF) * w00 + ((p10 ushr 16) and 0xFF) * w10 +
            ((p01 ushr 16) and 0xFF) * w01 + ((p11 ushr 16) and 0xFF) * w11).roundToInt().coerceIn(0, 255)
        val g = (((p00 ushr 8) and 0xFF) * w00 + ((p10 ushr 8) and 0xFF) * w10 +
            ((p01 ushr 8) and 0xFF) * w01 + ((p11 ushr 8) and 0xFF) * w11).roundToInt().coerceIn(0, 255)
        val b = ((p00 and 0xFF) * w00 + (p10 and 0xFF) * w10 +
            (p01 and 0xFF) * w01 + (p11 and 0xFF) * w11).roundToInt().coerceIn(0, 255)
        return (r shl 16) or (g shl 8) or b
    }

    private fun rotate90Ccw(img: RgbImage): RgbImage {
        val w = img.width
        val h = img.height
        val newW = h
        val newH = w
        val out = IntArray(newW * newH)
        val src = img.pixels
        for (r in 0 until newH) {
            val xOld = w - 1 - r
            for (c in 0 until newW) {
                out[r * newW + c] = src[c * w + xOld]
            }
        }
        return RgbImage(newW, newH, out)
    }

    private fun rotate180(img: RgbImage): RgbImage {
        val n = img.pixels.size
        val out = IntArray(n)
        val src = img.pixels
        for (i in 0 until n) {
            out[i] = src[n - 1 - i]
        }
        return RgbImage(img.width, img.height, out)
    }

    internal fun estimateSkewAngleDeg(boxes: List<RapidOcrBox>): Double {
        val angles = ArrayList<Double>()
        for (box in boxes) {
            if (box.score < 0.5 || box.quad.size < 4) {
                continue
            }
            val p0 = box.quad[0]
            val p1 = box.quad[1]
            val p3 = box.quad[3]
            val dx = (p1.x - p0.x).toDouble()
            val dy = (p1.y - p0.y).toDouble()
            val width = hypot(dx, dy)
            val perpHeight = hypot((p3.x - p0.x).toDouble(), (p3.y - p0.y).toDouble())
            if (width >= max(perpHeight * 2.0, 40.0)) {
                val angle = Math.toDegrees(kotlin.math.atan2(dy, dx))
                if (angle in -MAX_SKEW_DEGREES..MAX_SKEW_DEGREES) {
                    angles.add(angle)
                }
            }
        }
        if (angles.size < 3) {
            return 0.0
        }
        angles.sort()
        return angles[angles.size / 2]
    }

    internal fun rotateImageCcw(img: RgbImage, angleDeg: Double): RgbImage {
        val rad = angleDeg * PI / 180.0
        val cosA = cos(rad)
        val sinA = sin(rad)
        val absCos = abs(cosA)
        val absSin = abs(sinA)

        val srcW = img.width
        val srcH = img.height
        val dstW = max(1, ceil(srcW * absCos + srcH * absSin).toInt())
        val dstH = max(1, ceil(srcW * absSin + srcH * absCos).toInt())

        val srcCx = (srcW - 1) * 0.5
        val srcCy = (srcH - 1) * 0.5
        val dstCx = (dstW - 1) * 0.5
        val dstCy = (dstH - 1) * 0.5

        val out = IntArray(dstW * dstH) { 0x00FFFFFF }
        val srcPx = img.pixels

        for (dy in 0 until dstH) {
            val uy = dy - dstCy
            val rowOff = dy * dstW
            for (dx in 0 until dstW) {
                val ux = dx - dstCx
                val sx = srcCx + ux * cosA - uy * sinA
                val sy = srcCy + ux * sinA + uy * cosA
                if (sx >= 0.0 && sx <= (srcW - 1).toDouble() && sy >= 0.0 && sy <= (srcH - 1).toDouble()) {
                    out[rowOff + dx] = sampleBilinearClamp(srcPx, srcW, srcH, sx, sy)
                }
            }
        }
        return RgbImage(dstW, dstH, out)
    }
}
