import 'package:flutter_test/flutter_test.dart';

import 'package:idc_rebuild/core/naming/filename_builder.dart';

void main() {
  test('usa gato para una persona con un solo nombre', () {
    final result = FilenameBuilder.buildStem(
      nombres: 'Juan',
      paterno: 'Pérez',
      materno: 'Rosas',
      fechaNacimiento: DateTime(1991, 10, 17),
      municipioResidencia: 'Monterrey',
    );

    expect(result, 'IDC-JPR#-171091-M');
  });

  test('usa los dos primeros nombres e iniciales de apellidos', () {
    final result = FilenameBuilder.buildStem(
      nombres: 'Juan Alberto',
      paterno: 'Pérez',
      materno: 'Rosas',
      fechaNacimiento: DateTime(1991, 10, 17),
      municipioResidencia: 'Monterrey',
    );

    expect(result, 'IDC-JAPR-171091-M');
  });

  test('ignora el tercer nombre y usa solo los dos primeros', () {
    final result = FilenameBuilder.buildStem(
      nombres: 'Juan Alberto Pedro',
      paterno: 'Pérez',
      materno: 'Rosas',
      fechaNacimiento: DateTime(1991, 10, 17),
      municipioResidencia: 'Monterrey',
    );

    expect(result, 'IDC-JAPR-171091-M');
  });

  test('obtiene los últimos cuatro caracteres alfanuméricos del enlace', () {
    expect(
        FilenameBuilder.linkSuffix('https://example.test/doc/ab-1a2b'), '1A2B');
  });

  test('genera el nombre de corte sin caracteres inválidos', () {
    final result = FilenameBuilder.cutFolderName(
      DateTime(2026, 8, 20, 15, 30, 45),
      'https://example.test/doc/ab-1a2b',
    );

    expect(result, 'CORTE_20260820-153045_LINK-1A2B');
  });
}
