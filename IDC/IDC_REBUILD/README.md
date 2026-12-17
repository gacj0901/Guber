# IDC Rebuild

Reconstrucción móvil offline-first de ID-CAP.

## Funcionalidad actual

- Guarda registros en `01_PENDIENTES`.
- Genera cortes en `02_CORTES_ENVIADOS` después de una confirmación de envío.
- Usa nombres legibles con el formato definido para IDC.
- Mantiene un índice SQLite local para evitar duplicados aunque el operador borre archivos.
- Captura credenciales con guía visual y conserva la imagen local.
- Ejecuta OCR local con ML Kit y permite corregir los campos antes de guardar.
- Envía registros individualmente o por lote a un Web App de Apps Script.
- Mantiene una pestaña remota de deduplicación separada de la tabla operativa.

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

El workflow `.github/workflows/android-apk.yml` ejecuta `flutter analyze`, `flutter test` y genera un APK instalable como artefacto de GitHub Actions.

Después de crear un repositorio vacío en GitHub, desde esta carpeta:

```text
git init
git add .
git commit -m "Base funcional IDC"
git branch -M main
git remote add origin https://github.com/USUARIO/REPOSITORIO.git
git push -u origin main
```

Luego abre la pestaña **Actions**, espera a que termine `Build Android APK` y descarga el artefacto `idc-rebuild-apk`.

El APK generado por este workflow es para instalación de prueba. Para una distribución formal se debe configurar una firma Android privada mediante secretos de GitHub; nunca se deben subir keystores, contraseñas, tokens ni datos personales al repositorio.
