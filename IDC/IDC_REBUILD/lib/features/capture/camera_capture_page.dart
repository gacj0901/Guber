import 'dart:async';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';

import '../../core/detection/credential_detector.dart';
import '../../core/ocr/ocr_service.dart';
import 'credential_crop_review_page.dart';

class CaptureDraft {
  const CaptureDraft({
    required this.imagePath,
    required this.ocrText,
    this.detectorMessage,
  });

  final String imagePath;
  final String ocrText;
  final String? detectorMessage;
}

/// Uses the device camera, automatic YOLO crop, manual corner fallback,
/// perspective normalization and on-device OCR. It deliberately avoids the
/// Google Play services scanner that throws on the target Zenfone.
class CameraCapturePage extends StatefulWidget {
  const CameraCapturePage({super.key});

  @override
  State<CameraCapturePage> createState() => _CameraCapturePageState();
}

class _CameraCapturePageState extends State<CameraCapturePage>
    with WidgetsBindingObserver {
  CameraController? _controller;
  bool _initializing = true;
  bool _busy = false;
  String? _error;
  String _status = 'Iniciando cámara…';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_initializeCamera());
  }

  Future<String> _recognizeImage(
    String imagePath, {
    bool useOfflineFallback = true,
  }) async {
    final ocr = OcrService();
    try {
      // Do not start a timeout here. The original-photo OCR starts before
      // corner review, which can take as long as the operator needs.
      return await ocr.recognizeFile(
        imagePath,
        useOfflineFallback: useOfflineFallback,
      );
    } catch (error) {
      debugPrint('IDC OCR failed for $imagePath: $error');
      return '';
    } finally {
      await ocr.close();
    }
  }

  Future<void> _readAndReturnImage(
    String imagePath,
    String message,
    Future<String> originalOcr,
  ) async {
    if (mounted) {
      setState(() => _status = 'Leyendo los datos de la credencial…');
    }
    var detectorMessage = message;
    final originalText = await originalOcr.timeout(
      const Duration(seconds: 60),
      onTimeout: () => '',
    );
    final correctedText = await _recognizeImage(imagePath).timeout(
      const Duration(seconds: 60),
      onTimeout: () => '',
    );
    // The original-image OCR is the known-good base flow. OCR on the
    // rectified crop adds a cleaner second pass; retain both so a bad crop
    // can never erase text recognized from the camera photo.
    final text = [originalText, correctedText]
        .map((value) => value.trim())
        .where((value) => value.isNotEmpty)
        .toSet()
        .join('\n');
    if (text.isEmpty) {
      detectorMessage +=
          ' No se reconoció texto; revisa y completa los campos.';
    }
    if (mounted) {
      Navigator.of(context).pop(
        CaptureDraft(
          imagePath: imagePath,
          ocrText: text,
          detectorMessage: detectorMessage,
        ),
      );
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused) {
      _controller = null;
      unawaited(controller.dispose());
    } else if (state == AppLifecycleState.resumed && !_busy) {
      unawaited(_initializeCamera());
    }
  }

  Future<void> _initializeCamera() async {
    if (_busy) return;
    if (mounted) {
      setState(() {
        _initializing = true;
        _error = null;
      });
    }

    CameraController? candidate;
    try {
      final cameras = await availableCameras();
      if (cameras.isEmpty) throw StateError('El teléfono no reportó cámaras.');
      final camera = cameras.firstWhere(
        (item) => item.lensDirection == CameraLensDirection.back,
        orElse: () => cameras.first,
      );
      candidate = CameraController(
        camera,
        ResolutionPreset.high,
        enableAudio: false,
        imageFormatGroup: ImageFormatGroup.jpeg,
      );
      await candidate.initialize();
      if (!mounted) {
        await candidate.dispose();
        return;
      }
      _controller = candidate;
    } catch (error) {
      if (candidate != null) await candidate.dispose();
      debugPrint('IDC camera initialization failed: $error');
      _error = _cameraErrorMessage(error);
    } finally {
      if (mounted) setState(() => _initializing = false);
    }
  }

  String _cameraErrorMessage(Object error) {
    if (error is CameraException &&
        (error.code == 'CameraAccessDenied' ||
            error.code == 'CameraAccessDeniedWithoutPrompt')) {
      return 'ID-CAP necesita permiso para usar la cámara. Actívalo en Ajustes del teléfono → Aplicaciones → ID-CAP → Permisos.';
    }
    return 'No se pudo iniciar la cámara. Revisa el permiso de ID-CAP e inténtalo de nuevo.';
  }

  Future<void> _capture() async {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _status = 'Tomando fotografía…';
    });

    try {
      final photo = await controller.takePicture();
      _controller = null;
      await controller.dispose();

      // Keep OCR of the full camera photo as a fallback while the detector
      // prepares the automatic crop.
      final originalOcr = _recognizeImage(
        photo.path,
        useOfflineFallback: false,
      );

      final detectionFuture = CredentialDetector.instance
          .detectFile(photo.path)
          .timeout(const Duration(seconds: 8))
          .catchError((Object _) => null);

      if (!mounted) return;
      final detection = await detectionFuture;
      if (!mounted) return;
      String? correctedPath;
      var autoCropped = false;
      if (detection != null && detection.confidence >= 0.55) {
        setState(() => _status = 'Detectando y recortando automáticamente…');
        try {
          correctedPath = await autoRectifyCredential(photo.path, detection);
          autoCropped = true;
        } catch (error) {
          debugPrint(
              'IDC automatic crop failed; opening manual review: $error');
        }
      }
      if (correctedPath == null) {
        if (!mounted) return;
        setState(() => _status = 'Ajusta el contorno si hace falta…');
        correctedPath = await Navigator.of(context).push<String>(
          MaterialPageRoute(
            builder: (_) => CredentialCropReviewPage(
              sourcePath: photo.path,
              detectionFuture: Future.value(detection),
            ),
          ),
        );
      }
      if (!mounted) return;
      if (correctedPath == null) {
        setState(() {
          _busy = false;
          _status = 'Vuelve a encuadrar y toma otra foto.';
        });
        await _initializeCamera();
        return;
      }

      setState(() => _status = 'Leyendo los datos de la credencial…');
      var detectorMessage = autoCropped
          ? 'Credencial detectada y recortada automáticamente.'
          : 'Captura recortada y corregida en el dispositivo.';
      if (detection != null) {
        detectorMessage += ' YOLO encontró el contorno con '
            '${(detection.confidence * 100).toStringAsFixed(0)}% de confianza.';
      } else {
        detectorMessage += ' Ajusta manualmente el contorno si hace falta.';
      }
      await _readAndReturnImage(correctedPath, detectorMessage, originalOcr);
    } catch (error) {
      debugPrint('IDC capture failed: $error');
      if (mounted) {
        setState(
            () => _error = 'No se pudo procesar la foto. Intenta de nuevo.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    final controller = _controller;
    _controller = null;
    if (controller != null) unawaited(controller.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    return Scaffold(
      appBar: AppBar(title: const Text('Capturar credencial')),
      body: SafeArea(
        child: Column(
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 12, 20, 16),
              child: Text(
                'Centra la credencial y evita reflejos. Después podrás ajustar sus esquinas y corregir la perspectiva.',
                textAlign: TextAlign.center,
              ),
            ),
            Expanded(
              child: Container(
                color: Colors.black,
                width: double.infinity,
                child: _initializing
                    ? const Center(child: CircularProgressIndicator())
                    : controller != null && controller.value.isInitialized
                        ? Stack(
                            fit: StackFit.expand,
                            children: [
                              Center(child: CameraPreview(controller)),
                              const IgnorePointer(
                                child: CustomPaint(
                                  painter: _CredentialFramePainter(),
                                ),
                              ),
                            ],
                          )
                        : Center(
                            child: Padding(
                              padding: const EdgeInsets.all(24),
                              child: Text(
                                _error ?? 'La cámara no está disponible.',
                                textAlign: TextAlign.center,
                                style: const TextStyle(color: Colors.white),
                              ),
                            ),
                          ),
              ),
            ),
            if (_error != null && !_initializing)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
                child: Text(
                  _error!,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: _initializing || controller == null || _busy
                      ? null
                      : _capture,
                  icon: _busy
                      ? const SizedBox.square(
                          dimension: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.camera_alt_outlined),
                  label: Text(_busy ? _status : 'Tomar foto y detectar'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CredentialFramePainter extends CustomPainter {
  const _CredentialFramePainter();

  @override
  void paint(Canvas canvas, Size size) {
    final frameWidth = size.width * 0.90;
    final frameHeight = frameWidth / 1.586;
    final frame = RRect.fromRectAndRadius(
      Rect.fromCenter(
        center: Offset(size.width / 2, size.height / 2),
        width: frameWidth,
        height: frameHeight,
      ),
      const Radius.circular(14),
    );
    final shade = Paint()..color = Colors.black.withValues(alpha: 0.42);
    final overlay = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & size)
      ..addRRect(frame);
    canvas.drawPath(overlay, shade);
    canvas.drawRRect(
      frame,
      Paint()
        ..color = const Color(0xFFFF5F42)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3,
    );
  }

  @override
  bool shouldRepaint(covariant _CredentialFramePainter oldDelegate) => false;
}
