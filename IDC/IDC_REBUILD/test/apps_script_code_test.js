const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const path = require('node:path');

const source = fs.readFileSync(
  path.join(__dirname, '..', 'apps_script', 'Code.gs'),
  'utf8',
);

function response(event) {
  return {
    body: '',
    setContent(value) {
      this.body = value;
      return this;
    },
    setMimeType() {
      return this;
    },
  };
}

function makeContext(properties = {}) {
  const state = {
    rows: [],
    writes: [],
    opens: [],
    dedupeRows: [],
    propertyReads: [],
    propertyWrites: [],
  };
  const propertyValues = { ...properties };

  function makeSheet(rows, target) {
    return {
      getLastRow: () => rows.length,
      getLastColumn: () => Math.max(rows[0]?.length || 0, 1),
      getRange(row, column, numRows = 1, numColumns = 1) {
        const read = () => Array.from({ length: numRows }, (_, rowOffset) =>
          Array.from({ length: numColumns }, (_, columnOffset) =>
            rows[row + rowOffset - 1]?.[column + columnOffset - 1] || '',
          ),
        );
        const write = (values) => {
          state.writes.push({ target, row, values });
          values.forEach((cells, rowOffset) => {
            while (rows.length < row + rowOffset) rows.push([]);
            const existing = rows[row + rowOffset - 1];
            cells.forEach((value, columnOffset) => {
              existing[column + columnOffset - 1] = value;
            });
          });
        };
        return {
          getValues: read,
          setValues: write,
          getValue: () => read()[0][0],
          setValue: (value) => write([[value]]),
        };
      },
    };
  }

  const mainSheet = makeSheet(state.rows, 'main');
  const dedupeSheet = makeSheet(state.dedupeRows, 'dedupe');
  const spreadsheet = {
    getSheetByName: (name) => {
      if (name === 'IDC_DEDUPE') return dedupeSheet;
      if (name === 'Hoja 1') return mainSheet;
      return null;
    },
    getSheets: () => [mainSheet],
    insertSheet: (name) => {
      assert.equal(name, 'IDC_DEDUPE');
      return dedupeSheet;
    },
  };
  const context = {
    ContentService: {
      MimeType: { JSON: 'JSON' },
      createTextOutput: (body) => {
        const output = response();
        output.body = body;
        return output;
      },
    },
    LockService: {
      getScriptLock: () => ({
        waitLock: () => {},
        releaseLock: () => {},
      }),
    },
    PropertiesService: {
      getScriptProperties: () => ({
        getProperty: (name) => {
          state.propertyReads.push(name);
          return propertyValues[name] ?? null;
        },
        setProperty: (name, value) => {
          state.propertyWrites.push(name);
          propertyValues[name] = value;
        },
      }),
    },
    SpreadsheetApp: {
      openById: (id) => {
        state.opens.push(id);
        return spreadsheet;
      },
    },
  };
  vm.createContext(context);
  vm.runInContext(source, context);
  return { context, state };
}

function validPayload() {
  return {
    action: 'upsert_records',
    token: 'unit-test-token',
    request_id: 'request-unit-test',
    jornada_id: 'JORNADA-TEST',
    operator: 'OPERADOR-TEST',
    records: [{
      id: 'record-unit-test-1',
      dedupe_key: 'dedupe-unit-test-1',
      filename: 'record-unit-test-1.json',
      jornada_id: 'JORNADA-TEST',
      nombre: 'PERSONA',
      paterno: 'PRUEBA',
      materno: 'ANONIMA',
      fecha_nacimiento: '01/01/1990',
      municipio_inegi: '00000',
      local_id: 'LOCAL-TEST-1',
    }],
  };
}

function post(context, payload) {
  const output = context.doPost({
    postData: { contents: JSON.stringify(payload) },
  });
  return JSON.parse(output.body);
}

const secureProperties = {
  IDC_SHEET_ID: 'sheet-id-for-unit-test',
  IDC_TOKEN: 'unit-test-token',
};

function assertNoDataAccess(state) {
  assert.deepEqual(state.opens, []);
  assert.deepEqual(state.writes, []);
  assert.deepEqual(state.propertyWrites, []);
  assert.equal(
    state.propertyReads.some((name) => name.startsWith('IDC_REQUEST_')),
    false,
    'No debe consultarse deduplicación antes de autenticar.',
  );
}

test('el código no contiene destino por defecto, URLs públicas ni tokens', () => {
  assert.doesNotMatch(source, /DEFAULT_SHEET_ID/);
  assert.doesNotMatch(source, /script\.google\.com\/macros\/s\/AKfycb/);
  assert.doesNotMatch(source, /IDC_TOKEN\s*=\s*['"][^'"]+['"]/);
});

test('sin IDC_SHEET_ID falla con error claro y sin abrir ni escribir', () => {
  const { context, state } = makeContext({ IDC_TOKEN: 'unit-test-token' });
  const result = post(context, validPayload());
  assert.equal(result.ok, false);
  assert.match(result.error, /IDC_SHEET_ID/);
  assertNoDataAccess(state);
});

test('token ausente no abre la hoja ni escribe datos o deduplicación', () => {
  const { context, state } = makeContext(secureProperties);
  const payload = validPayload();
  delete payload.token;
  const result = post(context, payload);
  assert.equal(result.ok, false);
  assertNoDataAccess(state);
});

test('token incorrecto no abre la hoja ni escribe datos o deduplicación', () => {
  const { context, state } = makeContext(secureProperties);
  const result = post(context, { ...validPayload(), token: 'wrong-token' });
  assert.equal(result.ok, false);
  assert.doesNotMatch(JSON.stringify(result), /unit-test-token|wrong-token/);
  assertNoDataAccess(state);
});

test('sin IDC_TOKEN configurado falla sin abrir ni escribir', () => {
  const { context, state } = makeContext({
    IDC_SHEET_ID: 'sheet-id-for-unit-test',
  });
  const result = post(context, validPayload());
  assert.equal(result.ok, false);
  assert.match(result.error, /IDC_TOKEN/);
  assertNoDataAccess(state);
});

test('token correcto inserta y repetir request_id no duplica', () => {
  const { context, state } = makeContext(secureProperties);
  const first = post(context, validPayload());
  assert.equal(first.ok, true);
  assert.equal(first.inserted, 1);
  assert.equal(state.rows.length, 2, 'encabezado + un registro');
  assert.equal(state.dedupeRows.length, 2, 'encabezado + una marca');

  const second = post(context, validPayload());
  assert.equal(second.ok, true);
  assert.equal(second.duplicate_request, true);
  assert.equal(second.inserted, 0);
  assert.equal(state.rows.length, 2);
  assert.equal(state.dedupeRows.length, 2);
  assert.deepEqual(state.opens, ['sheet-id-for-unit-test']);
});

test('la comparación no sale en el primer carácter diferente', () => {
  const { context } = makeContext(secureProperties);
  assert.equal(context.tokensEqual_('abc', 'abc'), true);
  assert.equal(context.tokensEqual_('abc', 'abd'), false);
  assert.equal(context.tokensEqual_('abc', 'abcd'), false);
  assert.equal(context.tokensEqual_('', 'abc'), false);
  assert.match(source, /charCodeAt/);
});
