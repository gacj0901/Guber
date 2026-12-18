import 'dart:io';

import 'package:flutter/material.dart';

import 'core/config/app_config.dart';
import 'core/models/idc_record.dart';
import 'core/ocr/ocr_field_parser.dart';
import 'core/storage/file_store.dart';
import 'core/storage/local_database.dart';
import 'core/storage/storage_layout.dart';
import 'core/sync/sync_service.dart';
import 'features/capture/camera_capture_page.dart';

const _idcBackground = Color(0xFFE3DCDC);
const _idcButton = Color(0xFFFF5F42);
const _idcHeader = Color(0xFF6EFF73);
const _idcText = Color(0xFF263238);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final layout = await StorageLayout.initialize();
  final database = await LocalDatabase.open();
  runApp(IdcApp(FileStore(layout, database), const ConfigStore()));
}

class IdcApp extends StatelessWidget {
  const IdcApp(this.store, this.configStore, {super.key});

  final FileStore store;
  final ConfigStore configStore;

  @override
  Widget build(BuildContext context) => MaterialApp(
        debugShowCheckedModeBanner: false,
        title: 'ID-CAP',
        theme: ThemeData(
          useMaterial3: true,
          colorScheme: ColorScheme.fromSeed(
            seedColor: _idcButton,
            brightness: Brightness.light,
          ).copyWith(
            primary: _idcButton,
            onPrimary: Colors.white,
            surface: _idcBackground,
            onSurface: _idcText,
          ),
          scaffoldBackgroundColor: _idcBackground,
          appBarTheme: const AppBarTheme(
            backgroundColor: _idcHeader,
            foregroundColor: _idcText,
            surfaceTintColor: Colors.transparent,
          ),
          filledButtonTheme: FilledButtonThemeData(
            style: FilledButton.styleFrom(
              backgroundColor: _idcButton,
              foregroundColor: Colors.white,
            ),
          ),
          elevatedButtonTheme: ElevatedButtonThemeData(
            style: ElevatedButton.styleFrom(
              backgroundColor: _idcButton,
              foregroundColor: Colors.white,
            ),
          ),
          outlinedButtonTheme: OutlinedButtonThemeData(
            style: OutlinedButton.styleFrom(
              foregroundColor: _idcButton,
              side: const BorderSide(color: _idcButton),
            ),
          ),
          textButtonTheme: TextButtonThemeData(
            style: TextButton.styleFrom(foregroundColor: _idcButton),
          ),
          floatingActionButtonTheme: const FloatingActionButtonThemeData(
            backgroundColor: _idcButton,
            foregroundColor: Colors.white,
          ),
        ),
        home: CaptureStub(store, configStore),
      );
}

class CaptureStub extends StatefulWidget {
  const CaptureStub(this.store, this.configStore, {this.sync, super.key});

  final FileStore store;
  final ConfigStore configStore;
  final SyncPort? sync;

  @override
  State<CaptureStub> createState() => _CaptureStubState();
}

class _CaptureStubState extends State<CaptureStub> {
  final _name = TextEditingController();
  final _paterno = TextEditingController();
  final _materno = TextEditingController();
  final _municipioInegi = TextEditingController(text: '039');
  final _curp = TextEditingController();
  final _claveElector = TextEditingController();
  final _telefono = TextEditingController();
  final _calle = TextEditingController();
  final _numeroDomicilio = TextEditingController();
  final _colonia = TextEditingController();
  final _cp = TextEditingController();
  final _seccion = TextEditingController();
  final _municipio = TextEditingController();
  final _referente = TextEditingController();
  DateTime? _birthDate;
  String? _sourceImagePath;
  final _ocrText = TextEditingController();
  late final SyncPort _sync;
  late final bool _ownsSync;
  AppConfig _config = const AppConfig();
  String _message = 'Núcleo de almacenamiento listo.';
  bool _saving = false;
  bool _sending = false;
  int _selectedTab = 0;
  late Future<List<FileSystemEntity>> _pendingFuture;
  late Future<List<Directory>> _cutsFuture;

