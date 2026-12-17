import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:path/path.dart' as p;
import 'package:synchronized/synchronized.dart';

import '../models/idc_record.dart';
import '../naming/dedupe_key.dart';
import '../naming/filename_builder.dart';
import 'local_database.dart';
import 'storage_layout.dart';

class FileStore {
  FileStore(this.layout, this.database);

  final StorageLayout layout;
  final LocalDatabase database;
  final _storageLock = Lock();

  Future<List<FileSystemEntity>> listPending() async =>
      (await layout.pending.list(followLinks: false).toList())
          .where((entity) =>
              entity is File && entity.path.toLowerCase().endsWith('.json'))
          .toList();

  Future<IdcRecord> readPendingRecord(String path) async {
    final file = File(path);
    if (!await file.exists() || !file.path.toLowerCase().endsWith('.json')) {
      throw StateError('No existe un registro pendiente válido.');
    }
    final decoded = jsonDecode(await file.readAsString());
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Registro JSON inválido.');
    }
    return IdcRecord.fromJson(decoded);
  }

  Future<List<IdcRecord>> readAllPendingRecords() async {
    final files = await listPending();
    final records = <IdcRecord>[];
    for (final file in files) {
      records.add(await readPendingRecord(file.path));
    }
    return records;
  }

  Future<List<Directory>> listSentCuts() async => (await layout.sent
          .list(followLinks: false)
          .where((entity) => entity is Directory)
          .toList())
      .whereType<Directory>()
      .toList();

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
  }) async {
    return _storageLock.synchronized(() async {
      final createdAt = DateTime.now();
      final personStem = FilenameBuilder.buildStem(
        nombres: nombre,
        paterno: paterno,
        materno: materno,
        fechaNacimiento: fechaNacimiento,
        municipioResidencia: municipio ?? '',
      );
      final dedupe = DedupeKey.fromIdentity(
        jornadaId: jornadaId,
        nombres: nombre,
        paterno: paterno,
        materno: materno,
        fechaNacimiento: fechaNacimiento,
        municipioInegi: municipioInegi,
        curp: curp,
        claveElector: claveElector,
      );

      if (await database.isDuplicate(jornadaId, dedupe)) {
        throw StateError('Registro duplicado dentro de esta jornada.');
      }

      final file = await _uniquePendingFile(personStem);
      final fileName = file.uri.pathSegments.last;
      final id =
          fileName.replaceFirst(RegExp(r'\.json$', caseSensitive: false), '');
      String? sourceImageFilename;
      File? copiedImage;
      if (sourceImagePath != null) {
        final source = File(sourceImagePath);
        if (await source.exists()) {
          sourceImageFilename = '$id.png';
          copiedImage = await _copyAsPng(
            source,
            '${layout.pending.path}/$sourceImageFilename',
          );
        }
      }

      final record = IdcRecord(
        id: id,
        jornadaId: jornadaId,
        nombre: nombre,
        paterno: paterno,
        materno: materno,
        fechaNacimiento: fechaNacimiento,
        municipioInegi: municipioInegi,
        filenameStem: id,
        filename: fileName,
        dedupeKey: dedupe,
        createdAt: createdAt,
        curp: curp,
        claveElector: claveElector,
        sourceImageFilename: sourceImageFilename,
        numeroTelefonico: numeroTelefonico,
        calle: calle,
        numeroDomicilio: numeroDomicilio,
        colonia: colonia,
        cp: cp,
        seccion: seccion,
        municipio: municipio,
        referente: referente,
      );
      await _writeJson(file, record.toJson());
      try {
        await database.registerPending(record, file.path);
      } catch (_) {
        await file.delete();
        if (copiedImage != null && await copiedImage.exists()) {
          await copiedImage.delete();
        }
        rethrow;
      }
      return record;
    });
  }

  Future<Directory> moveConfirmedBatch({
    required List<IdcRecord> records,
    required String destinationLink,
    DateTime? sentAt,
  }) async {
    return _storageLock.synchronized(() async {
      if (records.isEmpty) throw StateError('El lote está vacío.');

      // Validar todo antes del primer rename evita cortes parciales por datos
      // corruptos, IDs repetidos o archivos que no pertenecen al registro.
      final seenIds = <String>{};
      final jornadaId = records.first.jornadaId;
      final items = <_ArchiveItem>[];
      for (final record in records) {
        if (!seenIds.add(record.id)) {
          throw StateError('El corte contiene un ID repetido: ${record.id}');
        }
        if (record.jornadaId != jornadaId) {
          throw StateError('Un corte no puede mezclar jornadas.');
        }
        _validateArchiveFilenames(record);
        final jsonSource = File('${layout.pending.path}/${record.filename}');
        if (!await jsonSource.exists()) {
          throw StateError(
              'No existe el registro pendiente: ${record.filename}');
        }
        final stored = await readPendingRecord(jsonSource.path);
        if (stored.id != record.id ||
            stored.jornadaId != record.jornadaId ||
            stored.dedupeKey != record.dedupeKey ||
            stored.filename != record.filename ||
            stored.filenameStem != record.filenameStem) {
          throw StateError(
            'La identidad del JSON no coincide: ${record.filename}',
          );
        }
        File? imageSource;
        final imageName = record.sourceImageFilename;
        if (imageName != null) {
          imageSource = File('${layout.pending.path}/$imageName');
          if (!await imageSource.exists()) {
            throw StateError('Falta el respaldo de imagen: $imageName');
          }
        }
        items.add(_ArchiveItem(record, jsonSource, imageSource));
      }

      final timestamp = sentAt ?? DateTime.now();
      final cut = await _createUniqueSentCut(
        FilenameBuilder.cutFolderName(timestamp, destinationLink),
      );
      final completedMoves = <_CompletedMove>[];

      try {
        for (final item in items) {
          await _moveIntoCut(
            item.jsonSource,
            cut,
            item.record.filename,
            completedMoves,
          );
          final image = item.imageSource;
          if (image != null) {
            await _moveIntoCut(
              image,
              cut,
              item.record.sourceImageFilename!,
              completedMoves,
            );
          }
        }

        await _writeJson(File('${cut.path}/manifest.json'), {
          'schema_version': 2,
          'cut_folder': cut.path,
          'sent_at': timestamp.toIso8601String(),
          'destination_link_suffix':
              FilenameBuilder.linkSuffix(destinationLink),
          'jornada_id': jornadaId,
          'record_count': records.length,
          'records': records
              .map(
                (record) => {
                  'id': record.id,
                  'filename': record.filename,
                  'source_image_filename': record.sourceImageFilename,
                },
              )
              .toList(),
        });

        // SQLite confirma todas las filas en una sola transacción. Si falla,
        // catch revierte también los archivos ya movidos.
        await database.markSentBatch({
          for (final record in records) record.id: cut.path,
        });
        return cut;
      } catch (_) {
        final rollbackErrors = await _rollbackMoves(completedMoves);
        if (rollbackErrors.isNotEmpty) {
          throw StateError(
            'No se pudo cerrar el corte y su reversa quedó incompleta. '
            'Los archivos se conservaron para recuperación: '
            '${rollbackErrors.join('; ')}',
          );
        }
        await _removeEmptyFailedCut(cut);
        rethrow;
      }
    });
  }

  void _validateArchiveFilenames(IdcRecord record) {
    if (record.id.isEmpty ||
        record.id.contains(RegExp(r'[/\\]')) ||
        record.filename != '${record.id}.json') {
      throw StateError('Nombre de registro no válido: ${record.filename}');
    }
    final image = record.sourceImageFilename;
    if (image != null && image != '${record.id}.png') {
      throw StateError('Nombre de respaldo no válido: $image');
    }
  }

  Future<Directory> _createUniqueSentCut(String baseName) async {
    await layout.sent.create(recursive: true);
    for (var index = 0; index < 10000; index++) {
      final suffix =
          index == 0 ? '' : '-${(index + 1).toString().padLeft(2, '0')}';
      final candidate = layout.sentCut('$baseName$suffix');
      if (await candidate.exists() || await File(candidate.path).exists()) {
        continue;
      }
      await candidate.create();
      return candidate;
    }
    throw StateError('No se pudo reservar un nombre único para el corte.');
  }

  Future<void> _moveIntoCut(
    File source,
    Directory cut,
    String filename,
    List<_CompletedMove> completedMoves,
  ) async {
    final target = File('${cut.path}/$filename');
    if (await target.exists()) {
      throw StateError('El destino ya contiene un archivo: $filename');
    }
    await source.rename(target.path);
    completedMoves.add(_CompletedMove(source, target));
  }

  Future<List<String>> _rollbackMoves(
    List<_CompletedMove> completedMoves,
  ) async {
    final errors = <String>[];
    for (final move in completedMoves.reversed) {
      try {
        if (await move.source.exists()) {
          throw StateError('el origen ya fue ocupado: ${move.source.path}');
        }
        if (await move.target.exists()) {
          await move.target.rename(move.source.path);
        }
      } catch (error) {
        errors.add('${move.target.path}: $error');
      }
    }
    return errors;
  }

  Future<void> _removeEmptyFailedCut(Directory cut) async {
    final manifest = File('${cut.path}/manifest.json');
    if (await manifest.exists()) await manifest.delete();
    if (await cut.exists() && await cut.list().isEmpty) {
      await cut.delete();
    }
  }

  Future<void> deleteLocalFile(String path) async {
    final file = File(path);
    if (await file.exists()) await file.delete();
  }

  /// Borra un archivo o subcarpeta operativa solicitada por el operador.
  /// Conserva la huella de deduplicación en SQLite.
  Future<void> deleteOperatorItem(String path) async {
    final entity = FileSystemEntity.typeSync(path);
    if (entity == FileSystemEntityType.notFound) {
      throw StateError('No existe el elemento: $path');
    }
    if (!_isOperationalChild(path)) {
      throw StateError(
          'Sólo se pueden borrar elementos dentro de las carpetas operativas.');
    }

    if (entity == FileSystemEntityType.file) {
      await _markJsonDeleted(File(path));
      return;
    }

    final directory = Directory(path);
    await for (final item
        in directory.list(recursive: true, followLinks: false)) {
      if (item is File &&
          item.path.toLowerCase().endsWith('.json') &&
          item.uri.pathSegments.last != 'manifest.json') {
        await _markJsonDeleted(item);
      }
    }
    await directory.delete(recursive: true);
  }

  Future<File> _uniquePendingFile(String stem) async {
    var suffix = 1;
    while (true) {
      final candidateStem = suffix == 1 ? stem : '$stem-$suffix';
      final candidate = File('${layout.pending.path}/$candidateStem.json');
      final image = File('${layout.pending.path}/$candidateStem.png');
      if (!await candidate.exists() &&
          !await image.exists() &&
          !await database.containsId(candidateStem)) {
        return candidate;
      }
      suffix++;
    }
  }

  Future<File> _copyAsPng(File source, String destinationPath) async {
    final codec = await ui.instantiateImageCodec(await source.readAsBytes());
    try {
      final frame = await codec.getNextFrame();
      try {
        final data =
            await frame.image.toByteData(format: ui.ImageByteFormat.png);
        if (data == null) {
          throw StateError('No se pudo generar el respaldo PNG de la imagen.');
        }
        final bytes = data.buffer.asUint8List(
          data.offsetInBytes,
          data.lengthInBytes,
        );
        final destination = File(destinationPath);
        await destination.writeAsBytes(bytes, flush: true);
        return destination;
      } finally {
        frame.image.dispose();
      }
    } finally {
      codec.dispose();
    }
  }

  bool _isOperationalChild(String path) {
    final candidate = p.normalize(p.absolute(path));
    final pending = p.normalize(layout.pending.absolute.path);
    final sent = p.normalize(layout.sent.absolute.path);
    return p.isWithin(pending, candidate) || p.isWithin(sent, candidate);
  }

  Future<void> _markJsonDeleted(File file) async {
    if (file.uri.pathSegments.last == 'manifest.json') {
      await file.delete();
      return;
    }
    if (!file.path.toLowerCase().endsWith('.json')) {
      await file.delete();
      return;
    }

    final decoded = jsonDecode(await file.readAsString());
    if (decoded is! Map) {
      throw StateError('La ficha no contiene un objeto JSON válido.');
    }
    final rawId = decoded['id'] ?? decoded['identification_code'];
    if (rawId is! String || rawId.trim().isEmpty) {
      throw StateError('La ficha no tiene un ID válido; no se eliminó.');
    }
    final imageName = decoded['source_image_filename'];
    if (imageName != null &&
        (imageName is! String ||
            imageName.isEmpty ||
            p.basename(imageName) != imageName)) {
      throw StateError('La ficha tiene un respaldo de imagen no válido.');
    }

    // Nunca sacrificar el único archivo legible si SQLite no pudo registrar
    // la operación. Si falla el borrado posterior, el error queda visible.
    await database.markDeletedLocally(rawId);
    await file.delete();
    if (imageName is String) {
      final image = File('${file.parent.path}/$imageName');
      if (await image.exists()) await image.delete();
    }
  }

  Future<void> _writeJson(File file, Map<String, Object?> data) async {
    final temp = File('${file.path}.tmp');
    await temp.writeAsString(
      const JsonEncoder.withIndent('  ').convert(data),
      flush: true,
    );
    await temp.rename(file.path);
  }
}

class _ArchiveItem {
  const _ArchiveItem(this.record, this.jsonSource, this.imageSource);

  final IdcRecord record;
  final File jsonSource;
  final File? imageSource;
}

class _CompletedMove {
  const _CompletedMove(this.source, this.target);

  final File source;
  final File target;
}
