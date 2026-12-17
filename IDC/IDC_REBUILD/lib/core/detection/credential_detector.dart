import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_onnxruntime/flutter_onnxruntime.dart';
import 'package:image/image.dart' as img;

class CredentialDetection {
  const CredentialDetection({
    required this.confidence,
    required this.left,
    required this.top,
    required this.right,
    required this.bottom,
    required this.imageWidth,
    required this.imageHeight,
  });

  final double confidence;
  final double left;
  final double top;
  final double right;
  final double bottom;
  final int imageWidth;
  final int imageHeight;
}

/// Runs the single-class, 416px YOLOX credential detector locally.
class CredentialDetector {
  CredentialDetector._();

  static final CredentialDetector instance = CredentialDetector._();
  static const int _size = 416;
  static const double _scoreThreshold = 0.10;
  static const double _iouThreshold = 0.65;
  static const String _asset =
      'assets/models/idc_credential_nano_unified_all.onnx';

  final OnnxRuntime _runtime = OnnxRuntime();
  Future<OrtSession>? _sessionFuture;

  Future<CredentialDetection?> detectFile(String path) async {
    final session =
        await (_sessionFuture ??= _runtime.createSessionFromAsset(_asset));
    final bytes = await File(path).readAsBytes();
    final prepared = await compute(_prepareInput, bytes);
    final input = await OrtValue.fromList(
      prepared.tensor,
      [1, 3, _size, _size],
    );
    Map<String, OrtValue>? output;
    try {
      output = await session.run({session.inputNames.first: input});
      final raw = await output[session.outputNames.first]!.asFlattenedList();
      return _bestDetection(
          raw, prepared.scale, prepared.width, prepared.height);
    } finally {
      await input.dispose();
      if (output != null) {
        for (final value in output.values) {
          await value.dispose();
        }
      }
    }
  }

  static CredentialDetection? _bestDetection(
    List<dynamic> raw,
    double scale,
    int imageWidth,
    int imageHeight,
  ) {
    // This ONNX export leaves YOLOX box coordinates undecoded. Object and
    // class probabilities are already sigmoid outputs; decode xywh using the
    // model's 8/16/32-pixel feature-map strides, then apply NMS.
    const strides = [8, 16, 32];
    final boxes = <_DetectionBox>[];
    var offset = 0;
    for (final stride in strides) {
      final gridSize = _size ~/ stride;
      for (var y = 0; y < gridSize; y++) {
        for (var x = 0; x < gridSize; x++, offset += 6) {
          if (offset + 5 >= raw.length) return null;
          final score = (raw[offset + 4] as num).toDouble() *
              (raw[offset + 5] as num).toDouble();
          if (score < _scoreThreshold) continue;
          final centerX = ((raw[offset] as num).toDouble() + x) * stride;
          final centerY = ((raw[offset + 1] as num).toDouble() + y) * stride;
          final width = math.exp((raw[offset + 2] as num).toDouble()) * stride;
          final height = math.exp((raw[offset + 3] as num).toDouble()) * stride;
          boxes.add(_DetectionBox(
            left:
                ((centerX - width / 2) / scale).clamp(0, imageWidth).toDouble(),
            top: ((centerY - height / 2) / scale)
                .clamp(0, imageHeight)
                .toDouble(),
            right:
                ((centerX + width / 2) / scale).clamp(0, imageWidth).toDouble(),
            bottom: ((centerY + height / 2) / scale)
                .clamp(0, imageHeight)
                .toDouble(),
            score: score,
          ));
        }
      }
    }
    if (boxes.isEmpty) return null;
    boxes.sort((a, b) => b.score.compareTo(a.score));
    final kept = <_DetectionBox>[];
    for (final candidate in boxes) {
      if (kept.every((prior) => _iou(candidate, prior) <= _iouThreshold)) {
        kept.add(candidate);
      }
    }
    final best = kept.first;
    return CredentialDetection(
      confidence: best.score.clamp(0, 1).toDouble(),
      left: best.left,
      top: best.top,
      right: best.right,
      bottom: best.bottom,
      imageWidth: imageWidth,
      imageHeight: imageHeight,
    );
  }

  static double _iou(_DetectionBox a, _DetectionBox b) {
    final left = math.max(a.left, b.left);
    final top = math.max(a.top, b.top);
    final right = math.min(a.right, b.right);
    final bottom = math.min(a.bottom, b.bottom);
    final intersection = math.max(0, right - left) * math.max(0, bottom - top);
    final areaA = math.max(0, a.right - a.left) * math.max(0, a.bottom - a.top);
    final areaB = math.max(0, b.right - b.left) * math.max(0, b.bottom - b.top);
    return intersection / (areaA + areaB - intersection + 1e-9);
  }
}

class _DetectionBox {
  const _DetectionBox({
    required this.left,
    required this.top,
    required this.right,
    required this.bottom,
    required this.score,
  });

  final double left;
  final double top;
  final double right;
  final double bottom;
  final double score;
}

class _PreparedInput {
  const _PreparedInput(this.tensor, this.scale, this.width, this.height);

  final Float32List tensor;
  final double scale;
  final int width;
  final int height;
}

_PreparedInput _prepareInput(Uint8List bytes) {
  final decoded = img.decodeImage(bytes);
  if (decoded == null) {
    throw const FormatException('No se pudo decodificar la captura.');
  }
  final image = img.bakeOrientation(decoded);
  final scale = math.min(416 / image.height, 416 / image.width);
  final width = (image.width * scale).toInt();
  final height = (image.height * scale).toInt();
  final resized = img.copyResize(
    image,
    width: width,
    height: height,
    interpolation: img.Interpolation.linear,
  );

  // Match YOLOX ValTransform: BGR, 0..255, top-left aligned and padded with 114.
  final plane = 416 * 416;
  final tensor = Float32List(3 * plane)..fillRange(0, 3 * plane, 114);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final pixel = resized.getPixel(x, y);
      final index = y * 416 + x;
      tensor[index] = pixel.b.toDouble();
      tensor[plane + index] = pixel.g.toDouble();
      tensor[2 * plane + index] = pixel.r.toDouble();
    }
  }
  return _PreparedInput(tensor, scale, image.width, image.height);
}
