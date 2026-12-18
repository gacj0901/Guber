import '../config/app_config.dart';
import '../models/idc_record.dart';

/// Puerto de salida para entregar registros IDC a un receptor remoto.
///
/// La aplicación depende de este contrato; la implementación del receptor y
/// su operación viven fuera del repositorio público.
abstract interface class SyncPort {
  Future<SyncResult> send({
    required AppConfig config,
    required List<IdcRecord> records,
  });

  void close();
}

/// Confirmación devuelta por el receptor para un lote concreto.
class SyncResult {
  const SyncResult({
    required this.requestId,
    required this.message,
    required this.inserted,
    required this.duplicateRequest,
    required this.duplicateRecords,
  });

  final String requestId;
  final String message;
  final int inserted;
  final bool duplicateRequest;
  final int duplicateRecords;
}
