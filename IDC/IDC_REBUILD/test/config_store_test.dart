import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:idc_rebuild/core/config/app_config.dart';
import 'package:idc_rebuild/core/storage/storage_layout.dart';

void main() {
  setUp(() {
    FlutterSecureStorage.setMockInitialValues(<String, String>{});
  });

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

    final rawConfig = await layout.configFile.readAsString();
    final json = jsonDecode(rawConfig) as Map<String, dynamic>;
    expect(json.containsKey('token'), isFalse);
    expect(rawConfig, isNot(contains('local-unit-test-token')));
    expect(
      await const FlutterSecureStorage().read(key: ConfigStore.tokenStorageKey),
      'local-unit-test-token',
    );
  });

  test('migra el token heredado y lo elimina del JSON', () async {
    final root = await Directory.systemTemp.createTemp('idc-config-migrate-');
    addTearDown(() => root.delete(recursive: true));
    final layout = StorageLayout.forTesting(root);
    await layout.root.create(recursive: true);
    const legacyToken = 'legacy-unit-test-token';
    await layout.configFile.writeAsString(
      jsonEncode(<String, dynamic>{
        'endpoint': 'https://receiver.example.test/v1/idc',
        'token': legacyToken,
        'operator': 'OPERADOR-ANTERIOR',
        'jornada_id': 'JORNADA-ANTERIOR',
      }),
      flush: true,
    );

    final loaded = await const ConfigStore().load(layout);

    expect(loaded.token, legacyToken);
    expect(
      await const FlutterSecureStorage().read(key: ConfigStore.tokenStorageKey),
      legacyToken,
    );
    final rawConfig = await layout.configFile.readAsString();
    final migrated = jsonDecode(rawConfig) as Map<String, dynamic>;
    expect(migrated.containsKey('token'), isFalse);
    expect(rawConfig, isNot(contains(legacyToken)));
    expect((await const ConfigStore().load(layout)).token, legacyToken);
  });

  test('al borrar el token también lo elimina del almacenamiento seguro',
      () async {
    final root = await Directory.systemTemp.createTemp('idc-config-clear-');
    addTearDown(() => root.delete(recursive: true));
    final layout = StorageLayout.forTesting(root);
    const store = ConfigStore();
    const config = AppConfig(
      endpoint: 'https://receiver.example.test/v1/idc',
      token: 'temporary-unit-test-token',
      jornadaId: 'JORNADA-TEST',
    );

    await store.save(layout, config);
    await store.save(
      layout,
      const AppConfig(
        endpoint: 'https://receiver.example.test/v1/idc',
        jornadaId: 'JORNADA-TEST',
      ),
    );

    expect((await store.load(layout)).token, isEmpty);
    expect(
      await const FlutterSecureStorage().read(key: ConfigStore.tokenStorageKey),
      isNull,
    );
  });

  test('una configuración antigua sin token no se reescribe', () async {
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
