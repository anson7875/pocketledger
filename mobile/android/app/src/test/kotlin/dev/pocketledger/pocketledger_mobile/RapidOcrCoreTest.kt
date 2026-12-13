package dev.pocketledger.pocketledger_mobile

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import kotlin.math.abs

class RapidOcrCoreTest {

    private fun resolveAssetsDir(): File {
        val candidates = listOf(
            File("src/main/assets/ocr"),
            File("app/src/main/assets/ocr"),
            File("mobile/android/app/src/main/assets/ocr"),
        )
        return candidates.firstOrNull { File(it, "ch_PP-OCRv4_det_infer.onnx").exists() }
            ?: error("Could not locate PP-OCRv4 ONNX assets directory from ${File(".").absolutePath}")
    }

    private fun loadEngine(): RapidOcrCore {
        val dir = resolveAssetsDir()
        return RapidOcrCore(
            detModelBytes = File(dir, "ch_PP-OCRv4_det_infer.onnx").readBytes(),
            clsModelBytes = File(dir, "ch_ppocr_mobile_v2.0_cls_infer.onnx").readBytes(),
            recModelBytes = File(dir, "ch_PP-OCRv4_rec_infer.onnx").readBytes(),
        )
    }

    /**
     * Render crisp 5x7 pixel-font characters scaled cleanly onto an all-white canvas
     * without requiring `java.awt` (unavailable in Android unitTest compile classpath).
     */
    private fun renderTextLine(
        pixels: IntArray,
        canvasW: Int,
        startX: Int,
        startY: Int,
        scale: Int,
        text: String,
    ) {
        val glyphs = mapOf(
            'A' to listOf(".###.", "#...#", "#...#", "#####", "#...#", "#...#", "#...#"),
            'E' to listOf("#####", "#....", "#....", "####.", "#....", "#....", "#####"),
            'K' to listOf("#...#", "#..#.", "#.#..", "##...", "#.#..", "#..#.", "#...#"),
            'L' to listOf("#....", "#....", "#....", "#....", "#....", "#....", "#####"),
            'M' to listOf("#...#", "##.##", "#.#.#", "#...#", "#...#", "#...#", "#...#"),
            'O' to listOf(".###.", "#...#", "#...#", "#...#", "#...#", "#...#", ".###."),
            'R' to listOf("####.", "#...#", "#...#", "####.", "#.#..", "#..#.", "#...#"),
            'T' to listOf("#####", "..#..", "..#..", "..#..", "..#..", "..#..", "..#.."),
            '0' to listOf(".###.", "#..##", "#.#.#", "#.#.#", "##..#", "#...#", ".###."),
            '1' to listOf("..#..", ".##..", "..#..", "..#..", "..#..", "..#..", ".###."),
            '4' to listOf("#...#", "#...#", "#...#", "#####", "....#", "....#", "....#"),
            '5' to listOf("#####", "#....", "####.", "....#", "....#", "#...#", ".###."),
            '8' to listOf(".###.", "#...#", "#...#", ".###.", "#...#", "#...#", ".###."),
            '.' to listOf(".....", ".....", ".....", ".....", ".....", ".##..", ".##.."),
            ' ' to listOf(".....", ".....", ".....", ".....", ".....", ".....", "....."),
        )
        var cursorX = startX
        for (ch in text) {
            val rows = glyphs[ch] ?: glyphs[' ']!!
            for (gy in rows.indices) {
                val rowStr = rows[gy]
                for (gx in rowStr.indices) {
                    if (rowStr[gx] == '#') {
                        for (sy in 0 until scale) {
                            val py = startY + gy * scale + sy
                            for (sx in 0 until scale) {
                                val px = cursorX + gx * scale + sx
                                pixels[py * canvasW + px] = 0x00111111
                            }
                        }
                    }
                }
            }
            cursorX += 7 * scale
        }
    }

    @Test
    fun minAreaRectAndSkewEstimationWorkAccurately() {
        loadEngine().use { engine ->
            val rectPts = listOf(
                OcrPoint(10f, 20f),
                OcrPoint(110f, 20f),
                OcrPoint(110f, 40f),
                OcrPoint(10f, 40f),
                OcrPoint(60f, 30f),
            )
            val rect = engine.minAreaRect(rectPts)
            assertNotNull(rect)
            val area = rect!!.width * rect.height
            assertTrue("Expected area ~2000, got $area", abs(area - 2000f) < 1e-2f)

            val tan10 = 0.17632698f
            val boxes = (0 until 3).map { idx ->
                val yOff = 100f + idx * 50f
                RapidOcrBox(
                    quad = listOf(
                        OcrPoint(40f, yOff),
                        OcrPoint(240f, yOff + 200f * tan10),
                        OcrPoint(240f, yOff + 200f * tan10 + 24f),
                        OcrPoint(40f, yOff + 24f),
                    ),
                    text = "SAMPLE LINE $idx",
                    score = 0.95,
                )
            }
            val skew = engine.estimateSkewAngleDeg(boxes)
            assertTrue("Expected skew ~10 deg, got $skew", abs(skew - 10.0) < 0.2)
        }
    }

    @Test
    fun ctcDecoderCollapsesBlanksAndDuplicatesProperly() {
        loadEngine().use { engine ->
            val numClasses = 6625
            val timeSteps = 5
            val preds = FloatArray(timeSteps * numClasses)
            val chosen = intArrayOf(1, 1, 0, 1, 6624)
            for (t in 0 until timeSteps) {
                preds[t * numClasses + chosen[t]] = 0.9f
            }
            val decoded = engine.decodeCtcBatch(preds, batchSize = 1, timeSteps = timeSteps, numClasses = numClasses)
            assertEquals(1, decoded.size)
            assertEquals("'' ", decoded[0].first)
            assertTrue(abs(decoded[0].second - 0.9f) < 1e-4f)
        }
    }

    @Test
    fun endToEndOnnxInferenceRecognizesSyntheticReceipt() {
        val w = 720
        val h = 360
        val pixels = IntArray(w * h) { 0x00FFFFFF }
        renderTextLine(pixels, w, 60, 60, 5, "MARKET")
        renderTextLine(pixels, w, 60, 160, 4, "TOTAL")
        renderTextLine(pixels, w, 420, 160, 4, "48.50")

        loadEngine().use { engine ->
            val boxes = engine.recognizeBoxes(RgbImage(w, h, pixels))
            val combined = boxes.joinToString(" ") { it.text.uppercase() }
            assertTrue("Expected MARKET in '$combined'", combined.contains("MARKET"))
            assertTrue("Expected TOTAL in '$combined'", combined.contains("TOTAL"))
            assertTrue("Expected 48.50 in '$combined'", combined.contains("48.50"))
        }
    }
}
