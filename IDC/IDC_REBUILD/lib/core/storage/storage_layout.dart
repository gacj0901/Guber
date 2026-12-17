import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

class StorageLayout {
  StorageLayout._(this.root);

  @visibleForTesting
  StorageLayout.forTesting(this.root);

  final Directory root;

  static const pendingName = '01_PENDIENTES';
  static const sentName = '02_CORTES_ENVIADOS';

  Directory get pending => Directory('${root.path}/$pendingName');
  Directory get sent => Directory('${root.path}/$sentName');
  File get configFile => File('${root.path}/config.json');

  static Future<StorageLayout> initialize() async {
    final base = await getApplicationSupportDirectory();
    final layout = StorageLayout._(Directory('${base.path}/IDC'));
    await layout.root.create(recursive: true);
    await layout.pending.create(recursive: true);
    await layout.sent.create(recursive: true);
    return layout;
  }

  Directory sentCut(String name) => Directory('${sent.path}/$name');
}
