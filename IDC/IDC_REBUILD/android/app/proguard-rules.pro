# ML Kit's Flutter bridge references recognizers for scripts IDC does not use.
# The app configures Latin OCR only; these optional artifacts are not packaged.
-keep class ai.onnxruntime.** { *; }
-dontwarn com.google.mlkit.vision.text.chinese.**
-dontwarn com.google.mlkit.vision.text.devanagari.**
-dontwarn com.google.mlkit.vision.text.japanese.**
-dontwarn com.google.mlkit.vision.text.korean.**