  @override
  void initState() {
    super.initState();
    _ownsSync = widget.sync == null;
    _sync = widget.sync ?? SyncService();
    _reloadStorage();
    _loadConfig();
  }

  Future<void> _loadConfig() async {
    final config = await widget.configStore.load(widget.store.layout);
    if (mounted) setState(() => _config = config);
  }

  void _reloadStorage() {
    _pendingFuture = widget.store.listPending();
    _cutsFuture = widget.store.listSentCuts();
  }

  @override
  void dispose() {
    _name.dispose();
    _paterno.dispose();
    _materno.dispose();
    _municipioInegi.dispose();
    _curp.dispose();
    _claveElector.dispose();
    _telefono.dispose();
    _calle.dispose();
    _numeroDomicilio.dispose();
    _colonia.dispose();
    _cp.dispose();
    _seccion.dispose();
    _municipio.dispose();
    _referente.dispose();
    _ocrText.dispose();
    if (_ownsSync) _sync.close();
    super.dispose();
  }

  Future<void> _savePending() async {
    if (_saving || _sending) return;
    if (_name.text.trim().isEmpty) {
      setState(() => _message = 'Escribe el nombre antes de guardar la ficha.');
      return;
    }
    if (_birthDate == null) {
      setState(() => _message =
          'Selecciona la fecha de nacimiento antes de guardar la ficha.');
      return;
    }
    setState(() => _saving = true);
    late final IdcRecord record;
    try {
      record = await widget.store.createPending(
        jornadaId: _config.jornadaId,
        nombre: _name.text,
        paterno: _paterno.text,
        materno: _materno.text,
        fechaNacimiento: _birthDate!,
        municipioInegi: _municipioInegi.text,
        curp: _curp.text.isEmpty ? null : _curp.text,
        claveElector: _claveElector.text.isEmpty ? null : _claveElector.text,
        sourceImagePath: _sourceImagePath,
        numeroTelefonico: _telefono.text,
        calle: _calle.text,
        numeroDomicilio: _numeroDomicilio.text,
        colonia: _colonia.text,
        cp: _cp.text,
        seccion: _seccion.text,
        municipio: _municipio.text,
        referente: _referente.text,
      );
      setState(() {
        _message = 'Ficha guardada en este dispositivo. Enviando al receptor…';
        _sourceImagePath = null;
        _ocrText.clear();
        _name.clear();
        _paterno.clear();
        _materno.clear();
        _birthDate = null;
        _curp.clear();
        _claveElector.clear();
        _telefono.clear();
        _calle.clear();
        _numeroDomicilio.clear();
        _colonia.clear();
        _cp.clear();
        _seccion.clear();
        _municipio.clear();
        _referente.clear();
        _reloadStorage();
      });

      // Guardar explícitamente la ficha dispara el envío individual. Si la
      // red o el receptor no están disponibles, la ficha queda en pendientes
      // y puede reenviarse desde la sección de almacenamiento.
      if (_sending) {
        setState(() {
          _message = 'Ficha guardada localmente. Hay otra sincronización en '
              'curso; reintenta esta ficha desde Datos locales.';
        });
        return;
      }
      setState(() {
        _sending = true;
        _message = 'Ficha guardada en este dispositivo. Enviando al receptor…';
      });
      try {
        final result = await _sync.send(config: _config, records: [record]);
        late final Directory cut;
        try {
          cut = await widget.store.moveConfirmedBatch(
            records: [record],
            destinationLink: _config.endpoint,
          );
        } catch (error) {
          if (!mounted) return;
          setState(() {
            _message = 'El receptor confirmó la ficha, pero el archivado local '
                'falló: $error. No borres archivos; revisa Datos locales '
                'antes de reintentar.';
            _reloadStorage();
          });
          return;
        }
        if (!mounted) return;
        setState(() {
          _message = result.duplicateRequest
              ? 'El receptor ya había recibido esta ficha; quedó archivada en '
                  '${cut.uri.pathSegments.last}.'
              : 'El receptor recibió ${result.inserted} fila(s). Copia local en '
                  '${cut.uri.pathSegments.last}.';
          _reloadStorage();
        });
      } catch (error) {
        if (!mounted) return;
        setState(() {
          _message = 'Ficha guardada localmente, pero no se pudo enviar al '
              'receptor: $error. Sigue en 01_PENDIENTES para reintentar.';
          _reloadStorage();
        });
      } finally {
        if (mounted) setState(() => _sending = false);
      }
    } catch (error) {
      if (mounted) setState(() => _message = error.toString());
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _openSettings() async {
    final result = await showDialog<AppConfig>(
      context: context,
      builder: (_) => _EndpointSettingsDialog(config: _config),
    );
    if (!mounted || result == null) return;
    await widget.configStore.save(widget.store.layout, result);
    if (!mounted) return;
    setState(() {
      _config = result;
      _message = result.isReady
          ? 'Configuración guardada.'
          : 'Configuración guardada. ${result.configurationIssue}';
    });
  }

  Future<void> _sendOne(String path) async {
    try {
      final record = await widget.store.readPendingRecord(path);
      await _sendRecords([record]);
    } catch (error) {
      if (mounted) setState(() => _message = error.toString());
    }
  }

  Future<void> _sendAll() async {
    try {
      final records = await widget.store.readAllPendingRecords();
      await _sendRecords(records);
    } catch (error) {
      if (mounted) setState(() => _message = error.toString());
    }
  }

  Future<void> _sendRecords(List<IdcRecord> records) async {
    if (_sending || _saving) return;
    setState(() => _sending = true);
    try {
      if (records.isEmpty) throw StateError('No hay registros pendientes.');
      if (!_config.isReady) {
        throw StateError(
          _config.configurationIssue ?? 'La configuración no es válida.',
        );
      }
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Confirmar envío'),
          content: Text(
            'Se enviarán ${records.length} registro(s). Solo se moverán al corte si el servidor responde correctamente.',
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Cancelar')),
            FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Enviar')),
          ],
        ),
      );
      if (!mounted || confirmed != true) return;
      setState(() => _message = 'Enviando ${records.length} registro(s)...');
      final result = await _sync.send(config: _config, records: records);
      late final Directory cut;
      try {
        cut = await widget.store.moveConfirmedBatch(
          records: records,
          destinationLink: _config.endpoint,
        );
      } catch (error) {
        throw StateError(
          'El receptor confirmó el lote, pero el archivado local falló: $error. '
          'No borres archivos; revisa Datos locales antes de reintentar.',
        );
      }
      if (!mounted) return;
      setState(() {
        final outcome = result.duplicateRequest
            ? 'El receptor confirmó que este lote ya se había recibido.'
            : 'El receptor recibió ${result.inserted} fila(s) nueva(s)'
                '${result.duplicateRecords > 0 ? ' y reconoció ${result.duplicateRecords} duplicado(s)' : ''}.';
        _message =
            '$outcome Corte de respaldo en el dispositivo: ${cut.uri.pathSegments.last}';
        _reloadStorage();
      });
      if (result.message.isNotEmpty) {
        debugPrint('Respuesta del endpoint: ${result.message}');
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _openCamera() async {
    final draft = await Navigator.of(context).push<CaptureDraft>(
      MaterialPageRoute(builder: (_) => const CameraCapturePage()),
    );
    if (!mounted || draft == null) return;
    final parsed = OcrFieldParser.parse(draft.ocrText);
    var filledFields = 0;
    void fillIfBlank(TextEditingController controller, String? value) {
      final candidate = value?.trim();
      if (controller.text.trim().isEmpty &&
          candidate != null &&
          candidate.isNotEmpty) {
        controller.text = candidate;
        filledFields++;
      }
    }

    setState(() {
      _sourceImagePath = draft.imagePath;
      _ocrText.text = draft.ocrText;
      // OCR es asistivo: solo propone datos detectados y nunca reemplaza
      // lo que el operador ya capturó manualmente.
      fillIfBlank(_name, parsed.nombre);
      fillIfBlank(_paterno, parsed.paterno);
      fillIfBlank(_materno, parsed.materno);
      fillIfBlank(_curp, parsed.curp);
      fillIfBlank(_claveElector, parsed.claveElector);
      fillIfBlank(_calle, parsed.calle);
      fillIfBlank(_numeroDomicilio, parsed.numeroDomicilio);
      fillIfBlank(_colonia, parsed.colonia);
      fillIfBlank(_cp, parsed.cp);
      fillIfBlank(_seccion, parsed.seccion);
      fillIfBlank(_municipio, parsed.municipio);
      if (_birthDate == null && parsed.birthDate != null) {
        _birthDate = parsed.birthDate;
        filledFields++;
      }
      final detectorNote =
          draft.detectorMessage == null ? '' : ' ${draft.detectorMessage}';
      _message = (draft.ocrText.isEmpty
              ? 'Captura lista; no se detectaron datos con suficiente confianza. '
                  'Completa el formulario manualmente.'
              : filledFields == 0
                  ? 'OCR ejecutado, pero no encontró campos nuevos. '
                      'Revisa el texto detectado y completa el formulario manualmente.'
                  : 'OCR propuso $filledFields campo(s). Verifica cada dato antes de guardar.') +
          detectorNote;
    });
  }

  Future<void> _pickBirthDate() async {
    final selected = await showDatePicker(
      context: context,
      firstDate: DateTime(1900),
      lastDate: DateTime.now(),
      initialDate: _birthDate ?? DateTime(1996, 9, 8),
    );
    if (selected != null) setState(() => _birthDate = selected);
  }

  Future<void> _deleteItem(String path) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Confirmar eliminación'),
        content: Text(path.toLowerCase().endsWith('.json')
            ? 'Se eliminará la ficha y, si tiene una, su imagen de respaldo del dispositivo:\n$path'
            : 'Se eliminará el corte completo, incluidas sus fichas e imágenes de respaldo:\n$path'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancelar')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Eliminar')),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await widget.store.deleteOperatorItem(path);
      setState(() {
        _message = 'Elemento eliminado localmente.';
        _reloadStorage();
      });
    } catch (error) {
      setState(() => _message = error.toString());
    }
  }

