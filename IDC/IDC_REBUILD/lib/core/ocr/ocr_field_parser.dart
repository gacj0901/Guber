class OcrFieldParserResult {
  const OcrFieldParserResult({
    this.nombre,
    this.paterno,
    this.materno,
    this.curp,
    this.claveElector,
    this.birthDate,
    this.calle,
    this.numeroDomicilio,
    this.colonia,
    this.cp,
    this.seccion,
    this.municipio,
  });

  final String? nombre;
  final String? paterno;
  final String? materno;
  final String? curp;
  final String? claveElector;
  final DateTime? birthDate;
  final String? calle;
  final String? numeroDomicilio;
  final String? colonia;
  final String? cp;
  final String? seccion;
  final String? municipio;
}

class OcrFieldParser {
  static final RegExp _curpPattern =
      RegExp(r'[A-Z]{4}[0-9]{6}[A-Z]{6}[A-Z0-9][0-9]');
  static final RegExp _electorPattern =
      RegExp(r'[A-Z]{6}[0-9]{8}[A-Z][0-9]{3}');
  static final RegExp _datePattern = RegExp(
    r'(?<![0-9])([0-3]?[0-9])[/-]([0-1]?[0-9])[/-]((?:19|20)[0-9]{2})(?![0-9])',
  );
  static final RegExp _fieldLabel = RegExp(
    r'\b(?:NOMBRE(?:S)?|APELLIDO\s+PATERNO|APELLIDO\s+MATERNO|DOMICILIO|CLAVE\s+DE\s+ELECTOR|CURP|FECHA(?:\s+DE)?\s+NACIMIENTO|SECCION|CODIGO\s+POSTAL|C\.?\s*P\.?|COL(?:ONIA)?\.?|MUNICIPIO|ESTADO|ANO\s+DE\s+REGISTRO)\b',
  );

  static OcrFieldParserResult parse(String text) {
    final lines = text
        .split(RegExp(r'[\r\n]+'))
        .map(_normalize)
        .map((line) => line.replaceAll(RegExp(r'\s+'), ' ').trim())
        .where((line) => line.isNotEmpty)
        .toList();
    final normalized = lines.join('\n');

    final curp = _labeledValue(lines, RegExp(r'\bCURP\b'), _curpPattern) ??
        _curpPattern.firstMatch(normalized.replaceAll(' ', ''))?.group(0);
    final claveElector = _labeledValue(
      lines,
      RegExp(r'\bCLAVE\s+DE\s+ELECTOR\b'),
      _electorPattern,
    );

    final birthDate = _dateAfterLabel(lines) ??
        _dateInText(normalized) ??
        _birthDateFromCurp(curp);

    final nameBlock = _readBlock(lines, RegExp(r'\bNOMBRE(?:S)?\b'));
    final splitName = _splitName(nameBlock);
    final explicitPaterno =
        _labeledText(lines, RegExp(r'\bAPELLIDO\s+PATERNO\b'));
    final explicitMaterno =
        _labeledText(lines, RegExp(r'\bAPELLIDO\s+MATERNO\b'));
    final explicitNombre = _labeledText(
      lines,
      RegExp(r'\bNOMBRE(?:S)?\b'),
      stopAtOtherLabels: true,
    );

    final address = _readBlock(lines, RegExp(r'\bDOMICILIO\b')).join(' ');
    final addressFields = _parseAddress(address);
    final labeledMunicipio = _labeledText(lines, RegExp(r'\bMUNICIPIO\b'));
    final municipio = _isUsefulMunicipality(labeledMunicipio)
        ? labeledMunicipio
        : addressFields.municipio;

    // En varias versiones de la INE, "NOMBRE" encabeza un bloque ordenado
    // como apellido paterno, apellido materno y nombres. No tomar el texto
    // que aparece inmediatamente junto a esa etiqueta como nombre: suele ser
    // en realidad el primer apellido (p. ej. "NOMBRE CABRIALES / SUAREZ /
    // ALFREDO"). Si el OCR devuelve una sola línea "NOMBRE: JUAN ALBERTO",
    // usamos el valor etiquetado como alternativa.
    final hasStructuredName = splitName.nombre != null &&
        splitName.paterno != null &&
        splitName.materno != null;

    return OcrFieldParserResult(
      nombre: hasStructuredName
          ? splitName.nombre
          : _cleanName(explicitNombre) ?? splitName.nombre,
      paterno: hasStructuredName
          ? splitName.paterno
          : _cleanName(explicitPaterno) ?? splitName.paterno,
      materno: hasStructuredName
          ? splitName.materno
          : _cleanName(explicitMaterno) ?? splitName.materno,
      curp: curp,
      claveElector: claveElector,
      birthDate: birthDate,
      calle: addressFields.calle,
      numeroDomicilio: addressFields.numero,
      colonia: addressFields.colonia,
      cp: addressFields.cp,
      seccion:
          _labeledValue(lines, RegExp(r'\bSECCION\b'), RegExp(r'[0-9]{1,4}')),
      municipio: municipio,
    );
  }

