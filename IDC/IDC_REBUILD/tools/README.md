# Herramientas locales para el detector IDC

Estas herramientas preparan un detector de una sola clase (`credential`). Las imágenes, los PDF y las etiquetas contienen datos personales: deben permanecer fuera del repositorio y de GitHub Actions.

## Requisitos

Ejecutar los comandos desde `IDC/IDC_REBUILD` con Python 3.12:

```bash
python -m pip install Pillow NumPy
```

`PyMuPDF` solo es necesario para etiquetar PDF directamente:

```bash
python -m pip install PyMuPDF
```

## Etiquetado local

```bash
python tools/idc_yolo_local_labeler.py \
  --images "C:/ruta/privada/imagenes" \
  --output "C:/ruta/privada/labels.json"
```

Agregar `--pdfs "C:/ruta/privada/pdfs"` si hace falta renderizar documentos. Abrir únicamente la URL local que imprime el comando. Cada rectángulo usa coordenadas absolutas `x1, y1, x2, y2` sobre la imagen ya orientada por EXIF; la orientación se aplica igual en la vista y en la exportación.

El servidor escucha solo en `127.0.0.1`. El guardado reemplaza el JSON de forma atómica, pero conviene conservar una copia privada de respaldo.

## Preparación del dataset

```bash
python tools/prepare_idc_yolox_coco.py \
  --images "C:/ruta/privada/imagenes" \
  --labels "C:/ruta/privada/labels.json" \
  --output "C:/ruta/privada/dataset_v1" \
  --val-count 4 \
  --test-count 4
```

- Todas las imágenes deben tener una entrada en las etiquetas, aunque `boxes` esté vacío.
- El directorio de salida no debe existir; así se evita mezclar ejecuciones.
- Se corrige EXIF antes de exportar a JPEG y se validan dimensiones y cajas antes de escribir el dataset.
- Los duplicados exactos por píxeles decodificados se excluyen y quedan auditados. Si sus cajas difieren, la preparación falla.
- `val-count` y `test-count` son objetivos aproximados: la división se realiza por grupos completos, no por imágenes individuales.
- Para imágenes relacionadas, usar el mismo identificador seudónimo `group` en su entrada JSON. No usar nombres ni otros datos personales como identificador. Sin `group`, cada imagen forma su propio grupo.
- `--val-count 0` duplica entrenamiento en validación solo para satisfacer el cargador de YOLOX. En ese caso las métricas de validación son **dentro de muestra** y `dataset_manifest.json` lo declara con `val_mirrors_train: true`.
- Para una evaluación final independiente, reservar `--test-count` desde el inicio y no usar ese subconjunto para seleccionar modelo, umbral ni hiperparámetros.

La salida contiene COCO (`annotations/`), YOLO (`labels/`), imágenes por partición, referencias con cajas y `dataset_manifest.json`. El manifiesto registra conteos, hashes, grupos, asignaciones y duplicados; no incluye los nombres originales de los archivos.

## Pruebas

```bash
python -m unittest discover -s tools -p "test_*.py" -v
```

Las pruebas usan imágenes sintéticas temporales; no necesitan documentos reales.
