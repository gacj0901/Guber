enum SyncStatus { pending, sending, sent, conflict, failed, deletedLocal }

class IdcRecord {
  const IdcRecord({
    required this.id,
    required this.jornadaId,
    required this.nombre,
    required this.paterno,
    required this.materno,
    required this.fechaNacimiento,
    required this.municipioInegi,
    required this.filenameStem,
    required this.filename,
    required this.dedupeKey,
    required this.createdAt,
    this.status = SyncStatus.pending,
    this.curp,
    this.claveElector,
    this.sourceImageFilename,
    this.numeroTelefonico,
    this.calle,
    this.numeroDomicilio,
    this.colonia,
    this.cp,
    this.seccion,
    this.municipio,
    this.referente,
  });

  final String id;
  final String jornadaId;
  final String nombre;
  final String paterno;
  final String materno;
  final DateTime fechaNacimiento;
  final String municipioInegi;
  final String filenameStem;
  final String filename;
  final String dedupeKey;
  final DateTime createdAt;
  final SyncStatus status;
  final String? curp;
  final String? claveElector;
  final String? sourceImageFilename;
  final String? numeroTelefonico;
  final String? calle;
  final String? numeroDomicilio;
  final String? colonia;
  final String? cp;
  final String? seccion;
  final String? municipio;
  final String? referente;

  factory IdcRecord.fromJson(Map<String, dynamic> json) => IdcRecord(
        id: json['identification_code'] as String? ?? json['id'] as String,
        jornadaId: json['jornada_id'] as String,
        nombre: json['nombre'] as String? ?? '',
        paterno: json['paterno'] as String? ?? '',
        materno: json['materno'] as String? ?? '',
        fechaNacimiento: DateTime.parse(json['fecha_nacimiento'] as String),
        municipioInegi: json['municipio_inegi'] as String,
        filenameStem: json['filename_stem'] as String,
        filename: json['filename'] as String,
        dedupeKey: json['dedupe_key'] as String,
        createdAt: DateTime.parse(json['created_at'] as String),
        status: SyncStatus.values.firstWhere(
          (value) => value.name == json['status'],
          orElse: () => SyncStatus.pending,
        ),
        curp: json['curp'] as String?,
        claveElector: json['clave_elector'] as String?,
        sourceImageFilename: json['source_image_filename'] as String?,
        numeroTelefonico: json['numero_telefonico'] as String?,
        calle: json['calle'] as String?,
        numeroDomicilio: json['numero_domicilio'] as String?,
        colonia: json['colonia'] as String?,
        cp: json['cp'] as String?,
        seccion: json['seccion'] as String?,
        municipio: json['municipio'] as String?,
        referente: json['referente'] as String?,
      );

  Map<String, Object?> toJson() => {
        'id': id,
        'identification_code': id,
        'jornada_id': jornadaId,
        'nombre': nombre,
        'paterno': paterno,
        'materno': materno,
        'fecha_nacimiento': fechaNacimiento.toIso8601String(),
        'municipio_inegi': municipioInegi,
        'filename_stem': filenameStem,
        'filename': filename,
        'dedupe_key': dedupeKey,
        'created_at': createdAt.toIso8601String(),
        'status': status.name,
        'curp': curp,
        'clave_elector': claveElector,
        'source_image_filename': sourceImageFilename,
        'numero_telefonico': numeroTelefonico,
        'calle': calle,
        'numero_domicilio': numeroDomicilio,
        'colonia': colonia,
        'cp': cp,
        'seccion': seccion,
        'municipio': municipio,
        'referente': referente,
      };
}
