/**
 * Receptor IDC para un Web App de Google Apps Script.
 *
 * Configura en Project Settings > Script properties:
 *   IDC_SHEET_ID   = ID de la hoja destino
 *   IDC_TOKEN      = token largo y aleatorio compartido con la app
 *   IDC_SHEET_NAME = nombre de la pestaña principal (opcional)
 */
function doPost(e) {
  var lock = LockService.getScriptLock();
  lock.waitLock(30000);

  try {
    var payload = JSON.parse(e.postData.contents || '{}');
    var properties = PropertiesService.getScriptProperties();
    var expectedToken = properties.getProperty('IDC_TOKEN');
    if (!expectedToken) {
      throw new Error('Falta configurar IDC_TOKEN en Script Properties.');
    }
    var sheetId = properties.getProperty('IDC_SHEET_ID');
    if (!sheetId) {
      throw new Error('Falta configurar IDC_SHEET_ID en Script Properties.');
    }
    var providedToken = payload && typeof payload.token === 'string' ? payload.token : '';
    if (!tokensEqual_(providedToken, expectedToken)) {
      throw new Error('Token inválido.');
    }

    validatePayload_(payload);
    var requestId = String(payload.request_id);
    var requestKey = 'IDC_REQUEST_' + requestId;
    var previous = properties.getProperty(requestKey);
    if (previous) {
      return json_({
        ok: true,
        duplicate_request: true,
        request_id: requestId,
        inserted: 0,
        message: 'El lote ya había sido procesado.'
      });
    }

    var spreadsheet = SpreadsheetApp.openById(sheetId);
    // Prefer the user's existing capture tab. This also avoids sending data
    // to a stale IDC_SHEET_NAME property left over from an earlier setup.
    var configuredSheetName = properties.getProperty('IDC_SHEET_NAME');
    var sheet = spreadsheet.getSheetByName('Hoja 1') ||
      (configuredSheetName ? spreadsheet.getSheetByName(configuredSheetName) : null) ||
      spreadsheet.getSheets()[0];
    var dedupeSheet = spreadsheet.getSheetByName('IDC_DEDUPE') || spreadsheet.insertSheet('IDC_DEDUPE');
    var sheetHeaders = ensureHeaders_(sheet, [
      'Nombre', 'apellidoPaterno', 'Apellido Materno', 'CURP', 'Clave de elector',
      'Numero Telefónico', 'calle', 'numero de domicilio', 'Colonia', 'CP',
      'Sección', 'Municipio', 'Referente', 'ID de ficha'
    ]);
    ensureHeaders_(dedupeSheet, ['dedupe_key', 'record_id', 'request_id', 'received_at']);

    var existing = existingDedupeKeys_(dedupeSheet);
    var idColumn = sheetHeaders.indexOf('ID de ficha') + 1;
    var existingRecordIds = existingRecordIds_(sheet, idColumn);
    var rows = [];
    var dedupeRows = [];
    var duplicates = [];
    var now = new Date();

    payload.records.forEach(function(record) {
      validateRecord_(record, payload.jornada_id);
      var key = String(record.dedupe_key);
      var recordId = String(record.id);
      if (existing.has(key) || existingRecordIds.has(recordId)) {
        duplicates.push({record_id: recordId, dedupe_key: key});
        // Si un intento anterior escribió la hoja principal pero falló antes
        // de IDC_DEDUPE, repara esa marca sin volver a insertar la persona.
        if (!existing.has(key)) {
          dedupeRows.push([key, recordId, requestId, now]);
          existing.add(key);
        }
        return;
      }
      existing.add(key);
      existingRecordIds.add(recordId);
      rows.push(recordRow_(record, sheetHeaders));
      dedupeRows.push([key, recordId, requestId, now]);
    });

    if (rows.length) {
      sheet.getRange(sheet.getLastRow() + 1, 1, rows.length, rows[0].length).setValues(rows);
    }
    if (dedupeRows.length) {
      dedupeSheet.getRange(dedupeSheet.getLastRow() + 1, 1, dedupeRows.length, dedupeRows[0].length)
        .setValues(dedupeRows);
    }

    properties.setProperty(requestKey, JSON.stringify({
      request_id: requestId,
      received_at: now.toISOString(),
      inserted: rows.length
    }));

    return json_({
      ok: true,
      duplicate_request: false,
      request_id: requestId,
      inserted: rows.length,
      duplicates: duplicates
    });
  } catch (error) {
    return json_({ok: false, error: String(error && error.message || error)});
  } finally {
    lock.releaseLock();
  }
}