  Future<void> _refreshLocalData() async {
    if (!mounted) return;
    setState(_reloadStorage);
    await Future.wait([_pendingFuture, _cutsFuture]);
  }

  Future<void> _openLocalItem(FileSystemEntity item) async {
    if (item is Directory) {
      final files = await item
          .list(followLinks: false)
          .where((entity) => entity is File)
          .cast<File>()
          .where((file) =>
              file.path.toLowerCase().endsWith('.json') &&
              file.uri.pathSegments.last != 'manifest.json')
          .toList();
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(item.uri.pathSegments.last),
          content: SizedBox(
            width: double.maxFinite,
            height: 360,
            child: files.isEmpty
                ? const Center(child: Text('Este corte no contiene fichas.'))
                : ListView.builder(
                    itemCount: files.length,
                    itemBuilder: (context, index) {
                      final file = files[index];
                      return ListTile(
                        leading: const Icon(Icons.description_outlined),
                        title: Text(file.uri.pathSegments.last),
                        onTap: () {
                          Navigator.pop(context);
                          _openLocalItem(file);
                        },
                      );
                    },
                  ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cerrar'),
            ),
          ],
        ),
      );
      return;
    }

    if (item is! File || !item.path.toLowerCase().endsWith('.json')) return;
    try {
      final record = await widget.store.readPendingRecord(item.path);
      if (!mounted) return;
      await _showLocalRecord(record, item.path);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('No se pudo abrir la ficha: $error')),
        );
      }
    }
  }

  Future<void> _showLocalRecord(IdcRecord record, String path) async {
    final date = record.fechaNacimiento;
    final dateText = '${date.day.toString().padLeft(2, '0')}/'
        '${date.month.toString().padLeft(2, '0')}/${date.year}';
    File? backupImage;
    if (record.sourceImageFilename != null) {
      final candidate = File(
        '${File(path).parent.path}/${record.sourceImageFilename}',
      );
      if (await candidate.exists()) backupImage = candidate;
    }
    if (!mounted) return;
    final fields = <(String, String)>[
      ('Código de identificación', record.id),
      ('Nombre', record.nombre),
      ('Apellido paterno', record.paterno),
      ('Apellido materno', record.materno),
      ('CURP', record.curp ?? ''),
      ('Clave de elector', record.claveElector ?? ''),
      ('Fecha de nacimiento', dateText),
      ('Teléfono', record.numeroTelefonico ?? ''),
      ('Calle', record.calle ?? ''),
      ('Número de domicilio', record.numeroDomicilio ?? ''),
      ('Colonia', record.colonia ?? ''),
      ('CP', record.cp ?? ''),
      ('Sección', record.seccion ?? ''),
      ('Municipio', record.municipio ?? ''),
      ('Clave INEGI de municipio', record.municipioInegi),
      ('Referente', record.referente ?? ''),
      ('Jornada', record.jornadaId),
      ('Archivo', record.filename),
    ];
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Ficha guardada en el dispositivo'),
        content: SizedBox(
          width: double.maxFinite,
          height: 480,
          child: ListView(
            children: [
              if (backupImage != null) ...[
                const ListTile(
                  leading: Icon(Icons.photo_library_outlined),
                  title: Text('Respaldo de imagen guardado en este celular'),
                ),
                GestureDetector(
                  onTap: () => showDialog<void>(
                    context: context,
                    builder: (context) => Dialog(
                      child: InteractiveViewer(
                        child: Image.file(backupImage!, fit: BoxFit.contain),
                      ),
                    ),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: Image.file(
                      backupImage,
                      height: 180,
                      fit: BoxFit.contain,
                    ),
                  ),
                ),
                const ListTile(
                  dense: true,
                  title: Text('Toca la imagen para ampliarla'),
                ),
              ] else if (record.sourceImageFilename != null)
                const ListTile(
                  leading: Icon(Icons.image_not_supported_outlined),
                  title: Text('No se encontró el respaldo de imagen'),
                ),
              ...fields.map(
                (field) => ListTile(
                  dense: true,
                  title: Text(field.$1),
                  subtitle: SelectableText(
                    field.$2.isEmpty ? 'Sin dato' : field.$2,
                  ),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cerrar'),
          ),
          TextButton.icon(
            onPressed: () {
              Navigator.pop(context);
              _deleteItem(path);
            },
            icon: const Icon(Icons.delete_outline),
            label: const Text('Borrar ficha'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: const Text('ID-CAP'),
          actions: [
            IconButton(
              onPressed: _sending || _saving ? null : _openSettings,
              icon: const Icon(Icons.settings),
            )
          ],
        ),
        body: IndexedStack(
          index: _selectedTab,
          children: [
            ListView(
              padding: const EdgeInsets.all(16),
              children: [
                const Text('Base de almacenamiento',
                    style:
                        TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
                const SizedBox(height: 8),
                const Text(
                  'Escanea la credencial, revisa y corrige los campos detectados, y completa los que falten. Al guardar se conserva una copia local y se intenta enviar la ficha al receptor configurado; si falla la conexión, queda pendiente para reintentar.',
                ),
                const SizedBox(height: 16),
                FilledButton.icon(
                  onPressed: _openCamera,
                  icon: const Icon(Icons.document_scanner),
                  label: const Text('Escanear credencial y leer campos'),
                ),
                if (_sourceImagePath != null) ...[
                  const SizedBox(height: 12),
                  const Text(
                    'Revisa los datos sugeridos por el escáner. Los campos no reconocidos permanecen vacíos para que los completes.',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 12),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: Image.file(File(_sourceImagePath!),
                        height: 160, fit: BoxFit.cover),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _ocrText,
                    minLines: 2,
                    maxLines: 5,
                    decoration: const InputDecoration(
                      labelText: 'Texto detectado por OCR (editable)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                TextField(
                    controller: _name,
                    decoration: const InputDecoration(labelText: 'Nombre(s)')),
                TextField(
                    controller: _paterno,
                    decoration:
                        const InputDecoration(labelText: 'Apellido paterno')),
                TextField(
                    controller: _materno,
                    decoration:
                        const InputDecoration(labelText: 'Apellido materno')),
                TextField(
                  controller: _curp,
                  textCapitalization: TextCapitalization.characters,
                  decoration: const InputDecoration(
                      labelText:
                          'CURP (OCR; verificar o capturar manualmente)'),
                ),
                TextField(
                  controller: _claveElector,
                  textCapitalization: TextCapitalization.characters,
                  decoration: const InputDecoration(
                      labelText: 'Clave de elector (opcional)'),
                ),
                TextField(
                    controller: _calle,
                    decoration: const InputDecoration(labelText: 'calle')),
                TextField(
                    controller: _numeroDomicilio,
                    decoration: const InputDecoration(
                        labelText: 'numero de domicilio')),
                TextField(
                    controller: _colonia,
                    decoration: const InputDecoration(labelText: 'Colonia')),
                TextField(
                    controller: _cp,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'CP')),
                TextField(
                    controller: _seccion,
                    decoration: const InputDecoration(labelText: 'Sección')),
                TextField(
                    controller: _municipio,
                    decoration: const InputDecoration(labelText: 'Municipio')),
                TextField(
                  controller: _municipioInegi,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                      labelText:
                          'Clave INEGI municipal (para nombre de archivo)'),
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title:
                      const Text('Fecha de nacimiento (manual, obligatoria)'),
                  subtitle: Text(_birthDate == null
                      ? 'Toca el calendario para seleccionarla'
                      : '${_birthDate!.day.toString().padLeft(2, '0')}/'
                          '${_birthDate!.month.toString().padLeft(2, '0')}/${_birthDate!.year}'),
                  trailing: IconButton(
                      icon: const Icon(Icons.calendar_month),
                      onPressed: _pickBirthDate),
                ),
                TextField(
                  controller: _telefono,
                  keyboardType: TextInputType.phone,
                  decoration:
                      const InputDecoration(labelText: 'Número Telefónico'),
                ),
                TextField(
                    controller: _referente,
                    decoration: const InputDecoration(labelText: 'Referente')),
                const SizedBox(height: 16),
                FilledButton.icon(
                  onPressed: _saving || _sending ? null : _savePending,
                  icon: _saving || _sending
                      ? const SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.save),
                  label: Text(
                    _saving || _sending
                        ? 'Procesando…'
                        : 'Guardar ficha y enviar',
                  ),
                ),
                const SizedBox(height: 16),
                Text(_message),
                const SizedBox(height: 8),
                Card(
                  child: ListTile(
                    leading: Icon(
                        _config.isReady ? Icons.cloud_done : Icons.cloud_off),
                    title: Text(_config.isReady
                        ? 'Envío configurado'
                        : 'Envío sin configurar'),
                    subtitle: Text(_config.jornadaId),
                    trailing: TextButton(
                        onPressed: _openSettings,
                        child: const Text('Configurar')),
                  ),
                ),
              ],
            ),
            _buildLocalDataTab(),
          ],
        ),
        bottomNavigationBar: NavigationBar(
          selectedIndex: _selectedTab,
          onDestinationSelected: (index) {
            setState(() {
              _selectedTab = index;
              if (index == 1) _reloadStorage();
            });
          },
          destinations: const [
            NavigationDestination(
              icon: Icon(Icons.document_scanner_outlined),
              selectedIcon: Icon(Icons.document_scanner),
              label: 'Captura',
            ),
            NavigationDestination(
              icon: Icon(Icons.folder_outlined),
              selectedIcon: Icon(Icons.folder),
              label: 'Datos locales',
            ),
          ],
        ),
      );

  Widget _buildLocalDataTab() => RefreshIndicator(
        onRefresh: _refreshLocalData,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            const Text(
              'Datos guardados en este celular',
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            const Text(
              'Toca una ficha para consultar sus datos. Los cortes contienen fichas que la app archivó después de confirmar el envío. Desliza hacia abajo para actualizar.',
            ),
            const SizedBox(height: 16),
            FutureBuilder<List<FileSystemEntity>>(
              future: _pendingFuture,
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return const Card(
                    child: ListTile(
                      leading: CircularProgressIndicator(),
                      title: Text('Cargando fichas locales…'),
                    ),
                  );
                }
                if (snapshot.hasError) {
                  return Card(
                    child: ListTile(
                      leading: const Icon(Icons.error_outline),
                      title: const Text('No se pudieron leer las fichas'),
                      subtitle: Text('${snapshot.error}'),
                    ),
                  );
                }
                final items = snapshot.data ?? const <FileSystemEntity>[];
                return _StorageSection(
                  title: '01_PENDIENTES (${items.length})',
                  items: items,
                  onDelete: _deleteItem,
                  onOpen: _openLocalItem,
                  onSend: _sendOne,
                  actionsEnabled: !_sending && !_saving,
                  headerAction: items.isEmpty
                      ? null
                      : FilledButton.icon(
                          onPressed: _sending || _saving ? null : _sendAll,
                          icon: _sending
                              ? const SizedBox.square(
                                  dimension: 18,
                                  child:
                                      CircularProgressIndicator(strokeWidth: 2),
                                )
                              : const Icon(Icons.cloud_upload),
                          label: Text(
                            _sending
                                ? 'Enviando…'
                                : 'Enviar lote (${items.length})',
                          ),
                        ),
                );
              },
            ),
            FutureBuilder<List<Directory>>(
              future: _cutsFuture,
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return const Card(
                    child: ListTile(
                      leading: CircularProgressIndicator(),
                      title: Text('Cargando cortes enviados…'),
                    ),
                  );
                }
                if (snapshot.hasError) {
                  return Card(
                    child: ListTile(
                      leading: const Icon(Icons.error_outline),
                      title: const Text('No se pudieron leer los cortes'),
                      subtitle: Text('${snapshot.error}'),
                    ),
                  );
                }
                final items = snapshot.data ?? const <Directory>[];
                return _StorageSection(
                  title: '02_CORTES_ENVIADOS (${items.length})',
                  items: items.cast<FileSystemEntity>(),
                  onDelete: _deleteItem,
                  onOpen: _openLocalItem,
                  actionsEnabled: !_sending && !_saving,
                );
              },
            ),
            const SizedBox(height: 12),
            const Card(
              child: ListTile(
                leading: Icon(Icons.phone_android),
                title: Text('Almacenamiento privado de ID-CAP'),
                subtitle: Text(
                  'Las fichas y fotografías se conservan en el espacio de la app en este dispositivo; no se muestran como archivos sueltos en Descargas.',
                ),
              ),
            ),
          ],
        ),
      );
}

