import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import '../config/app_config.dart';
import '../models/idc_record.dart';
import 'sync_port.dart';

export 'sync_port.dart' show SyncPort, SyncResult;

/// Adaptador HTTPS de [SyncPort]. El receptor se consume únicamente mediante
/// el contrato JSON documentado en `docs/sync_port_contract.md`.
class SyncService implements SyncPort {
  SyncService({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  @override
  Future<SyncResult> send(
      {required AppConfig config, required List<IdcRecord> records}) async {
    if (!config.isReady) {
      throw StateError(
        config.configurationIssue ?? 'La configuración de envío no es válida.',
      );
    }
    final endpoint = Uri.parse(config.endpoint.trim());
    if (records.isEmpty) throw StateError('No hay registros para enviar.');
    final recordIds = <String>{};
    for (final record in records) {
      if (record.jornadaId != config.jornadaId) {
        throw StateError(
          'El registro ${record.id} pertenece a otra jornada; no se envió nada.',
        );
      }
      if (record.id.trim().isEmpty ||
          record.filename.trim().isEmpty ||
          record.filenameStem.trim().isEmpty ||
          record.dedupeKey.trim().isEmpty) {
        throw StateError(
          'Hay un registro con identidad local incompleta; no se envió nada.',
        );
      }
      if (!recordIds.add(record.id)) {
        throw StateError('El lote contiene un ID repetido: ${record.id}');
      }
    }

    final requestId = _requestId(config.jornadaId, records);
    var response = await _client
        .post(
          endpoint,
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
          'El receptor redirigió la respuesta (HTTP ${response.statusCode}) '
          'sin indicar el destino. No reenvíes todavía; verifica primero si '
          'el lote quedó confirmado.',
        );
      }

      final redirectUri = endpoint.resolve(location);
      if (redirectUri.scheme != 'https' ||
          redirectUri.host != 'script.googleusercontent.com' ||
          redirectUri.userInfo.isNotEmpty) {
        throw StateError(
          'El receptor redirigió a un destino no permitido. No se repitió el '
          'POST. Revisa la URL y los permisos del servicio.',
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
        'El receptor respondió HTTP ${response.statusCode}, pero no devolvió '
        'JSON. Verifica la URL y el contrato del servicio. '
        'Respuesta: ${_shortBody(response.body, config.token)}',
      );
    }
    if (decoded is! Map<String, dynamic>) {
      throw StateError('El endpoint devolvió una respuesta JSON inesperada.');
    }
    if (decoded['ok'] != true) {
      final error = _redact(
        decoded['error']?.toString() ?? 'El receptor rechazó el envío.',
        config.token,
      );
      throw StateError('El receptor no confirmó el registro: $error');
    }
    if (decoded['request_id'] != requestId) {
      throw StateError(
        'La respuesta no corresponde a este envío. Revisa la configuración '
        'del receptor; los registros siguen pendientes.',
      );
    }

    final duplicateRequest = decoded['duplicate_request'] == true;
    final inserted = _nonNegativeInt(decoded['inserted']);
    final duplicates = decoded['duplicates'];
    if (duplicates != null && duplicates is! List) {
      throw StateError(
        'El receptor devolvió duplicados en un formato inválido; no se '
        'archivó ningún registro.',
      );
    }
    final duplicateRecords = duplicates is List ? duplicates.length : 0;
    if (inserted == null ||
        (duplicateRequest && inserted != 0) ||
        (!duplicateRequest && inserted + duplicateRecords != records.length)) {
      throw StateError(
        'El receptor no confirmó un conteo completo e íntegro para los '
        '${records.length} registro(s) enviados; no se archivó nada.',
      );
    }

    return SyncResult(
      requestId: requestId,
      message: decoded['message']?.toString() ?? '',
      inserted: inserted,
      duplicateRequest: duplicateRequest,
      duplicateRecords: duplicateRecords,
    );
  }

  int? _nonNegativeInt(Object? value) =>
      value is int && value >= 0 ? value : null;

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

  @override
  void close() => _client.close();
}
