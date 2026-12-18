import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:idc_rebuild/core/config/app_config.dart';
import 'package:idc_rebuild/core/models/idc_record.dart';
import 'package:idc_rebuild/core/sync/sync_service.dart';

const _testToken = 'unit-test-token-not-for-production';

String _testEndpoint() => Uri(
      scheme: 'https',
      host: 'script.google.com',
      path: '/macros/s/test-deployment/exec',
    ).toString();

AppConfig _config({
  String? endpoint,
  String? token,
  String jornadaId = 'JORNADA-TEST',
}) =>
    AppConfig(
      endpoint: endpoint ?? _testEndpoint(),
      token: token ?? _testToken,
      operator: 'OPERADOR-TEST',
      jornadaId: jornadaId,
    );

IdcRecord _record(
  String id, {
  String jornadaId = 'JORNADA-TEST',
  String? filenameStem,
  String? filename,
  String? dedupeKey,
}) =>
    IdcRecord(
      id: id,
      jornadaId: jornadaId,
      nombre: 'PERSONA',
      paterno: 'PRUEBA',
      materno: 'UNITARIA',
      fechaNacimiento: DateTime.utc(1990),
      municipioInegi: '000',
      filenameStem: filenameStem ?? id,
      filename: filename ?? '$id.json',
      dedupeKey: dedupeKey ?? 'dedupe-$id',
      createdAt: DateTime.utc(2026),
    );