  static String _normalize(String value) => value
      .toUpperCase()
      .replaceAll('Á', 'A')
      .replaceAll('É', 'E')
      .replaceAll('Í', 'I')
      .replaceAll('Ó', 'O')
      .replaceAll('Ú', 'U')
      .replaceAll('Ü', 'U');

  static String? _labeledValue(
    List<String> lines,
    RegExp label,
    RegExp valuePattern,
  ) {
    for (var i = 0; i < lines.length; i++) {
      final match = label.firstMatch(lines[i]);
      if (match == null) continue;
      final candidates = <String>[
        lines[i].substring(match.end),
        if (i + 1 < lines.length && !_fieldLabel.hasMatch(lines[i + 1]))
          lines[i + 1],
      ];
      for (final candidate in candidates) {
        final compact = candidate.replaceAll(RegExp(r'[^A-Z0-9]'), '');
        final value = valuePattern.firstMatch(compact)?.group(0);
        if (value != null) return value;
      }
    }
    return null;
  }

  static List<String> _readBlock(List<String> lines, RegExp label) {
    for (var i = 0; i < lines.length; i++) {
      final match = label.firstMatch(lines[i]);
      if (match == null) continue;
      final values = <String>[];
      final sameLine = _trimLabelPunctuation(lines[i].substring(match.end));
      if (sameLine.isNotEmpty) values.add(sameLine);
      for (var j = i + 1; j < lines.length && values.length < 4; j++) {
        if (_fieldLabel.hasMatch(lines[j])) break;
        values.add(lines[j]);
      }
      return values;
    }
    return const [];
  }

  static String? _labeledText(
    List<String> lines,
    RegExp label, {
    bool stopAtOtherLabels = true,
  }) {
    for (var i = 0; i < lines.length; i++) {
      final match = label.firstMatch(lines[i]);
      if (match == null) continue;
      final sameLine = _trimLabelPunctuation(lines[i].substring(match.end));
      if (sameLine.isNotEmpty) return sameLine;
      if (i + 1 < lines.length &&
          (!stopAtOtherLabels || !_fieldLabel.hasMatch(lines[i + 1]))) {
        return lines[i + 1];
      }
    }
    return null;
  }

  static String _trimLabelPunctuation(String value) =>
      value.replaceFirst(RegExp(r'^[\s:;,.#-]+'), '').trim();

