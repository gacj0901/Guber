import 'package:flutter_test/flutter_test.dart';

import 'package:idc_rebuild/core/ocr/ocr_field_parser.dart';

void main() {
  test('extrae CURP y fecha válida del texto OCR', () {
    final result =
        OcrFieldParser.parse('CURP: GODE561231HDFRRL09\nNACIMIENTO 31/12/1956');

    expect(result.curp, 'GODE561231HDFRRL09');
    expect(result.birthDate, DateTime(1956, 12, 31));
  });

  test('ignora fechas imposibles', () {
    final result = OcrFieldParser.parse('NACIMIENTO 31/02/1956');

    expect(result.birthDate, isNull);
  });

  test('extrae campos frontales etiquetados sin inventar los ausentes', () {
    final result = OcrFieldParser.parse('''
APELLIDO PATERNO: PEREZ
APELLIDO MATERNO: LOPEZ
NOMBRE: JUAN ALBERTO
CURP: GODE561231HDFRRL09
CLAVE DE ELECTOR: PRLJNA80010109H800
DOMICILIO: CALLE CINCO 123 COL CENTRO CP 64000 MONTERREY NUEVO LEON
SECCION: 1234
''');

    expect(result.nombre, 'JUAN ALBERTO');
    expect(result.paterno, 'PEREZ');
    expect(result.materno, 'LOPEZ');
    expect(result.curp, 'GODE561231HDFRRL09');
    expect(result.claveElector, 'PRLJNA80010109H800');
    expect(result.cp, '64000');
    expect(result.seccion, '1234');
    expect(result.calle, contains('CALLE CINCO'));
    expect(result.birthDate, DateTime(1956, 12, 31));
  });

  test('interpreta nombre de INE con apellido debajo de etiqueta NOMBRE', () {
    final result = OcrFieldParser.parse('''
NOMBRE
CABRIALES
SUAREZ
ALFREDO
FECHA DE NACIMIENTO 10/04/1974
DOMICILIO
C LERDO DE TEJADA 204
FRACC EL BAJIO 67140
GUADALUPE, N.L.
CLAVE DE ELECTOR CBSRAL74041019H100
CURP CASA740410HN LBRL03
MUNICIPIO 026
SECCION 0576
''');

    expect(result.nombre, 'ALFREDO');
    expect(result.paterno, 'CABRIALES');
    expect(result.materno, 'SUAREZ');
    expect(result.birthDate, DateTime(1974, 4, 10));
    expect(result.curp, 'CASA740410HNLBRL03');
    expect(result.claveElector, 'CBSRAL74041019H100');
    expect(result.seccion, '0576');
    expect(result.municipio, 'GUADALUPE');
    expect(result.colonia, 'EL BAJIO');
    expect(result.cp, '67140');
    expect(result.numeroDomicilio, '204');
  });
}
