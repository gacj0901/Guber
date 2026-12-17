import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'filename_builder.dart';

class DedupeKey {
  static String fromIdentity({
    required String jornadaId,
    required String nombres,
    required String paterno,
    required String materno,
    required DateTime fechaNacimiento,
    required String municipioInegi,
    String? curp,
    String? claveElector,
  }) {
    final identity = [
      jornadaId,
      FilenameBuilder.normalizeForIdentity(nombres),
      FilenameBuilder.normalizeForIdentity(paterno),
      FilenameBuilder.normalizeForIdentity(materno),
      _date(fechaNacimiento),
      municipioInegi.replaceAll(RegExp(r'\D'), '').padLeft(3, '0'),
      FilenameBuilder.normalizeForIdentity(curp ?? ''),
      FilenameBuilder.normalizeForIdentity(claveElector ?? ''),
    ].join('|');

    return sha256.convert(utf8.encode(identity)).toString();
  }

  static String _date(DateTime date) => '${date.year.toString().padLeft(4, '0')}'
      '${date.month.toString().padLeft(2, '0')}'
      '${date.day.toString().padLeft(2, '0')}';
}