class _EndpointSettingsDialog extends StatefulWidget {
  const _EndpointSettingsDialog({required this.config});

  final AppConfig config;

  @override
  State<_EndpointSettingsDialog> createState() =>
      _EndpointSettingsDialogState();
}

class _EndpointSettingsDialogState extends State<_EndpointSettingsDialog> {
  late final TextEditingController _endpoint;
  late final TextEditingController _token;
  late final TextEditingController _jornada;
  late final TextEditingController _operador;

  @override
  void initState() {
    super.initState();
    _endpoint = TextEditingController(text: widget.config.endpoint);
    _token = TextEditingController(text: widget.config.token);
    _jornada = TextEditingController(text: widget.config.jornadaId);
    _operador = TextEditingController(text: widget.config.operator);
  }

  @override
  void dispose() {
    _endpoint.dispose();
    _token.dispose();
    _jornada.dispose();
    _operador.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Configuración de envío'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: _endpoint,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(
                  labelText: 'URL HTTPS del receptor',
                  hintText: 'https://script.google.com/macros/s/.../exec',
                ),
              ),
              const Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  'Usa la URL /exec de Apps Script o la de otro receptor compatible; no el enlace de una hoja.',
                  style: TextStyle(fontSize: 12),
                ),
              ),
              TextField(
                controller: _token,
                obscureText: true,
                enableSuggestions: false,
                autocorrect: false,
                decoration: const InputDecoration(
                  labelText: 'Token de acceso del receptor',
                ),
              ),
              TextField(
                controller: _jornada,
                decoration: const InputDecoration(
                  labelText: 'Identificador de jornada',
                ),
              ),
              TextField(
                controller: _operador,
                decoration: const InputDecoration(
                  labelText: 'Operador (opcional)',
                ),
              ),
              const SizedBox(height: 12),
              const Text(
                'El receptor debe aceptar el contrato JSON de ID-CAP. Una hoja de cálculo o una página web no recibe este POST.',
                style: TextStyle(fontSize: 12),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(
              context,
              AppConfig(
                endpoint: _endpoint.text.trim(),
                token: _token.text,
                jornadaId: _jornada.text.trim(),
                operator: _operador.text.trim(),
              ),
            ),
            child: const Text('Guardar'),
          ),
        ],
      );
}

