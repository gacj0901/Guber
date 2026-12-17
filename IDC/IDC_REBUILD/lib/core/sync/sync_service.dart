import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import '../config/app_config.dart';
import '../models/idc_record.dart';

class SyncResult {
  const SyncResult({
    required this.requestId,
    required this.message,
    required this.inserted,
    required this.duplicateRequest,
    required this.duplicateRecords,
  });

  final String requestId;
  final String message;
  final int inserted;
  final bool duplicateRequest;
  final int duplicateRecords;
}

class SyncService {
  SyncService({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  Future<SyncResult> send(
      {required AppConfig config, required List<IdcRecord> records}) async {
    if (!config.isReady) {
      throw StateError(
        config.configurationIssue ?? 'La configuración de envío no es válida.',
      );
    }
    if (records.isEmpty) throw StateError('No hay registros para enviar.');
    final recordIds = <String>{};
    for (final record in records) {
      if (record.jornadaId != config.jornadaId) {
        throw StateError(
          'El registro ${record.id} pertenece a otra jornada; no se envió nada.',
        );
      }
      if (record.id.trim().isEmpty || record.dedupeKey.trim().isEmpty) {
        throw StateError('Hay un registro sin identidad o dedupe_key válidos.');
      }
      if (!recordIds.add(record.id)) {
        throw StateError('El lote contiene un ID repetido: ${record.id}');
      }
    }

    final requestId = _requestId(config.jornadaId, records);
    var response = await _client
        .post(
          Uri.parse(config.endpoint.trim()),
          headers: const {'content-type': 'application/json; charset=utf-8'},
          body: jsonEncode({
            'action': 'upsert_records',
            'token': config.token,
            'request_id': requestId,
            'jornada_id': config.jornadaId,
            'operador': config.operator,
            'records': records.map((record) => record.toJson()).toList(),
          }),
        )
        .timeout(const Duration(seconds: 45));

    // Apps Script ContentService redirects POST responses to a one-time
    // script.googleusercontent.com URL. Dart's native HTTP client does not
    // automatically follow 302 redirects for POST, so fetch that response
    // explicitly. Do not repeat the POST: the script may already have saved it.
    if (response.statusCode == 301 ||
        response.statusCode == 302 ||
        response.statusCode == 303 ||
        response.statusCode == 307 ||
        response.statusCode == 308) {
      final location = response.headers['location'];
      if (location == null || location.trim().isEmpty) {
        throw StateError(
          'Apps Script redirigió la respuesta (HTTP ${response.statusCode}) '
          'sin indicar la URL de destino. No reenvíes todavía la ficha; '
          'revisa si ya aparece en Sheets.',
        );
      }

      final redirectUri = Uri.parse(config.endpoint.trim()).resolve(location);
      if (redirectUri.scheme != 'https' ||
          redirectUri.host != 'script.googleusercontent.com' ||
          redirectUri.userInfo.isNotEmpty) {
        throw StateError(
          'Apps Script redirigió a una página de acceso o a un destino inesperado. '
          'Revisa los permisos de la implementación y que el acceso no requiera '
          'iniciar sesión con Google.',
        );
      }

      response = await _client.get(redirectUri).timeout(
            const Duration(seconds: 45),
          );
    }

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw StateError(
        'El servidor respondió HTTP ${response.statusCode}: '
        '${_shortBody(response.body, config.token)}',
      );
    }

    final Object? decoded;
    try {
      decoded = jsonDecode(response.body);
    } on FormatException {
      throw StateError(
        'El endpoint respondió HTTP ${response.statusCode}, pero no devolvió JSON. '
        'Verifica que la URL sea la implementación Web App terminada en /exec y que esté desplegada. '
        'Respuesta: ${_shortBody(response.body, config.token)}',
      );
    }
    if (decoded is! Map<String, dynamic>) {
      throw StateError('El endpoint devolvió una respuesta JSON inesperada.');
    }
    if (decoded['ok'] != true) {
      final error = _redact(
        decoded['error']?.toString() ?? 'Apps Script rechazó el envío.',
        config.token,
      );
      throw StateError('Apps Script no guardó el registro: $error');
    }
    if (decoded['request_id'] != requestId) {
      throw StateError(
        'La respuesta no corresponde a este envío. Confirma que configuraste el Web App correcto.',
      );
    }
    final duplicateRequest = decoded['duplicate_request'] == true;
    if (!duplicateRequest && decoded['inserted'] is! num) {
      throw StateError(
        'El endpoint respondió correctamente, pero no confirmó filas insertadas. '
        'Verifica que la URL termine en /exec y no sea la página de prueba.',
      );
    }

    return SyncResult(
      requestId: requestId,
      message: decoded['message']?.toString() ?? '',
      inserted: _intValue(decoded['inserted']),
      duplicateRequest: duplicateRequest,
      duplicateRecords: decoded['duplicates'] is List
          ? (decoded['duplicates'] as List).length
          : 0,
    );
  }

  int _intValue(Object? value) => value is num ? value.toInt() : 0;

  String _shortBody(String body, String token) {
    final compact = _redact(body, token).replaceAll(RegExp(r'\s+'), ' ').trim();
    return compact.length <= 240 ? compact : '${compact.substring(0, 240)}…';
  }

  String _redact(String value, String token) {
    if (token.isEmpty) return value;
    return value.replaceAll(token, '[token oculto]');
  }

  String _requestId(String jornadaId, List<IdcRecord> records) {
    final recordKeys = records
        .map((record) => '${record.id}:${record.dedupeKey}')
        .toList()
      ..sort();
    final material = [jornadaId, ...recordKeys].join('|');
    return sha256.convert(utf8.encode(material)).toString();
  }

  void close() => _client.close();
}