void main() {
  test('la configuración vacía no hereda endpoint ni token', () {
    const config = AppConfig();

    expect(config.endpoint, isEmpty);
    expect(config.token, isEmpty);
    expect(config.isReady, isFalse);
    expect(config.configurationIssue, contains('URL'));

    final decoded = AppConfig.fromJson(const <String, dynamic>{});
    expect(decoded.endpoint, isEmpty);
    expect(decoded.token, isEmpty);
    expect(decoded.isReady, isFalse);
  });

  test('envía el token y un request_id determinista', () async {
    final bodies = <Map<String, dynamic>>[];
    final client = MockClient((request) async {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      bodies.add(body);
      return http.Response(
        jsonEncode({
          'ok': true,
          'request_id': body['request_id'],
          'inserted': 1,
          'duplicates': <dynamic>[],
        }),
        200,
      );
    });
    final service = SyncService(client: client);
    final record = _record('A');

    final first = await service.send(config: _config(), records: [record]);
    final second = await service.send(config: _config(), records: [record]);

    expect(first.requestId, second.requestId);
    expect(bodies, hasLength(2));
    expect(bodies[0]['token'], _testToken);
    expect(bodies[0]['action'], 'upsert_records');
    expect((bodies[0]['records'] as List), hasLength(1));
    service.close();
  });

  test('sin URL no intenta enviar y explica que falta la URL', () async {
    var calls = 0;
    final client = MockClient((req) async {
      calls++;
      return http.Response('{}', 200);
    });
    final service = SyncService(client: client);

    await expectLater(
      service.send(config: _config(endpoint: ''), records: [_record('A')]),
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'message',
          allOf(contains('URL'), isNot(contains(_testToken))),
        ),
      ),
    );
    expect(calls, 0);
  });

  test('sin token no intenta enviar y explica que falta el token', () async {
    var calls = 0;
    final client = MockClient((req) async {
      calls++;
      return http.Response('{}', 200);
    });
    final service = SyncService(client: client);

    await expectLater(
      service.send(config: _config(token: ''), records: [_record('A')]),
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'message',
          contains('token'),
        ),
      ),
    );
    expect(calls, 0);
  });

  test('un error del servidor no reproduce el token en el mensaje', () async {
    final client = MockClient(
      (req) async => http.Response(
        jsonEncode({'ok': false, 'error': 'No se aceptó $_testToken'}),
        200,
      ),
    );
    final service = SyncService(client: client);

    await expectLater(
      service.send(config: _config(), records: [_record('A')]),
      throwsA(
        isA<StateError>().having(
          (error) => error.toString(),
          'error',
          isNot(contains(_testToken)),
        ),
      ),
    );
  });

  test('un HTTP de error no reproduce el token devuelto por el servidor',
      () async {
    final client = MockClient(
      (req) async => http.Response('Error: $_testToken', 500),
    );
    final service = SyncService(client: client);

    await expectLater(
      service.send(config: _config(), records: [_record('A')]),
      throwsA(
        isA<StateError>().having(
          (error) => error.toString(),
          'error',
          isNot(contains(_testToken)),
        ),
      ),
    );
  });

  test('una respuesta no JSON no reproduce el token', () async {
    final client = MockClient(
      (req) async => http.Response('<html>$_testToken</html>', 200),
    );
    final service = SyncService(client: client);

    await expectLater(
      service.send(config: _config(), records: [_record('A')]),
      throwsA(
        isA<StateError>().having(
          (error) => error.toString(),
          'error',
          isNot(contains(_testToken)),
        ),
      ),
    );
  });

  test('sigue la respuesta temporal de Apps Script después de POST 302',
      () async {
    final methods = <String>[];
    String? sentRequestId;
    final client = MockClient((request) async {
      methods.add(request.method);
      if (request.method == 'POST') {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        sentRequestId = body['request_id'] as String;
        return http.Response('', 302, headers: {
          'location': Uri(
            scheme: 'https',
            host: 'script.googleusercontent.com',
            path: '/macros/echo',
            queryParameters: {'key': 'unit-test'},
          ).toString(),
        });
      }
      return http.Response(
          jsonEncode({
            'ok': true,
            'request_id': sentRequestId,
            'inserted': 1,
            'duplicates': <dynamic>[],
          }),
          200);
    });
    final service = SyncService(client: client);
    final result =
        await service.send(config: _config(), records: [_record('A')]);
    expect(result.requestId, sentRequestId);
    expect(methods, ['POST', 'GET']);
  });

  test('request_id no depende del orden de los registros', () async {
    final bodies = <Map<String, dynamic>>[];
    final client = MockClient((request) async {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      bodies.add(body);
      return http.Response(
          jsonEncode({
            'ok': true,
            'request_id': body['request_id'],
            'inserted': (body['records'] as List).length,
          }),
          200);
    });
    final service = SyncService(client: client);
    await service
        .send(config: _config(), records: [_record('A'), _record('B')]);
    await service
        .send(config: _config(), records: [_record('B'), _record('A')]);
    expect(bodies[0]['request_id'], bodies[1]['request_id']);
  });

  test('rechaza un reintento confirmado sin conteo de inserciones', () async {
    final client = MockClient((request) async {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      return http.Response(
        jsonEncode({
          'ok': true,
          'request_id': body['request_id'],
          'duplicate_request': true,
        }),
        200,
      );
    });
    final service = SyncService(client: client);

    await expectLater(
      service.send(config: _config(), records: [_record('A')]),
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'message',
          contains('conteo completo'),
        ),
      ),
    );
  });

  test('rechaza IDs repetidos sin abrir una conexión', () async {
    var called = false;
    final client = MockClient((request) async {
      called = true;
      return http.Response('{}', 200);
    });
    final service = SyncService(client: client);
    await expectLater(
      service.send(config: _config(), records: [_record('A'), _record('A')]),
      throwsStateError,
    );
    expect(called, isFalse);
  });

  test('rechaza registros de otra jornada sin abrir una conexión', () async {
    var called = false;
    final client = MockClient((request) async {
      called = true;
      return http.Response('{}', 200);
    });
    final service = SyncService(client: client);
    await expectLater(
      service.send(
        config: _config(),
        records: [_record('A', jornadaId: 'OTRA')],
      ),
      throwsStateError,
    );
    expect(called, isFalse);
  });

  test('rechaza identidades locales incompletas antes de cualquier conexión',
      () async {
    var calls = 0;
    final client = MockClient((request) async {
      calls++;
      return http.Response('{}', 200);
    });
    final service = SyncService(client: client);
    final invalidRecords = [
      _record(''),
      _record('A', filenameStem: ' '),
      _record('B', filename: ''),
      _record('C', dedupeKey: ' '),
    ];

    for (final record in invalidRecords) {
      await expectLater(
        service.send(config: _config(), records: [record]),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            contains('identidad local incompleta'),
          ),
        ),
      );
    }
    expect(calls, 0);
  });

  test('acepta un receptor HTTPS genérico sin depender de Apps Script',
      () async {
    final endpoint = Uri.parse('https://receiver.example.test/v1/idc');
    final client = MockClient((request) async {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      expect(request.url, endpoint);
      return http.Response(
        jsonEncode({
          'ok': true,
          'request_id': body['request_id'],
          'inserted': 1,
          'duplicates': <dynamic>[],
        }),
        200,
      );
    });
    final service = SyncService(client: client);

    final result = await service.send(
      config: _config(endpoint: endpoint.toString()),
      records: [_record('GENERIC')],
    );

    expect(result.inserted, 1);
  });

  test('rechaza una confirmación que no cubre todos los registros', () async {
    final client = MockClient((request) async {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      return http.Response(
        jsonEncode({
          'ok': true,
          'request_id': body['request_id'],
          'inserted': 1,
          'duplicates': <dynamic>[],
        }),
        200,
      );
    });
    final service = SyncService(client: client);

    await expectLater(
      service.send(
        config: _config(),
        records: [_record('A'), _record('B')],
      ),
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'message',
          contains('conteo completo'),
        ),
      ),
    );
  });

  test('acepta un lote cubierto completamente por duplicados', () async {
    final client = MockClient((request) async {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      return http.Response(
        jsonEncode({
          'ok': true,
          'request_id': body['request_id'],
          'inserted': 0,
          'duplicates': [
            {'record_id': 'A'},
            {'record_id': 'B'},
          ],
        }),
        200,
      );
    });
    final service = SyncService(client: client);

    final result = await service.send(
      config: _config(),
      records: [_record('A'), _record('B')],
    );

    expect(result.inserted, 0);
    expect(result.duplicateRecords, 2);
  });

  test('acepta un reintento ya confirmado aunque omita duplicados', () async {
    final client = MockClient((request) async {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      return http.Response(
        jsonEncode({
          'ok': true,
          'request_id': body['request_id'],
          'duplicate_request': true,
          'inserted': 0,
        }),
        200,
      );
    });
    final service = SyncService(client: client);

    final result = await service.send(
      config: _config(),
      records: [_record('A')],
    );

    expect(result.duplicateRequest, isTrue);
    expect(result.inserted, 0);
  });
}
