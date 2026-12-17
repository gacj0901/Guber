# Endpoint de envío IDC

1. Crea o abre el proyecto de Google Apps Script vinculado a la hoja destino.
2. Copia `Code.gs` en el proyecto.
3. En **Project Settings → Script properties**, configura:
   - `IDC_SHEET_ID`: ID de la hoja de cálculo destino.
   - `IDC_TOKEN`: token largo, aleatorio y privado compartido con la app.
   - `IDC_SHEET_NAME`: nombre de pestaña opcional; el receptor prefiere `Hoja 1`.
4. Ejecuta `doGet` una vez desde el editor y concede los permisos solicitados.
5. Despliega como **Web app**, ejecutando como tu cuenta y con acceso limitado a los operadores autorizados.
6. En **IDC → Configuración de envío**, introduce manualmente la URL `/exec` del nuevo despliegue y el mismo token. No copies la URL, el ID de la hoja ni el token reales a archivos del repositorio.

El receptor escribe en la pestaña principal, crea las columnas faltantes al final de la fila de encabezados y mantiene una pestaña técnica `IDC_DEDUPE`. Usa un bloqueo durante cada lote y conserva una marca de `request_id` para que los reintentos no inserten el mismo lote dos veces.

## Rotación y retiro de despliegues

1. Sustituye `IDC_TOKEN` por un valor nuevo en Script properties.
2. Crea una versión y un despliegue nuevo del Web App. Guardar el editor por sí solo no actualiza ninguna URL `/exec`.
3. Configura la app con la nueva URL y el token nuevo, y ejecuta las sondas de operación y autenticación.
4. Archiva todos los despliegues anteriores desde **Implementaciones → Gestionar implementaciones**.
5. Confirma que las URLs antiguas ya no aceptan envíos y que las sondas sin inserción no dejaron filas marcador ni en la hoja principal ni en `IDC_DEDUPE`.

Las URL de despliegue, los ID de hoja y los tokens son datos operativos: deben mantenerse fuera del código, las pruebas, la documentación y el historial de Git.
