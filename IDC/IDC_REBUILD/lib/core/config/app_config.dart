import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../storage/storage_layout.dart';

class AppConfig {
  const AppConfig({
    this.endpoint = '',
    this.token = '',
    this.operator = '',
    this.jornadaId = '',
  });

  final String endpoint;
  final String token;
  final String operator;
  final String jornadaId;

  String? get configurationIssue {
    final value = endpoint.trim();
    if (value.isEmpty) {
      return 'Configura la URL HTTPS del receptor.';
    }
    final uri = Uri.tryParse(value);
    final validEndpoint = uri != null &&
        uri.scheme == 'https' &&
        uri.host.isNotEmpty &&
        uri.userInfo.isEmpty &&
        !uri.hasFragment;
    if (!validEndpoint) {
      return 'La URL del receptor debe ser HTTPS, sin credenciales ni fragmento.';
    }
    if (token.trim().isEmpty) {
      return 'Configura el token de acceso del receptor.';
    }
    if (jornadaId.trim().isEmpty) {
      return 'Configura un identificador de jornada.';
    }
    return null;
  }

  bool get isReady => configurationIssue == null;

  /// El token se guarda por separado en almacenamiento seguro.
  Map<String, String> toJson() => {
        'endpoint': endpoint.trim(),
        'operator': operator.trim(),
        'jornada_id': jornadaId.trim(),
      };

  factory AppConfig.fromJson(Map<String, dynamic> json) => AppConfig(
        endpoint: _stringValue(json['endpoint']).isNotEmpty
            ? _stringValue(json['endpoint'])
            : _stringValue(json['endpoint_url']),
        token: _stringValue(json['token']),
        operator: _stringValue(json['operator']).isNotEmpty
            ? _stringValue(json['operator'])
            : _stringValue(json['operador']),
        jornadaId: _stringValue(json['jornada_id']),
      );

  static String _stringValue(Object? value) =>
      value is String ? value.trim() : '';
}

class ConfigStore {
  const ConfigStore();

  static const tokenStorageKey = 'idc_sync_access_token';
  static const _secureStorage = FlutterSecureStorage(
    aOptions: AndroidOptions(migrateWithBackup: true),
  );

  Future<AppConfig> load(StorageLayout layout) async {
    final secureToken = await _secureStorage.read(key: tokenStorageKey) ?? '';
    if (!await layout.configFile.exists()) {
      return AppConfig(token: secureToken);
    }

    final decoded = jsonDecode(await layout.configFile.readAsString());
    if (decoded is! Map<String, dynamic>) {
      return AppConfig(token: secureToken);
    }

    final config = AppConfig.fromJson(decoded);
    final legacyToken = config.token;
    if (secureToken.isEmpty && legacyToken.isNotEmpty) {
      // Escribir primero el secreto evita perderlo si falla la migración.
      await _writeToken(legacyToken);
    }
    if (decoded.containsKey('token')) {
      decoded.remove('token');
      await _writeJson(layout, decoded);
    }

    return AppConfig(
      endpoint: config.endpoint,
      token: secureToken.isNotEmpty ? secureToken : legacyToken,
      operator: config.operator,
      jornadaId: config.jornadaId,
    );
  }

  Future<String> loadOperator(StorageLayout layout) async =>
      (await load(layout)).operator;

  Future<String> loadJornadaId(StorageLayout layout) async =>
      (await load(layout)).jornadaId;

  Future<void> save(StorageLayout layout, AppConfig config) async {
    await _writeToken(config.token);
    await _writeJson(layout, config.toJson());
  }

  static Future<void> _writeToken(String token) {
    if (token.isEmpty) {
      return _secureStorage.delete(key: tokenStorageKey);
    }
    return _secureStorage.write(key: tokenStorageKey, value: token);
  }

  static Future<void> _writeJson(
    StorageLayout layout,
    Map<String, dynamic> json,
  ) async {
    await layout.root.create(recursive: true);
    final temporary = File('${layout.configFile.path}.tmp');
    await temporary.writeAsString(
      const JsonEncoder.withIndent('  ').convert(json),
      flush: true,
    );
    await temporary.rename(layout.configFile.path);
  }
}
