import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Android desactiva el backup de los datos de la aplicación', () async {
    final manifest = await File(
      'android/app/src/main/AndroidManifest.xml',
    ).readAsString();

    expect(
      manifest,
      contains('android:allowBackup="false"'),
      reason: 'El token y los registros locales no deben incluirse en backups.',
    );
  });
}
