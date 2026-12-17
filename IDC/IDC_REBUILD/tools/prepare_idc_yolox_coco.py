"""Build a private, auditable COCO/YOLO dataset from local bbox labels."""

from __future__ import annotations

import argparse
import hashlib
import json
import math
import random
from collections import defaultdict
from pathlib import Path

from PIL import Image, ImageDraw, ImageOps

EXTENSIONS = {".jpg", ".jpeg", ".png", ".webp"}


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def read_oriented(path: Path) -> Image.Image:
    with Image.open(path) as source:
        return ImageOps.exif_transpose(source).convert("RGB")


def pixel_sha256(image: Image.Image) -> str:
    digest = hashlib.sha256(f"{image.width}x{image.height}:{image.mode}:".encode())
    digest.update(image.tobytes())
    return digest.hexdigest()


def validated_boxes(entry: dict, key: str) -> list[list[float]]:
    width, height = entry.get("width"), entry.get("height")
    if type(width) is not int or type(height) is not int or width <= 0 or height <= 0:
        raise SystemExit(f"Invalid dimensions for image key {key[:12]}")
    boxes = entry.get("boxes", [entry["bbox"]] if "bbox" in entry else [])
    if not isinstance(boxes, list):
        raise SystemExit(f"Invalid boxes for image key {key[:12]}")
    validated = []
    for box in boxes:
        if not isinstance(box, (list, tuple)) or len(box) != 4:
            raise SystemExit(f"Invalid box in image key {key[:12]}")
        if any(
            isinstance(value, bool)
            or not isinstance(value, (int, float))
            or not math.isfinite(value)
            for value in box
        ):
            raise SystemExit(f"Invalid box in image key {key[:12]}")
        x1, y1, x2, y2 = (float(value) for value in box)
        if not (0 <= x1 < x2 <= width and 0 <= y1 < y2 <= height):
            raise SystemExit(f"Invalid box in image key {key[:12]}")
        validated.append([x1, y1, x2, y2])
    return validated


