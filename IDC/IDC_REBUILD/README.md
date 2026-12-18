# IDC Rebuild

Reconstrucción móvil offline-first de ID-CAP.

## Funcionalidad actual

- Guarda registros en `01_PENDIENTES`.
- Genera cortes en `02_CORTES_ENVIADOS` después de una confirmación de envío.
- Usa nombres legibles con el formato definido para IDC.
- Mantiene un índice SQLite local para evitar duplicados aunque el operador borre archivos.
- Captura credenciales con guía visual y conserva la imagen local.
- Ejecuta OCR local con ML Kit y permite corregir los campos antes de guardar.
- Envía registros individualmente o por lote mediante el puerto `SyncPort`.
- Mantiene una pestaña remota de deduplicación separada de la tabla operativa.

## Sincronización

El contrato del puerto y del adaptador HTTPS está en [`docs/sync_port_contract.md`](docs/sync_port_contract.md). El código, las credenciales y el despliegue del receptor se mantienen en una herramienta separada, fuera de este repositorio.

## Credenciales locales

El token del receptor se guarda mediante `flutter_secure_storage`, usando el mecanismo seguro de cada plataforma; no forma parte de `config.json`. Al cargar una configuración anterior, la app migra primero el token al almacenamiento seguro y después reescribe el JSON sin ese campo. El backup de datos de Android está desactivado en el manifiesto.

## Estructura operativa

```text
IDC/
  01_PENDIENTES/
  02_CORTES_ENVIADOS/
    CORTE_AAAAMMDD-HHMMSS_LINK-XXXX/
```

El índice técnico se mantiene dentro del almacenamiento privado de la aplicación. No contiene nombres de archivo públicos adicionales.

## Ejecución

Instalar Flutter/Dart y ejecutar:

```text
flutter pub get
flutter analyze
flutter test
flutter run
```

## Preparación local del detector

El etiquetado y la generación auditable de COCO/YOLO se documentan en [`tools/README.md`](tools/README.md). Las imágenes, etiquetas y datasets con documentos personales deben mantenerse fuera del repositorio.

## Publicación mediante GitHub

El workflow versionado en la raíz, `.github/workflows/android-apk.yml`, ejecuta las pruebas Python, `flutter analyze`, `flutter test` y genera un APK instalable como artefacto de GitHub Actions. Se ejecuta al subir cambios a `main` o manualmente mediante **Run workflow**.

Para publicar cambios desde la raíz de este repositorio ya configurado:

```text
git add .github IDC/IDC_REBUILD
git commit -m "Describe el cambio"
git push origin main
```

Luego abre la pestaña **Actions**, espera a que termine `Build Android APK` y descarga el artefacto `idc-rebuild-apk`. La ejecución local y la compilación del APK no publican cambios ni sustituyen esta verificación remota.

El APK generado por este workflow es para instalación de prueba. Para una distribución formal se debe configurar una firma Android privada mediante secretos de GitHub; nunca se deben subir keystores, contraseñas, tokens ni datos personales al repositorio.
