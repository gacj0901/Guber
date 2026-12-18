import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:idc_rebuild/core/config/app_config.dart';
import 'package:idc_rebuild/core/storage/storage_layout.dart';

void main() {
  test('guarda y recupera el token sin incluirlo en mensajes de estado',
      () async {
    final root = await Directory.systemTemp.createTemp('idc-config-test-');
    addTearDown(() => root.delete(recursive: true));
    final layout = StorageLayout.forTesting(root);
    const store = ConfigStore();
    final endpoint = Uri(
      scheme: 'https',
      host: 'script.google.com',
      path: '/macros/s/test-deployment/exec',
    ).toString();
    const config = AppConfig(
      endpoint: '',
      token: '',
      operator: 'OPERADOR-TEST',
      jornadaId: 'JORNADA-TEST',
    );

    await store.save(
        layout,
        AppConfig(
          endpoint: endpoint,
          token: 'local-unit-test-token',
          operator: config.operator,
          jornadaId: config.jornadaId,
        ));
    final loaded = await store.load(layout);

    expect(loaded.endpoint, endpoint);
    expect(loaded.token, 'local-unit-test-token');
    expect(loaded.configurationIssue, isNot(contains('local-unit-test-token')));
    expect(await store.loadOperator(layout), 'OPERADOR-TEST');
    expect(await store.loadJornadaId(layout), 'JORNADA-TEST');
  });

  test('una configuración antigua no se reescribe ni hereda credenciales',
      () async {
    final root = await Directory.systemTemp.createTemp('idc-config-legacy-');
    addTearDown(() => root.delete(recursive: true));
    final layout = StorageLayout.forTesting(root);
    await layout.root.create(recursive: true);
    final legacy = <String, dynamic>{
      'endpoint': Uri(
        scheme: 'https',
        host: 'script.google.com',
        path: '/macros/s/legacy-deployment/exec',
      ).toString(),
      'operator': 'OPERADOR-ANTERIOR',
      'jornada_id': 'JORNADA-ANTERIOR',
    };
    await layout.configFile.writeAsString(jsonEncode(legacy), flush: true);
    final before = await layout.configFile.readAsString();

    final loaded = await const ConfigStore().load(layout);

    expect(loaded.token, isEmpty);
    expect(loaded.isReady, isFalse);
    expect(loaded.configurationIssue, contains('token'));
    expect(await layout.configFile.readAsString(), before);
  });

  test('acepta HTTPS genérico y rechaza destinos ambiguos', () {
    AppConfig config(String endpoint) => AppConfig(
          endpoint: endpoint,
          token: 'unit-test-token',
          jornadaId: 'JORNADA-TEST',
        );

    expect(config('https://receiver.example.test/v1/idc').isReady, isTrue);
    for (final endpoint in [
      'http://receiver.example.test/v1/idc',
      'https://user@receiver.example.test/v1/idc',
      'https://receiver.example.test/v1/idc#fragment',
    ]) {
      expect(config(endpoint).isReady, isFalse, reason: endpoint);
      expect(config(endpoint).configurationIssue, contains('HTTPS'));
    }
  });
}
