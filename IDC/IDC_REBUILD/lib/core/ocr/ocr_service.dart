import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:path_provider/path_provider.dart';

class OcrService {
  OcrService()
      : _recognizer = TextRecognizer(script: TextRecognitionScript.latin);

  static const MethodChannel _tesseractChannel =
      MethodChannel('idc/tesseract_ocr');
  static const int _spanishModelBytes = 2294433;

  final TextRecognizer _recognizer;

  Future<String> recognizeFile(
    String path, {
    bool useOfflineFallback = true,
  }) async {
    try {
      final image = InputImage.fromFilePath(path);
      final result = await _recognizer.processImage(image);
      final text = result.text.trim();
      if (text.isNotEmpty) return text;
    } catch (error) {
      // Some target phones fail in ML Kit's native pipeline. Use the bundled
      // offline Spanish OCR engine so a platform exception does not lose data.
      debugPrint('IDC ML Kit OCR failed; switching to Tesseract: $error');
    }

    if (!useOfflineFallback) return '';

    final supportDirectory = await getApplicationSupportDirectory();
    final dataRoot = Directory('${supportDirectory.path}/idc-tesseract');
    final dataDirectory = Directory('${dataRoot.path}/tessdata');
    await dataDirectory.create(recursive: true);
    final model = File('${dataDirectory.path}/spa.traineddata');
    if (!await model.exists() || await model.length() != _spanishModelBytes) {
      final bundled = await rootBundle.load('assets/tessdata/spa.traineddata');
      await model.writeAsBytes(
        bundled.buffer.asUint8List(
          bundled.offsetInBytes,
          bundled.lengthInBytes,
        ),
        flush: true,
      );
    }

    final text = await _tesseractChannel.invokeMethod<String>(
      'recognize',
      {
        'imagePath': path,
        'tessDataPath': dataRoot.path,
        'language': 'spa',
      },
    );
    return text?.trim() ?? '';
  }

  Future<void> close() async {
    try {
      await _recognizer.close();
    } catch (error) {
      // Closing a recognizer that has already failed must not discard the
      // text returned by the offline fallback.
      debugPrint('IDC ML Kit close failed: $error');
    }
  }
}