function doGet() {
  return json_({ok: true, service: 'IDC', message: 'Endpoint activo.'});
}

function tokensEqual_(provided, expected) {
  if (typeof provided !== 'string' || typeof expected !== 'string' ||
      provided.length === 0 || expected.length === 0) {
    return false;
  }
  var difference = provided.length === expected.length ? 0 : 1;
  var length = Math.max(provided.length, expected.length);
  for (var index = 0; index < length; index++) {
    var left = index < provided.length ? provided.charCodeAt(index) : 0;
    var right = index < expected.length ? expected.charCodeAt(index) : 0;
    difference |= left ^ right;
  }
  return difference === 0;
}

function validatePayload_(payload) {
  if (payload.action !== 'upsert_records') throw new Error('Acción no soportada.');
  if (!payload.request_id) throw new Error('Falta request_id.');
  if (!payload.jornada_id) throw new Error('Falta jornada_id.');
  if (!Array.isArray(payload.records) || !payload.records.length) throw new Error('records está vacío.');
}

function validateRecord_(record, jornadaId) {
  if (!record.id || !record.dedupe_key || !record.filename) {
    throw new Error('Cada registro requiere id, dedupe_key y filename.');
  }
  if (String(record.jornada_id || '') !== String(jornadaId)) {
    throw new Error('El registro ' + record.id + ' pertenece a otra jornada.');
  }
}

function recordRow_(record, headers) {
  var values = {
    'Nombre': record.nombre || '',
    'apellidoPaterno': record.paterno || '',
    'Apellido Materno': record.materno || '',
    'CURP': record.curp || '',
    'Clave de elector': record.clave_elector || '',
    'Numero Telefónico': record.numero_telefonico || '',
    'calle': record.calle || '',
    'numero de domicilio': record.numero_domicilio || '',
    'Colonia': record.colonia || '',
    'CP': record.cp || '',
    'Sección': record.seccion || '',
    'Municipio': record.municipio || '',
    'Referente': record.referente || '',
    'ID de ficha': record.identification_code || record.id || ''
  };
  return headers.map(function(header) {
    return Object.prototype.hasOwnProperty.call(values, header) ? values[header] : '';
  });
}

function ensureHeaders_(sheet, headers) {
  if (sheet.getLastRow() === 0) {
    sheet.getRange(1, 1, 1, headers.length).setValues([headers]);
    return headers.slice();
  }
  var lastColumn = Math.max(sheet.getLastColumn(), 1);
  var existing = sheet.getRange(1, 1, 1, lastColumn).getValues()[0];
  headers.forEach(function(header) {
    if (existing.indexOf(header) === -1) {
      lastColumn++;
      sheet.getRange(1, lastColumn).setValue(header);
      existing.push(header);
    }
  });
  return existing;
}

function existingDedupeKeys_(sheet) {
  var result = new Set();
  var lastRow = sheet.getLastRow();
  if (lastRow < 2) return result;
  sheet.getRange(2, 1, lastRow - 1, 1).getValues().forEach(function(row) {
    if (row[0]) result.add(String(row[0]));
  });
  return result;
}

function existingRecordIds_(sheet, idColumn) {
  var result = new Set();
  var lastRow = sheet.getLastRow();
  if (idColumn < 1 || lastRow < 2) return result;
  sheet.getRange(2, idColumn, lastRow - 1, 1).getValues().forEach(function(row) {
    if (row[0]) result.add(String(row[0]));
  });
  return result;
}

function json_(value) {
  return ContentService.createTextOutput(JSON.stringify(value))
    .setMimeType(ContentService.MimeType.JSON);
}
