import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:idc_rebuild/core/models/idc_record.dart';
import 'package:idc_rebuild/core/storage/file_store.dart';
import 'package:idc_rebuild/core/storage/local_database.dart';
import 'package:idc_rebuild/core/storage/storage_layout.dart';

void main() {
  late Directory root;
  late StorageLayout layout;
  late _FakeLocalDatabase database;
  late FileStore store;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('idc-file-store-');
    layout = StorageLayout.forTesting(Directory('${root.path}/IDC'));
    await layout.pending.create(recursive: true);
    await layout.sent.create(recursive: true);
    database = _FakeLocalDatabase();
    store = FileStore(layout, database);
  });

  tearDown(() async {
    if (await root.exists()) await root.delete(recursive: true);
  });

  test('dos cortes en el mismo segundo conservan manifiestos independientes',
      () async {
    final first = await _writePending(layout, _record('IDC-A'));
    final second = await _writePending(layout, _record('IDC-B'));
    final sentAt = DateTime(2026, 11, 27, 18, 10, 20);

    final firstCut = await store.moveConfirmedBatch(
      records: [first],
      destinationLink: 'https://example.test/doc/ABCD',
      sentAt: sentAt,
    );
    final secondCut = await store.moveConfirmedBatch(
      records: [second],
      destinationLink: 'https://example.test/doc/ABCD',
      sentAt: sentAt,
    );

    expect(secondCut.path, isNot(firstCut.path));
    expect(
      _manifestIds(firstCut),
      [first.id],
      reason: 'El segundo corte no debe sobrescribir el manifiesto anterior.',
    );
    expect(_manifestIds(secondCut), [second.id]);
    expect(await File('${firstCut.path}/${first.filename}').exists(), isTrue);
    expect(await File('${secondCut.path}/${second.filename}').exists(), isTrue);
  });

  test('un fallo de base de datos restaura los registros ya movidos', () async {
    final first = await _writePending(layout, _record('IDC-A'));
    final second = await _writePending(layout, _record('IDC-B'));
    database.failOnId = second.id;

    await expectLater(
      store.moveConfirmedBatch(
        records: [first, second],
        destinationLink: 'https://example.test/doc/ABCD',
        sentAt: DateTime(2026, 11, 27, 18, 10, 20),
      ),
      throwsStateError,
    );

    expect(await File('${layout.pending.path}/${first.filename}').exists(),
        isTrue);
    expect(await File('${layout.pending.path}/${second.filename}').exists(),
        isTrue);
    expect(database.sentPaths, isEmpty);
    final sentFiles = await layout.sent
        .list(recursive: true)
        .where((entity) => entity is File && entity.path.endsWith('.json'))
        .length;
    expect(sentFiles, 0);
  });

  test('rechaza IDs repetidos antes de tocar cualquier archivo', () async {
    final first = await _writePending(layout, _record('IDC-A'));
    final other = await _writePending(layout, _record('IDC-B'));

    await expectLater(
      store.moveConfirmedBatch(
        records: [first, first, other],
        destinationLink: 'https://example.test/doc/ABCD',
      ),
      throwsStateError,
    );

    expect(await File('${layout.pending.path}/${first.filename}').exists(),
        isTrue);
    expect(await File('${layout.pending.path}/${other.filename}').exists(),
        isTrue);
    expect(database.sentPaths, isEmpty);
  });

  test('rechaza un JSON cuya identidad no coincide antes de mover el lote',
      () async {
    final expected = await _writePending(layout, _record('IDC-A'));
    final other = await _writePending(layout, _record('IDC-B'));
    final wrong = _record('IDC-DIFFERENT');
    await File('${layout.pending.path}/${expected.filename}')
        .writeAsString(jsonEncode(wrong.toJson()));

    await expectLater(
      store.moveConfirmedBatch(
        records: [expected, other],
        destinationLink: 'https://example.test/doc/ABCD',
      ),
      throwsStateError,
    );

    expect(await File('${layout.pending.path}/${expected.filename}').exists(),
        isTrue);
    expect(await File('${layout.pending.path}/${other.filename}').exists(),
        isTrue);
    expect(database.sentPaths, isEmpty);
  });

  test('altas simultáneas con el mismo nombre no comparten archivo', () async {
    final records = await Future.wait([
      _createPending(store, 'CURP-A'),
      _createPending(store, 'CURP-B'),
    ]);

    expect(records.map((record) => record.id).toSet(), hasLength(2));
    expect(database.registeredIds, hasLength(2));
    for (final record in records) {
      expect(
        await File('${layout.pending.path}/${record.filename}').exists(),
        isTrue,
      );
      final stored = await store.readPendingRecord(
        '${layout.pending.path}/${record.filename}',
      );
      expect(stored.curp, record.curp);
    }
  });

  test('un borrado con JSON ilegible conserva el archivo para diagnóstico',
      () async {
    final file = File('${layout.pending.path}/CORRUPTO.json');
    await file.writeAsString('{json incompleto');

    await expectLater(
      store.deleteOperatorItem(file.path),
      throwsFormatException,
    );
    expect(await file.exists(), isTrue);
  });

  test('un fallo de SQLite durante borrado conserva la ficha', () async {
    final record = await _writePending(layout, _record('IDC-A'));
    final file = File('${layout.pending.path}/${record.filename}');
    database.failDelete = true;

    await expectLater(store.deleteOperatorItem(file.path), throwsStateError);
    expect(await file.exists(), isTrue);
  });
}

