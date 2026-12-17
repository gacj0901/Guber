import 'dart:convert';
import 'dart:io';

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
      return 'Configura la URL /exec del Web App de Apps Script.';
    }
    final uri = Uri.tryParse(value);
    final validEndpoint = uri != null &&
        uri.scheme == 'https' &&
        uri.host == 'script.google.com' &&
        uri.userInfo.isEmpty &&
        uri.pathSegments.length >= 4 &&
        uri.pathSegments[0] == 'macros' &&
        uri.pathSegments[1] == 's' &&
        uri.pathSegments.last == 'exec';
    if (!validEndpoint) {
      return 'La URL debe ser HTTPS, pertenecer a script.google.com y terminar en /exec.';
    }
    if (token.trim().isEmpty) {
      return 'Configura el token compartido con Apps Script.';
    }
    if (jornadaId.trim().isEmpty) {
      return 'Configura un identificador de jornada.';
    }
    return null;
  }

  bool get isReady => configurationIssue == null;

  Map<String, String> toJson() => {
        'endpoint': endpoint.trim(),
        'token': token,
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

  Future<AppConfig> load(StorageLayout layout) async {
    if (!await layout.configFile.exists()) return const AppConfig();
    final decoded = jsonDecode(await layout.configFile.readAsString());
    if (decoded is! Map<String, dynamic>) return const AppConfig();
    // La carga nunca reescribe configuraciones antiguas ni inventa token.
    return AppConfig.fromJson(decoded);
  }

  Future<String> loadOperator(StorageLayout layout) async =>
      (await load(layout)).operator;

  Future<String> loadJornadaId(StorageLayout layout) async =>
      (await load(layout)).jornadaId;

  Future<void> save(StorageLayout layout, AppConfig config) async {
    await layout.root.create(recursive: true);
    final temporary = File('${layout.configFile.path}.tmp');
    await temporary.writeAsString(
      const JsonEncoder.withIndent('  ').convert(config.toJson()),
      flush: true,
    );
    await temporary.rename(layout.configFile.path);
  }
}
