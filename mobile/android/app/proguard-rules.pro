# Keep all ONNX Runtime Java/JNI classes, methods, fields, and enums called by libonnxruntime4j_jni.so
-keep class ai.onnxruntime.** { *; }
-dontwarn ai.onnxruntime.**

# Keep ZXing, AndroidX Biometric, and PocketLedger Android native classes
-keep class com.google.zxing.** { *; }
-keep class androidx.biometric.** { *; }
-keep class dev.pocketledger.pocketledger_mobile.** { *; }
