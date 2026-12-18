# Contrato del puerto de sincronización

Este repositorio contiene el cliente y el contrato `SyncPort`; no contiene la implementación del receptor ni sus credenciales operativas.

El límite está en `lib/core/sync/sync_port.dart`. `SyncService` es el adaptador HTTPS actual. El código y el despliegue del receptor se mantienen como una herramienta separada.

## Operación Dart

```dart
Future<SyncResult> send({
  required AppConfig config,
  required List<IdcRecord> records,
});

void close();
```

`AppConfig` aporta `endpoint`, `token`, `jornadaId` y `operator` en tiempo de ejecución. Ninguno se versiona. El adaptador rechaza una configuración inválida, una lista vacía, registros de otra jornada, identidades incompletas e IDs repetidos antes de transmitir.

`SyncResult` conserva `requestId`, `message`, `inserted`, `duplicateRequest` y `duplicateRecords`.

## Solicitud HTTP

- Método `POST` sobre HTTPS.
- `Content-Type: application/json; charset=utf-8`.
- El cuerpo se codifica como JSON UTF-8.
- `AppConfig` exige una URL HTTPS con host, sin credenciales de usuario ni fragmento. El adaptador actual acepta Apps Script y otros receptores compatibles.

```json
{
  "action": "upsert_records",
  "token": "<TOKEN_EN_TIEMPO_DE_EJECUCION>",
  "request_id": "<64_HEX_MINUSCULAS>",
  "jornada_id": "<JORNADA>",
  "operador": "<OPERADOR>",
  "records": [
    {
      "id": "<IDENTIFICATION_CODE>",
      "jornada_id": "<JORNADA>",
      "nombre": "...",
      "paterno": "...",
      "materno": "...",
      "fecha_nacimiento": "yyyy-MM-dd",
      "municipio_inegi": "039",
      "filename_stem": "...",
      "filename": "...",
      "dedupe_key": "...",
      "created_at": "<ISO_8601>",
      "status": "pending",
      "curp": "...",
      "clave_elector": "...",
      "source_image_filename": "...",
      "numero_telefonico": "...",
      "calle": "...",
      "numero_domicilio": "...",
      "colonia": "...",
      "cp": "...",
      "seccion": "...",
      "municipio": "...",
      "referente": "..."
    }
  ]
}
```

Los campos opcionales del modelo pueden viajar como `null`; el receptor decide sus validaciones de negocio. `id`, `jornada_id`, `filename`, `filename_stem` y `dedupe_key` forman la identidad local del registro.

`request_id` es SHA-256, en hexadecimal minúsculo, del texto formado por `jornada_id` y las entradas `id:dedupe_key` ordenadas lexicográficamente, separadas por `|`. Un reintento del mismo lote conserva el identificador.

El cliente no repite el `POST` cuando el servicio responde con redirección: obtiene por `GET` la respuesta final únicamente si el destino es HTTPS y pertenece al host de contenido permitido por el adaptador. Esto evita duplicar una escritura cuya respuesta haya sido redirigida.

## Respuesta aceptada

```json
{
  "ok": true,
  "message": "...",
  "request_id": "<64_HEX_MINUSCULAS>",
  "inserted": 1,
  "duplicates": [],
  "duplicate_request": false
}
```

El cliente exige JSON de objeto, `ok == true` y `request_id` exactamente igual al enviado. `inserted` debe ser un entero no negativo y `duplicates`, cuando está presente, una lista cuya longitud se expone como `duplicateRecords`.

Si `duplicate_request` no es `true`, el cliente solo acepta la confirmación cuando `inserted + duplicates.length == records.length`. Un conteo ausente, fraccionario, negativo o incompleto es ambiguo: produce `StateError` y mantiene todos los registros pendientes. Esto incluye el caso `inserted: 0` con una lista de duplicados que no cubre el lote.

Una repetición confirmada del mismo lote usa `duplicate_request: true` e `inserted: 0`; en ese caso puede omitir `duplicates`. Si declara `duplicate_request: true` con `inserted > 0`, la respuesta es contradictoria: produce `StateError` y el cliente no archiva el lote.

## Respuesta rechazada o fallo

```json
{
  "ok": false,
  "error": "unauthorized|empty_records|missing_action|invalid_payload|internal_error",
  "message": "..."
}
```

Un error HTTP, JSON inválido, respuesta sin correlación o `ok != true` produce `StateError`. La aplicación conserva los registros pendientes; no los marca como confirmados por una respuesta ambigua. Los mensajes redactan el token antes de mostrar detalles.

## Semántica mínima del receptor

1. Autenticar antes de procesar.
2. Rechazar acciones distintas de `upsert_records` y lotes vacíos.
3. Validar la jornada y la identidad de cada registro antes de escribir.
4. Usar `request_id` para reconocer reintentos sin duplicar escrituras.
5. Usar `dedupe_key` para reconocer registros ya almacenados.
6. Confirmar cuántas filas se insertaron y correlacionar siempre `request_id`.
7. No registrar tokens, cuerpos sensibles ni secretos en logs o errores.

## Verificación

Las pruebas del cliente usan dobles del puerto y un servidor HTTP local; no necesitan el código del receptor. Las pruebas del receptor y su despliegue pertenecen a la herramienta operativa separada.
