import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';

import '../../core/detection/credential_detector.dart';

class CredentialCropReviewPage extends StatefulWidget {
  const CredentialCropReviewPage({
    required this.sourcePath,
    this.detectionFuture,
    super.key,
  });

  final String sourcePath;
  final Future<CredentialDetection?>? detectionFuture;

  @override
  State<CredentialCropReviewPage> createState() =>
      _CredentialCropReviewPageState();
}

class _CredentialCropReviewPageState extends State<CredentialCropReviewPage> {
  Uint8List? _bytes;
  int _imageWidth = 0;
  int _imageHeight = 0;
  List<Offset> _corners = const [];
  int? _draggingCorner;
  bool _processing = false;
  bool _detecting = true;
  bool _userAdjustedCorners = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadSource();
    _loadDetection();
  }

  Future<void> _loadSource() async {
    try {
      final bytes = await File(widget.sourcePath).readAsBytes();
      final dimensions = await compute(_readImageDimensions, bytes);
      if (!mounted) return;
      setState(() {
        _bytes = bytes;
        _imageWidth = dimensions.$1;
        _imageHeight = dimensions.$2;
        _corners = _defaultCorners();
      });
      final detectionFuture = widget.detectionFuture;
      if (detectionFuture != null) {
        final detection = await detectionFuture;
        if (mounted && detection != null && !_userAdjustedCorners) {
          _applyDetection(detection);
        }
      }
    } catch (error) {
      if (mounted) setState(() => _error = 'No se pudo abrir la foto: $error');
    } finally {
      if (mounted) setState(() => _detecting = false);
    }
  }

  Future<void> _loadDetection() async {
    try {
      final detection = await widget.detectionFuture;
      if (mounted && detection != null && _imageWidth > 0) {
        _applyDetection(detection);
      }
    } catch (_) {
      // Manual corner adjustment remains available if YOLO is unavailable.
    } finally {
      if (mounted) setState(() => _detecting = false);
    }
  }

  void _applyDetection(CredentialDetection detection) {
    if (_userAdjustedCorners ||
        detection.imageWidth == 0 ||
        detection.imageHeight == 0) {
      return;
    }
    const padX = 0.008;
    const padY = 0.008;
    final left = (detection.left / detection.imageWidth - padX).clamp(0.0, 1.0);
    final top = (detection.top / detection.imageHeight - padY).clamp(0.0, 1.0);
    final right =
        (detection.right / detection.imageWidth + padX).clamp(0.0, 1.0);
    final bottom =
        (detection.bottom / detection.imageHeight + padY).clamp(0.0, 1.0);
    if (left >= right || top >= bottom) return;
    setState(() {
      _corners = [
        Offset(left, top),
        Offset(right, top),
        Offset(right, bottom),
        Offset(left, bottom),
      ];
    });
  }

  List<Offset> _defaultCorners() {
    final width = 0.90;
    final height = math.min(width / 1.586, 0.78);
    final left = (1 - width) / 2;
    final top = (1 - height) / 2;
    return [
      Offset(left, top),
      Offset(left + width, top),
      Offset(left + width, top + height),
      Offset(left, top + height),
    ];
  }

  void _startDrag(Offset localPosition, Size displaySize) {
    if (_processing || _corners.length != 4) return;
    var nearest = 0;
    var nearestDistance = double.infinity;
    for (var i = 0; i < _corners.length; i++) {
      final point = Offset(
        _corners[i].dx * displaySize.width,
        _corners[i].dy * displaySize.height,
      );
      final distance = (point - localPosition).distance;
      if (distance < nearestDistance) {
        nearestDistance = distance;
        nearest = i;
      }
    }
    if (nearestDistance <= 72) setState(() => _draggingCorner = nearest);
  }

  void _dragTo(Offset localPosition, Size displaySize) {
    final active = _draggingCorner;
    if (active == null || displaySize.isEmpty) return;
    _userAdjustedCorners = true;
    final point = Offset(
      (localPosition.dx / displaySize.width).clamp(0.0, 1.0),
      (localPosition.dy / displaySize.height).clamp(0.0, 1.0),
    );
    final next = [..._corners];
    next[active] = point;
    final valid = next[0].dx < next[1].dx &&
        next[3].dx < next[2].dx &&
        next[0].dy < next[3].dy &&
        next[1].dy < next[2].dy;
    if (valid) setState(() => _corners = next);
  }

  Future<void> _rectify() async {
    final bytes = _bytes;
    if (bytes == null || _corners.length != 4 || _processing) return;
    setState(() {
      _processing = true;
      _error = null;
    });
    try {
      final points = <double>[
        for (final corner in _corners) corner.dx,
        for (final corner in _corners) corner.dy,
      ];
      final correctedBytes = await compute(
        _rectifyImage,
        _RectifyRequest(bytes, points),
      );
      final directory = await getTemporaryDirectory();
      final output = File(
        '${directory.path}${Platform.pathSeparator}'
        'idc_capture_${DateTime.now().microsecondsSinceEpoch}.jpg',
      );
      await output.writeAsBytes(correctedBytes, flush: true);
      if (mounted) Navigator.of(context).pop(output.path);
    } catch (error) {
      if (mounted) {
        setState(() => _error = 'No se pudo corregir el recorte: $error');
      }
    } finally {
      if (mounted) setState(() => _processing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bytes = _bytes;
    return Scaffold(
      appBar: AppBar(title: const Text('Revisar y corregir recorte')),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: Text(
                _detecting
                    ? 'YOLO está buscando los bordes. Arrastra los cuatro puntos naranjas si necesitas corregir el contorno; después se enderezará y se leerán sus datos.'
                    : 'Arrastra los cuatro puntos naranjas hasta las esquinas de la credencial. Se recortará, enderezará y leerá en el dispositivo.',
                textAlign: TextAlign.center,
              ),
            ),
            Expanded(
              child: Container(
                color: Colors.black,
                width: double.infinity,
                child: bytes == null
                    ? Center(
                        child: _error == null
                            ? const CircularProgressIndicator()
                            : Padding(
                                padding: const EdgeInsets.all(24),
                                child: Text(
                                  _error!,
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(color: Colors.white),
                                ),
                              ),
                      )
                    : LayoutBuilder(
                        builder: (context, constraints) {
                          final scale = math.min(
                            constraints.maxWidth / _imageWidth,
                            constraints.maxHeight / _imageHeight,
                          );
                          final displaySize = Size(
                            _imageWidth * scale,
                            _imageHeight * scale,
                          );
                          return Center(
                            child: SizedBox.fromSize(
                              size: displaySize,
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  Image.file(
                                    File(widget.sourcePath),
                                    fit: BoxFit.fill,
                                  ),
                                  if (_corners.length == 4)
                                    GestureDetector(
                                      behavior: HitTestBehavior.opaque,
                                      onPanStart: (details) => _startDrag(
                                        details.localPosition,
                                        displaySize,
                                      ),
                                      onPanUpdate: (details) => _dragTo(
                                        details.localPosition,
                                        displaySize,
                                      ),
                                      onPanEnd: (_) => setState(
                                          () => _draggingCorner = null),
                                      child: CustomPaint(
                                        painter: _CropOutlinePainter(_corners),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
              ),
            ),
            if (_error != null && bytes != null)
              Padding(
                padding: const EdgeInsets.all(8),
                child: Text(
                  _error!,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _processing || bytes == null
                          ? null
                          : () => Navigator.of(context).pop(null),
                      child: const Text('Repetir foto'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: bytes == null || _processing ? null : _rectify,
                      icon: _processing
                          ? const SizedBox.square(
                              dimension: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.crop_rotate),
                      label:
                          Text(_processing ? 'Procesando…' : 'Recortar y leer'),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CropOutlinePainter extends CustomPainter {
  const _CropOutlinePainter(this.points);

  final List<Offset> points;

  @override
  void paint(Canvas canvas, Size size) {
    if (points.length != 4) return;
    final pixels = points
        .map((point) => Offset(point.dx * size.width, point.dy * size.height))
        .toList(growable: false);
    final path = Path()..moveTo(pixels.first.dx, pixels.first.dy);
    for (final point in pixels.skip(1)) {
      path.lineTo(point.dx, point.dy);
    }
    path.close();
    canvas.drawPath(
      path,
      Paint()
        ..color = const Color(0xFFFF5F42)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3,
    );
    for (final point in pixels) {
      canvas.drawCircle(
        point,
        15,
        Paint()..color = const Color(0xFFFF5F42),
      );
      canvas.drawCircle(
        point,
        5,
        Paint()..color = Colors.white,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _CropOutlinePainter oldDelegate) =>
      !listEquals(oldDelegate.points, points);
}

/// Crops and normalizes a confident YOLO bounding box without opening the
/// manual corner editor. Manual review remains the fallback for low scores.
Future<String> autoRectifyCredential(
  String sourcePath,
  CredentialDetection detection,
) async {
  final bytes = await File(sourcePath).readAsBytes();
  final dimensions = await compute(_readImageDimensions, bytes);
  if (dimensions.$1 <= 0 ||
      dimensions.$2 <= 0 ||
      detection.imageWidth <= 0 ||
      detection.imageHeight <= 0) {
    throw const FormatException('La foto no tiene dimensiones válidas.');
  }
  const padX = 0.008;
  const padY = 0.008;
  final left = (detection.left / detection.imageWidth - padX).clamp(0.0, 1.0);
  final top = (detection.top / detection.imageHeight - padY).clamp(0.0, 1.0);
  final right = (detection.right / detection.imageWidth + padX).clamp(0.0, 1.0);
  final bottom =
      (detection.bottom / detection.imageHeight + padY).clamp(0.0, 1.0);
  if (left >= right || top >= bottom) {
    throw const FormatException('YOLO devolvió un contorno inválido.');
  }
  final correctedBytes = await compute(
    _rectifyImage,
    _RectifyRequest(
      bytes,
      [left, right, right, left, top, top, bottom, bottom],
    ),
  );
  final directory = await getTemporaryDirectory();
  final output = File(
    '${directory.path}${Platform.pathSeparator}'
    'idc_auto_${DateTime.now().microsecondsSinceEpoch}.jpg',
  );
  await output.writeAsBytes(correctedBytes, flush: true);
  return output.path;
}

typedef _ImageDimensions = (int, int);

_ImageDimensions _readImageDimensions(Uint8List bytes) {
  final decoded = img.decodeImage(bytes);
  if (decoded == null) throw const FormatException('Imagen inválida.');
  final oriented = img.bakeOrientation(decoded);
  return (oriented.width, oriented.height);
}

class _RectifyRequest {
  const _RectifyRequest(
    this.bytes,
    this.normalizedPoints,
  );

  final Uint8List bytes;
  final List<double> normalizedPoints;
}

Uint8List _rectifyImage(_RectifyRequest request) {
  final decoded = img.decodeImage(request.bytes);
  if (decoded == null) throw const FormatException('Imagen inválida.');
  final source = img.bakeOrientation(decoded);
  final points = request.normalizedPoints;
  img.Point sourcePoint(int index) => img.Point(
        points[index] * (source.width - 1),
        points[index + 4] * (source.height - 1),
      );

  const outputWidth = 1600;
  const outputHeight = 1010;
  final output = img.copyRectify(
    source,
    topLeft: sourcePoint(0),
    topRight: sourcePoint(1),
    bottomRight: sourcePoint(2),
    bottomLeft: sourcePoint(3),
    interpolation: img.Interpolation.linear,
    toImage: img.Image(width: outputWidth, height: outputHeight),
  );
  return Uint8List.fromList(img.encodeJpg(output, quality: 94));
}
