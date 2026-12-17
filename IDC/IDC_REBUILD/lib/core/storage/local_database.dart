import 'package:sqflite/sqflite.dart';

import '../models/idc_record.dart';

class LocalDatabase {
  LocalDatabase._(this._database);

  final Database _database;

  static Future<LocalDatabase> open() async {
    final path = '${await getDatabasesPath()}/idc.sqlite';
    final database = await openDatabase(
      path,
      version: 1,
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE records (
            id TEXT PRIMARY KEY,
            jornada_id TEXT NOT NULL,
            filename_stem TEXT NOT NULL,
            dedupe_key TEXT NOT NULL,
            status TEXT NOT NULL,
            pending_path TEXT,
            sent_cut_path TEXT,
            created_at TEXT NOT NULL,
            updated_at TEXT NOT NULL,
            UNIQUE(jornada_id, dedupe_key)
          )
        ''');
      },
    );
    return LocalDatabase._(database);
  }

  Future<bool> isDuplicate(String jornadaId, String dedupeKey) async {
    final rows = await _database.query(
      'records',
      columns: const ['id'],
      where: 'jornada_id = ? AND dedupe_key = ?',
      whereArgs: [jornadaId, dedupeKey],
      limit: 1,
    );
    return rows.isNotEmpty;
  }

  Future<bool> containsId(String id) async {
    final rows = await _database.query(
      'records',
      columns: const ['id'],
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    return rows.isNotEmpty;
  }

  Future<void> registerPending(IdcRecord record, String path) async {
    final now = DateTime.now().toIso8601String();
    await _database.insert('records', {
      'id': record.id,
      'jornada_id': record.jornadaId,
      'filename_stem': record.filenameStem,
      'dedupe_key': record.dedupeKey,
      'status': SyncStatus.pending.name,
      'pending_path': path,
      'created_at': record.createdAt.toIso8601String(),
      'updated_at': now,
    });
  }

  Future<void> markSent(String id, String sentCutPath) =>
      markSentBatch({id: sentCutPath});

  /// Marca el corte completo como enviado o no cambia ningún registro.
  Future<void> markSentBatch(Map<String, String> sentCutPaths) async {
    if (sentCutPaths.isEmpty) {
      throw StateError('No hay registros para marcar como enviados.');
    }
    await _database.transaction((txn) async {
      for (final entry in sentCutPaths.entries) {
        final updated = await txn.update(
          'records',
          {
            'status': SyncStatus.sent.name,
            'pending_path': null,
            'sent_cut_path': entry.value,
            'updated_at': DateTime.now().toIso8601String(),
          },
          where: 'id = ?',
          whereArgs: [entry.key],
        );
        if (updated != 1) {
          throw StateError(
            'SQLite no encontró el registro confirmado: ${entry.key}',
          );
        }
      }
    });
  }

  Future<void> markDeletedLocally(String id) async {
    await _database.update(
      'records',
      {
        'status': SyncStatus.deletedLocal.name,
        'pending_path': null,
        'sent_cut_path': null,
        'updated_at': DateTime.now().toIso8601String(),
      },
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> close() => _database.close();
}