Future<IdcRecord> _createPending(FileStore store, String curp) =>
    store.createPending(
      jornadaId: 'JORNADA-TEST',
      nombre: 'JUAN',
      paterno: 'PEREZ',
      materno: 'ROSAS',
      fechaNacimiento: DateTime(1991, 10, 17),
      municipioInegi: '19039',
      municipio: 'MONTERREY',
      curp: curp,
    );

IdcRecord _record(String id) => IdcRecord(
      id: id,
      jornadaId: 'JORNADA-TEST',
      nombre: 'JUAN',
      paterno: 'PEREZ',
      materno: 'ROSAS',
      fechaNacimiento: DateTime(1991, 10, 17),
      municipioInegi: '19039',
      filenameStem: id,
      filename: '$id.json',
      dedupeKey: 'DEDUPE-$id',
      createdAt: DateTime(2026, 11, 27, 18),
      curp: 'CURP-$id',
    );

Future<IdcRecord> _writePending(StorageLayout layout, IdcRecord record) async {
  await File('${layout.pending.path}/${record.filename}').writeAsString(
    const JsonEncoder.withIndent('  ').convert(record.toJson()),
    flush: true,
  );
  return record;
}

List<String> _manifestIds(Directory cut) {
  final decoded = jsonDecode(
    File('${cut.path}/manifest.json').readAsStringSync(),
  ) as Map<String, dynamic>;
  return (decoded['records'] as List<dynamic>)
      .map((row) => (row as Map<String, dynamic>)['id'] as String)
      .toList();
}

class _FakeLocalDatabase extends Fake implements LocalDatabase {
  final sentPaths = <String, String>{};
  final registeredIds = <String>{};
  final _dedupeKeys = <String>{};
  String? failOnId;
  bool failDelete = false;

  @override
  Future<void> markDeletedLocally(String id) async {
    if (failDelete) throw StateError('Fallo de borrado simulado');
  }

  @override
  Future<bool> containsId(String id) async => registeredIds.contains(id);

  @override
  Future<bool> isDuplicate(String jornadaId, String dedupeKey) async =>
      _dedupeKeys.contains('$jornadaId|$dedupeKey');

  @override
  Future<void> registerPending(IdcRecord record, String path) async {
    if (!registeredIds.add(record.id)) {
      throw StateError('ID duplicado');
    }
    _dedupeKeys.add('${record.jornadaId}|${record.dedupeKey}');
  }

  @override
  Future<void> markSentBatch(Map<String, String> sentCutPaths) async {
    if (sentCutPaths.keys.contains(failOnId)) {
      throw StateError('Fallo SQLite simulado');
    }
    sentPaths.addAll(sentCutPaths);
  }
}
