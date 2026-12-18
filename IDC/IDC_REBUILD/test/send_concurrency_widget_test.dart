import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:idc_rebuild/core/config/app_config.dart';
import 'package:idc_rebuild/core/models/idc_record.dart';
import 'package:idc_rebuild/core/storage/file_store.dart';
import 'package:idc_rebuild/core/storage/storage_layout.dart';
import 'package:idc_rebuild/core/sync/sync_service.dart';
import 'package:idc_rebuild/main.dart';

void main() {
  testWidgets('un envío en curso bloquea los toques adicionales',
      (tester) async {
    final store = _FakeFileStore();
    final sync = _PendingSyncService();
    await tester.pumpWidget(
      MaterialApp(
        home: CaptureStub(store, _FakeConfigStore(), sync: sync),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Datos locales'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Enviar lote (1)'));
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Enviar'));
    await tester.pump();

    expect(sync.calls, 1);
    final busyButton = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Enviando…'),
    );
    expect(busyButton.onPressed, isNull);

    await tester.tap(find.widgetWithText(FilledButton, 'Enviando…'));
    await tester.pump();
    expect(sync.calls, 1, reason: 'No debe existir un segundo POST paralelo');

    sync.response.complete(
      const SyncResult(
        requestId: 'request-1',
        message: '',
        inserted: 1,
        duplicateRequest: false,
        duplicateRecords: 0,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Enviar lote (1)'), findsOneWidget);
    expect(sync.calls, 1);
  });

  testWidgets('guardar dos veces no crea dos fichas locales', (tester) async {
    final store = _FakeFileStore();
    store.createResponse = Completer<IdcRecord>();
    final sync = _PendingSyncService();
    await tester.pumpWidget(
      MaterialApp(
        home: CaptureStub(store, _FakeConfigStore(), sync: sync),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextField, 'Nombre(s)'),
      'JUAN',
    );
    final calendarFinder =
        find.byIcon(Icons.calendar_month, skipOffstage: false);
    await tester.scrollUntilVisible(
      calendarFinder,
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(calendarFinder);
    await tester.pump();
    await tester.tap(calendarFinder);
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();

    final saveFinder = find.text('Guardar ficha y enviar');
    await tester.ensureVisible(saveFinder);
    await tester.tap(saveFinder);
    await tester.pump();
    expect(store.createCalls, 1);

    final busyButton = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Procesando…'),
    );
    expect(busyButton.onPressed, isNull);
    await tester.tap(find.widgetWithText(FilledButton, 'Procesando…'));
    await tester.pump();
    expect(store.createCalls, 1);

    store.createResponse!.complete(_record());
    sync.response.complete(
      const SyncResult(
        requestId: 'request-1',
        message: '',
        inserted: 1,
        duplicateRequest: false,
        duplicateRecords: 0,
      ),
    );
    await tester.pumpAndSettle();
    expect(store.createCalls, 1);
  });

  testWidgets('distingue confirmación remota de un fallo de archivado',
      (tester) async {
    final store = _FakeFileStore()..failArchive = true;
    final sync = _PendingSyncService();
    await tester.pumpWidget(
      MaterialApp(
        home: CaptureStub(store, _FakeConfigStore(), sync: sync),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Datos locales'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Enviar lote (1)'));
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Enviar'));
    await tester.pump();

    sync.response.complete(
      const SyncResult(
        requestId: 'request-1',
        message: '',
        inserted: 1,
        duplicateRequest: false,
        duplicateRecords: 0,
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Captura'));
    await tester.pumpAndSettle();

    final confirmation = find.textContaining(
      'El receptor confirmó el lote',
      skipOffstage: false,
    );
    await tester.scrollUntilVisible(
      confirmation,
      400,
      scrollable: find.byType(Scrollable).first,
    );
    expect(sync.calls, 1);
    expect(confirmation, findsOneWidget);
    expect(find.textContaining('archivado local falló'), findsOneWidget);
    expect(find.textContaining('no se pudo enviar'), findsNothing);
  });

  testWidgets('duplicate_request con inserted 0 archiva sin duplicados',
      (tester) async {
    final store = _FakeFileStore();
    await _sendSingleBatch(
      tester,
      store,
      (requestId) => <String, Object?>{
        'ok': true,
        'request_id': requestId,
        'duplicate_request': true,
        'inserted': 0,
      },
    );

    expect(store.archiveCalls, 1);
  });

  testWidgets('duplicate_request con inserted mayor que 0 no archiva',
      (tester) async {
    final store = _FakeFileStore();
    await _sendSingleBatch(
      tester,
      store,
      (requestId) => <String, Object?>{
        'ok': true,
        'request_id': requestId,
        'duplicate_request': true,
        'inserted': 1,
      },
    );

    expect(store.archiveCalls, 0);
  });

  testWidgets('ok true con confirmaciones menores que el lote no archiva',
      (tester) async {
    final store = _FakeFileStore();
    await _sendSingleBatch(
      tester,
      store,
      (requestId) => <String, Object?>{
        'ok': true,
        'request_id': requestId,
        'inserted': 0,
        'duplicates': <Object?>[],
      },
    );

    expect(store.archiveCalls, 0);
  });
}

Future<void> _sendSingleBatch(
  WidgetTester tester,
  _FakeFileStore store,
  Map<String, Object?> Function(String requestId) response,
) async {
  final service = SyncService(
    client: MockClient((request) async {
      final payload = jsonDecode(request.body) as Map<String, dynamic>;
      final requestId = payload['request_id'] as String;
      return http.Response(
        jsonEncode(response(requestId)),
        200,
        headers: const {'content-type': 'application/json'},
      );
    }),
  );
  addTearDown(service.close);
  await tester.pumpWidget(
    MaterialApp(
      home: CaptureStub(store, _FakeConfigStore(), sync: service),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text('Datos locales'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Enviar lote (1)'));
  await tester.pump();
  await tester.tap(find.widgetWithText(FilledButton, 'Enviar'));
  await tester.pumpAndSettle();
}

IdcRecord _record() => IdcRecord(
      id: 'IDC-1',
      jornadaId: 'J-1',
      nombre: 'JUAN',
      paterno: 'PEREZ',
      materno: 'LOPEZ',
      fechaNacimiento: DateTime(1996, 9, 8),
      municipioInegi: '039',
      filenameStem: 'IDC-1',
      filename: 'IDC-1.json',
      dedupeKey: 'dedupe-1',
      createdAt: DateTime(2026, 1, 1),
    );

class _PendingSyncService extends Fake implements SyncPort {
  final response = Completer<SyncResult>();
  int calls = 0;

  @override
  Future<SyncResult> send({
    required AppConfig config,
    required List<IdcRecord> records,
  }) {
    calls++;
    return response.future;
  }
}

class _FakeConfigStore extends Fake implements ConfigStore {
  @override
  Future<AppConfig> load(StorageLayout layout) async => const AppConfig(
        jornadaId: 'J-1',
        operator: 'TEST',
        endpoint: 'https://script.google.com/macros/s/test/exec',
        token: 'test-token',
      );
}

class _FakeFileStore extends Fake implements FileStore {
  @override
  final StorageLayout layout =
      StorageLayout.forTesting(Directory('IDC_WIDGET_TEST'));

  Completer<IdcRecord>? createResponse;
  int createCalls = 0;
  bool failArchive = false;
  int archiveCalls = 0;

  @override
  Future<IdcRecord> createPending({
    required String jornadaId,
    required String nombre,
    required String paterno,
    required String materno,
    required DateTime fechaNacimiento,
    required String municipioInegi,
    String? curp,
    String? claveElector,
    String? sourceImagePath,
    String? numeroTelefonico,
    String? calle,
    String? numeroDomicilio,
    String? colonia,
    String? cp,
    String? seccion,
    String? municipio,
    String? referente,
  }) {
    createCalls++;
    return createResponse?.future ?? Future.value(_record());
  }

  @override
  Future<List<FileSystemEntity>> listPending() async => [File('IDC-1.json')];

  @override
  Future<List<Directory>> listSentCuts() async => const [];

  @override
  Future<List<IdcRecord>> readAllPendingRecords() async => [
        IdcRecord(
          id: 'IDC-1',
          jornadaId: 'J-1',
          nombre: 'JUAN',
          paterno: 'PEREZ',
          materno: 'LOPEZ',
          fechaNacimiento: DateTime(1996, 9, 8),
          municipioInegi: '039',
          filenameStem: 'IDC-1',
          filename: 'IDC-1.json',
          dedupeKey: 'dedupe-1',
          createdAt: DateTime(2026, 1, 1),
        ),
      ];

  @override
  Future<Directory> moveConfirmedBatch({
    required List<IdcRecord> records,
    required String destinationLink,
    DateTime? sentAt,
  }) async {
    archiveCalls += 1;
    if (failArchive) throw StateError('Fallo de archivado simulado');
    return Directory('CORTE_TEST');
  }
}