  static String? _cleanName(String? value) {
    if (value == null) return null;
    final cleaned = value
        .replaceAll(RegExp(r"[^A-ZÑ\s\-']"), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return cleaned.isEmpty ? null : cleaned;
  }

  static _ParsedName _splitName(List<String> nameBlock) {
    final parts = nameBlock.map(_cleanName).whereType<String>().toList();
    if (parts.length >= 3) {
      return _ParsedName(
        paterno: parts[0],
        materno: parts[1],
        nombre: parts.skip(2).join(' '),
      );
    }
    final words = parts
        .join(' ')
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .toList();
    if (words.length < 3) return const _ParsedName();
    return _ParsedName(
      paterno: words[0],
      materno: words[1],
      nombre: words.skip(2).join(' '),
    );
  }

  static DateTime? _dateAfterLabel(List<String> lines) {
    for (var i = 0; i < lines.length; i++) {
      final label =
          RegExp(r'\bFECHA(?:\s+DE)?\s+NACIMIENTO\b').firstMatch(lines[i]);
      if (label == null) continue;
      final candidates = [
        lines[i].substring(label.end),
        if (i + 1 < lines.length) lines[i + 1],
      ];
      for (final candidate in candidates) {
        final parsed = _dateInText(candidate);
        if (parsed != null) return parsed;
      }
    }
    return null;
  }

  static DateTime? _dateInText(String text) {
    final match = _datePattern.firstMatch(text);
    if (match == null) return null;
    final day = int.tryParse(match.group(1)!);
    final month = int.tryParse(match.group(2)!);
    final year = int.tryParse(match.group(3)!);
    if (day == null || month == null || year == null) return null;
    final candidate = DateTime(year, month, day);
    return candidate.year == year &&
            candidate.month == month &&
            candidate.day == day
        ? candidate
        : null;
  }

  static DateTime? _birthDateFromCurp(String? curp) {
    if (curp == null || curp.length != 18) return null;
    final year = int.tryParse(curp.substring(4, 6));
    final month = int.tryParse(curp.substring(6, 8));
    final day = int.tryParse(curp.substring(8, 10));
    if (year == null || month == null || day == null) return null;
    final century = int.tryParse(curp[16]) == null ? 2000 : 1900;
    final candidate = DateTime(century + year, month, day);
    if (candidate.year != century + year ||
        candidate.month != month ||
        candidate.day != day) {
      return null;
    }
    return candidate.isAfter(DateTime.now()) ? null : candidate;
  }

  static _ParsedAddress _parseAddress(String address) {
    if (address.isEmpty) return const _ParsedAddress();
    final cpMatch =
        RegExp(r'\b(?:C\.?\s*P\.?|CODIGO\s+POSTAL)\s*[:#-]?\s*([0-9]{5})\b')
                .firstMatch(address) ??
            RegExp(r'\b([0-9]{5})\b').firstMatch(address);
    final cp = cpMatch?.group(1);
    final coloniaMatch = RegExp(
      r'\b(?:COL(?:ONIA)?|FRACC(?:IONAMIENTO)?)\.?\s+(.+?)(?=\s+(?:C\.?\s*P\.?|CODIGO\s+POSTAL)\b|\s+[0-9]{5}\b|$)',
    ).firstMatch(address);
    final colonia = _cleanName(coloniaMatch?.group(1));

    final boundaries = <int>[
      if (coloniaMatch != null) coloniaMatch.start,
      if (cpMatch != null) cpMatch.start,
    ];
    final addressEnd = boundaries.isEmpty
        ? address.length
        : boundaries.reduce((a, b) => a < b ? a : b);
    final streetArea = address.substring(0, addressEnd).trim();
    final numberMatches = RegExp(r'\b[0-9]+[A-Z]?(?:-[0-9]+[A-Z]?)?\b')
        .allMatches(streetArea)
        .toList();
    String? street;
    String? number;
    if (numberMatches.isNotEmpty) {
      final numberMatch = numberMatches.last;
      street = _cleanName(streetArea.substring(0, numberMatch.start));
      number = numberMatch.group(0);
      final interior = RegExp(r'\b(?:INT|INTERIOR)\.?\s*([A-Z0-9-]+)\b')
          .firstMatch(streetArea.substring(numberMatch.end));
      if (interior != null) number = '$number INT ${interior.group(1)}';
    } else {
      street = _cleanName(streetArea);
    }

    String? municipio;
    if (cpMatch != null) {
      final tail = address.substring(cpMatch.end).trim();
      municipio = _municipalityBeforeState(tail);
    }
    return _ParsedAddress(
      calle: street,
      numero: number,
      colonia: colonia,
      cp: cp,
      municipio: municipio,
    );
  }

  static String? _municipalityBeforeState(String tail) {
    if (tail.isEmpty) return null;
    const states = [
      'BAJA CALIFORNIA SUR',
      'BAJA CALIFORNIA',
      'CIUDAD DE MEXICO',
      'NUEVO LEON',
      'SAN LUIS POTOSI',
      'QUINTANA ROO',
      'MICHOACAN',
      'QUERETARO',
      'AGUASCALIENTES',
      'CAMPECHE',
      'CHIAPAS',
      'CHIHUAHUA',
      'COAHUILA',
      'COLIMA',
      'DURANGO',
      'GUANAJUATO',
      'GUERRERO',
      'HIDALGO',
      'JALISCO',
      'MEXICO',
      'MORELOS',
      'NAYARIT',
      'OAXACA',
      'PUEBLA',
      'SINALOA',
      'SONORA',
      'TABASCO',
      'TAMAULIPAS',
      'TLAXCALA',
      'VERACRUZ',
      'YUCATAN',
      'ZACATECAS',
      'CDMX',
      'D.F.',
      'DF',
      'BCS',
      'BC',
      'COAH',
      'MICH',
      'QRO',
      'SLP',
      'TAMPS',
      'VER',
      'YUC',
      'ZAC',
      'NL',
      'N L',
      'JAL',
      'GTO',
      'GRO',
      'HGO',
      'MOR',
      'NAY',
      'OAX',
      'PUE',
      'SIN',
      'SON',
      'TAB',
      'TLA',
      'AGS',
      'CAM',
      'CHIS',
      'CHIH',
      'COL',
      'DGO',
      'MEX',
      'QROO',
    ];
    var municipality = tail.replaceAll(',', ' ').trim();
    final normalizedTail = _normalize(municipality)
        .replaceAll(RegExp(r'[^A-Z0-9 ]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    for (final state in states) {
      final normalizedState = _normalize(state)
          .replaceAll(RegExp(r'[^A-Z0-9 ]'), ' ')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      if (normalizedTail == normalizedState) return null;
      if (normalizedTail.endsWith(' $normalizedState')) {
        municipality = normalizedTail
            .substring(0, normalizedTail.length - normalizedState.length)
            .trim();
        break;
      }
    }
    return _cleanName(municipality);
  }

  static bool _isUsefulMunicipality(String? value) =>
      value != null && RegExp(r'[A-ZÑ]').hasMatch(value);
}

class _ParsedName {
  const _ParsedName({this.nombre, this.paterno, this.materno});

  final String? nombre;
  final String? paterno;
  final String? materno;
}

class _ParsedAddress {
  const _ParsedAddress(
      {this.calle, this.numero, this.colonia, this.cp, this.municipio});

  final String? calle;
  final String? numero;
  final String? colonia;
  final String? cp;
  final String? municipio;
}
