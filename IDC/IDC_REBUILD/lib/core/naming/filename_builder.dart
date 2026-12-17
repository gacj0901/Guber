class FilenameBuilder {
  static String buildStem({
    required String nombres,
    required String paterno,
    required String materno,
    required DateTime fechaNacimiento,
    required String municipioResidencia,
  }) {
    final firstNames = _tokens(nombres);
    if (firstNames.isEmpty) {
      throw const FormatException('El nombre es obligatorio.');
    }

    final paternalInitial = _initial(paterno);
    final maternalInitial = _initial(materno);
    final initials = firstNames.length == 1
        ? '${firstNames.first[0]}$paternalInitial$maternalInitial#'
        : '${firstNames.take(2).map((name) => name[0]).join()}'
            '$paternalInitial$maternalInitial';
    final birthDate = _shortDate(fechaNacimiento);
    final municipalityInitial = _initial(municipioResidencia);

    return 'IDC-$initials-$birthDate-$municipalityInitial';
  }

  static String linkSuffix(String link) {
    final compact = link.replaceAll(RegExp(r'[^A-Za-z0-9]'), '').toUpperCase();
    if (compact.isEmpty) return 'NONE';
    return compact.length <= 4
        ? compact.padLeft(4, '0')
        : compact.substring(compact.length - 4);
  }

  static String cutFolderName(DateTime timestamp, String destinationLink) {
    final stamp = '${timestamp.year.toString().padLeft(4, '0')}'
        '${timestamp.month.toString().padLeft(2, '0')}'
        '${timestamp.day.toString().padLeft(2, '0')}-'
        '${timestamp.hour.toString().padLeft(2, '0')}'
        '${timestamp.minute.toString().padLeft(2, '0')}'
        '${timestamp.second.toString().padLeft(2, '0')}';
    return 'CORTE_${stamp}_LINK-${linkSuffix(destinationLink)}';
  }

  static String normalizeForIdentity(String value) => _tokens(value).join(' ');

  static List<String> _tokens(String value) => value
      .trim()
      .toUpperCase()
      .replaceAll('Á', 'A')
      .replaceAll('É', 'E')
      .replaceAll('Í', 'I')
      .replaceAll('Ó', 'O')
      .replaceAll('Ú', 'U')
      .replaceAll('Ü', 'U')
      .replaceAll('Ñ', 'N')
      .replaceAll(RegExp(r'[^A-Z0-9 ]'), ' ')
      .split(RegExp(r'\s+'))
      .where((token) => token.isNotEmpty)
      .toList();

  static String _shortDate(DateTime date) =>
      '${date.day.toString().padLeft(2, '0')}'
      '${date.month.toString().padLeft(2, '0')}'
      '${(date.year % 100).toString().padLeft(2, '0')}';

  static String _initial(String value) {
    final tokens = _tokens(value);
    return tokens.isEmpty ? 'X' : tokens.first[0];
  }
}