class _StorageSection extends StatelessWidget {
  const _StorageSection({
    required this.title,
    required this.items,
    required this.onDelete,
    this.onOpen,
    this.onSend,
    this.headerAction,
    this.actionsEnabled = true,
  });

  final String title;
  final List<FileSystemEntity> items;
  final Future<void> Function(String path) onDelete;
  final Future<void> Function(FileSystemEntity item)? onOpen;
  final Future<void> Function(String path)? onSend;
  final Widget? headerAction;
  final bool actionsEnabled;

  @override
  Widget build(BuildContext context) => Card(
        child: ExpansionTile(
          title: Text(title),
          subtitle: headerAction,
          children: items.isEmpty
              ? [const ListTile(title: Text('Sin elementos'))]
              : items
                  .map(
                    (item) => ListTile(
                      dense: true,
                      leading: Icon(item is Directory
                          ? Icons.folder_outlined
                          : Icons.description_outlined),
                      title: Text(item.uri.pathSegments.last),
                      subtitle: onOpen == null
                          ? null
                          : Text(item is Directory
                              ? 'Toca para consultar las fichas de este corte'
                              : 'Toca para consultar los datos de la ficha'),
                      onTap: onOpen == null ? null : () => onOpen!(item),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (onSend != null)
                            IconButton(
                              tooltip: 'Enviar individual',
                              icon: const Icon(Icons.cloud_upload_outlined),
                              onPressed: actionsEnabled
                                  ? () => onSend!(item.path)
                                  : null,
                            ),
                          IconButton(
                            icon: const Icon(Icons.delete_outline),
                            onPressed: actionsEnabled
                                ? () => onDelete(item.path)
                                : null,
                          ),
                        ],
                      ),
                    ),
                  )
                  .toList(),
        ),
      );
}