def select_groups(groups: dict[str, list[dict]], target: int, seed: int) -> set[str]:
    """Select whole groups while approaching the requested image count."""
    if target == 0:
        return set()
    ordered = sorted(groups)
    random.Random(seed).shuffle(ordered)
    selected: set[str] = set()
    count = 0
    for group in ordered:
        size = len(groups[group])
        new_count = count + size
        if not selected or abs(new_count - target) < abs(count - target):
            selected.add(group)
            count = new_count
        if count >= target:
            break
    return selected


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument(
        "--images",
        type=Path,
        action="append",
        required=True,
        help="Image folder; may be supplied more than once",
    )
    parser.add_argument("--rendered-pdfs", type=Path)
    parser.add_argument(
        "--labels",
        type=Path,
        action="append",
        required=True,
        help="Reviewed label JSON; may be supplied more than once",
    )
    parser.add_argument(
        "--merged-labels-output",
        type=Path,
        help="Optional path for the merged, hash-keyed annotations",
    )
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--val-count", type=int, default=4)
    parser.add_argument("--test-count", type=int, default=0)
    args = parser.parse_args()
    if args.val_count < 0 or args.test_count < 0:
        raise SystemExit("Validation and test counts must be non-negative")
    if args.output.exists():
        raise SystemExit(
            "Output directory must not exist; choose a new dataset directory"
        )

    candidates = []
    for image_dir in args.images:
        candidates.extend(
            sorted(
                p
                for p in image_dir.iterdir()
                if p.is_file() and p.suffix.lower() in EXTENSIONS
            )
        )
    if args.rendered_pdfs:
        candidates.extend(sorted(args.rendered_pdfs.glob("*.png")))
    unique_sources = {}
    for source in candidates:
        unique_sources.setdefault(sha256(source), source)
    sources = sorted(unique_sources.values())
    keyed = {sha256(path): path for path in sources}

    labels = {}
    for label_path in args.labels:
        document = json.loads(label_path.read_text(encoding="utf-8"))
        if not isinstance(document, dict):
            raise SystemExit(f"Labels must be a JSON object: {label_path}")
        for image_hash, entry in document.items():
            if image_hash in labels and labels[image_hash] != entry:
                raise SystemExit(
                    f"Conflicting annotations for image hash {image_hash[:12]}"
                )
            labels[image_hash] = entry
    if set(labels) != set(keyed):
        raise SystemExit(
            f"Every image must be labeled: images={len(keyed)} labels={len(labels)}"
        )

    # Decode, orient and validate everything before creating an output directory.
    records = []
    duplicates = []
    pixel_owners = {}
    group_parents = {}

    def canonical_group(group: str) -> str:
        parent = group_parents.get(group, group)
        if parent == group:
            return group
        root = canonical_group(parent)
        group_parents[group] = root
        return root

    def merge_groups(first: str, second: str) -> None:
        first_root = canonical_group(first)
        second_root = canonical_group(second)
        if first_root != second_root:
            group_parents[second_root] = first_root

    for key, source in sorted(keyed.items()):
        entry = labels[key]
        if not isinstance(entry, dict):
            raise SystemExit(f"Invalid annotation for image key {key[:12]}")
        boxes = validated_boxes(entry, key)
        with Image.open(source) as opened:
            oriented = ImageOps.exif_transpose(opened).convert("RGB")
            if oriented.size != (entry.get("width"), entry.get("height")):
                raise SystemExit(
                    f"Oriented dimensions do not match labels for image key {key[:12]}: "
                    f"image={oriented.width}x{oriented.height} labels={entry.get('width')}x{entry.get('height')}"
                )
            pixels = pixel_sha256(oriented)
        group = str(entry.get("group") or key)
        record = {
            "sha256": key,
            "source": source,
            "pixel_sha256": pixels,
            "width": oriented.width,
            "height": oriented.height,
            "boxes": boxes,
            "group": group,
        }
        if pixels in pixel_owners:
            kept = pixel_owners[pixels]
            if sorted(boxes) != sorted(kept["boxes"]):
                raise SystemExit(
                    f"Conflicting annotations for pixel-identical sources: {key} and {kept['sha256']}"
                )
            duplicates.append(
                {
                    "duplicate_sha256": key,
                    "kept_sha256": kept["sha256"],
                    "pixel_sha256": pixels,
                }
            )
            if group != kept["group"]:
                merge_groups(group, kept["group"])
        else:
            pixel_owners[pixels] = record
            records.append(record)

    for record in records:
        record["group"] = canonical_group(record["group"])
    unique_count = len(records)
    if args.val_count + args.test_count >= unique_count and unique_count > 1:
        raise SystemExit(
            "Validation plus test count must leave at least one unique training image"
        )
    if unique_count == 0:
        raise SystemExit("No unique labeled images remain")

    groups = defaultdict(list)
    for record in records:
        groups[record["group"]].append(record)
    test_groups = select_groups(groups, args.test_count, 20261013)
    remaining = {
        group: rows for group, rows in groups.items() if group not in test_groups
    }
    val_groups = select_groups(remaining, args.val_count, 20261012)
    train_paths = [
        record
        for group, rows in groups.items()
        if group not in test_groups and group not in val_groups
        for record in rows
    ]
    val_paths = [
        record
        for group, rows in groups.items()
        if group in val_groups
        for record in rows
    ]
    test_paths = [
        record
        for group, rows in groups.items()
        if group in test_groups
        for record in rows
    ]
    val_mirrors_train = args.val_count == 0
    if val_mirrors_train:
        val_paths = list(train_paths)
    if not train_paths:
        raise SystemExit(
            "Validation/test group selection must leave at least one training image; "
            "reduce the holdout counts or provide another document group"
        )

    if args.merged_labels_output:
        args.merged_labels_output.parent.mkdir(parents=True, exist_ok=True)
        args.merged_labels_output.write_text(
            json.dumps(labels, indent=2), encoding="utf-8"
        )

    args.output.mkdir(parents=True)
    assignments = []

    def write_split(
        name: str, split_records: list[dict], mirrored: bool = False
    ) -> int:
        image_dir = args.output / f"{name}2017"
        image_dir.mkdir(parents=True, exist_ok=True)
        yolo_dir = args.output / "labels" / f"{name}2017"
        yolo_dir.mkdir(parents=True, exist_ok=True)
        reference_dir = args.output / "references" / f"{name}2017"
        reference_dir.mkdir(parents=True, exist_ok=True)
        coco_images, annotations = [], []
        annotation_id = 1
        for image_id, record in enumerate(split_records, start=1):
            key = record["sha256"]
            image_name = f"{image_id:06d}.jpg"
            oriented = read_oriented(record["source"])
            oriented.save(image_dir / image_name, quality=95, subsampling=0)
            coco_images.append(
                {
                    "id": image_id,
                    "file_name": image_name,
                    "width": record["width"],
                    "height": record["height"],
                    "source_sha256": key,
                }
            )
            assignments.append(
                {
                    "sha256": key,
                    "split": name,
                    "group": record["group"],
                    "file_name": image_name,
                    "mirrored_from_train": mirrored,
                }
            )
            yolo_lines = []
            for x1, y1, x2, y2 in record["boxes"]:
                box_width, box_height = x2 - x1, y2 - y1
                center_x, center_y = x1 + box_width / 2, y1 + box_height / 2
                yolo_lines.append(
                    f"0 {center_x / record['width']:.8f} {center_y / record['height']:.8f} "
                    f"{box_width / record['width']:.8f} {box_height / record['height']:.8f}"
                )
                annotations.append(
                    {
                        "id": annotation_id,
                        "image_id": image_id,
                        "category_id": 1,
                        "bbox": [x1, y1, box_width, box_height],
                        "area": box_width * box_height,
                        "iscrowd": 0,
                    }
                )
                annotation_id += 1
            (yolo_dir / f"{image_id:06d}.txt").write_text(
                "\n".join(yolo_lines) + ("\n" if yolo_lines else ""), encoding="utf-8"
            )
            draw = ImageDraw.Draw(oriented)
            for box_index, (x1, y1, x2, y2) in enumerate(record["boxes"], start=1):
                draw.rectangle(
                    (x1, y1, x2 - 1, y2 - 1),
                    outline="#ff2525",
                    width=max(2, min(oriented.size) // 250),
                )
                draw.text(
                    (x1 + 4, y1 + 4),
                    f"credencial {box_index}",
                    fill="#ff2525",
                    stroke_width=2,
                    stroke_fill="white",
                )
            oriented.save(reference_dir / f"{image_id:06d}.jpg", quality=92)
        document = {
            "info": {"description": "Private local credential-card detector"},
            "licenses": [],
            "images": coco_images,
            "annotations": annotations,
            "categories": [{"id": 1, "name": "credential"}],
        }
        annotation_dir = args.output / "annotations"
        annotation_dir.mkdir(parents=True, exist_ok=True)
        (annotation_dir / f"instances_{name}2017.json").write_text(
            json.dumps(document), encoding="utf-8"
        )
        return len(annotations)

    train_boxes = write_split("train", train_paths)
    val_boxes = write_split("val", val_paths, mirrored=val_mirrors_train)
    test_boxes = write_split("test", test_paths) if args.test_count else 0
    manifest = {
        "schema_version": 1,
        "counts": {
            "source_images": len(keyed),
            "unique_images": unique_count,
            "duplicates_excluded": len(duplicates),
            "train_images": len(train_paths),
            "train_boxes": train_boxes,
            "val_images": len(val_paths),
            "val_boxes": val_boxes,
            "test_images": len(test_paths),
            "test_boxes": test_boxes,
        },
        "val_mirrors_train": val_mirrors_train,
        "duplicates": duplicates,
        "assignments": assignments,
    }
    (args.output / "dataset_manifest.json").write_text(
        json.dumps(manifest, indent=2), encoding="utf-8"
    )
    print(f"Prepared {len(train_paths)} training images / {train_boxes} boxes")
    print(f"Prepared {len(val_paths)} validation images / {val_boxes} boxes")
    if args.test_count:
        print(f"Prepared {len(test_paths)} test images / {test_boxes} boxes")
    print(f"Excluded {len(duplicates)} exact decoded-pixel duplicates")
    if val_mirrors_train:
        print(
            "NOTE: val mirrors train; validation metrics are in-sample, not independent."
        )
    print("COCO and YOLO labels plus red-box reference images prepared.")
    print("Output names are numeric; source names and OCR text are omitted.")


if __name__ == "__main__":
    main()
