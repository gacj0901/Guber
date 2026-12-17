import hashlib
import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

from PIL import Image, PngImagePlugin

SCRIPT = Path(__file__).with_name("prepare_idc_yolox_coco.py")


class PrepareIdcYoloxCocoTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name)
        self.source = self.root / "source"
        self.source.mkdir()
        self.output = self.root / "dataset"
        self.labels_path = self.root / "labels.json"

    def tearDown(self):
        self.temp.cleanup()

    def image(self, name, size=(120, 80), color=(200, 180, 160), orientation=None):
        image = Image.new("RGB", size, color)
        kwargs = {}
        if orientation is not None:
            exif = Image.Exif()
            exif[274] = orientation
            kwargs["exif"] = exif
        image.save(self.source / name, **kwargs)

    def key(self, name):
        return hashlib.sha256((self.source / name).read_bytes()).hexdigest()

    def run_prepare(self, labels, val_count=0, test_count=0):
        keyed_labels = {self.key(name): entry for name, entry in labels.items()}
        self.labels_path.write_text(json.dumps(keyed_labels), encoding="utf-8")
        return subprocess.run(
            [
                sys.executable,
                str(SCRIPT),
                "--images",
                str(self.source),
                "--labels",
                str(self.labels_path),
                "--output",
                str(self.output),
                "--val-count",
                str(val_count),
                "--test-count",
                str(test_count),
            ],
            capture_output=True,
            text=True,
        )

    def read_manifest(self):
        return json.loads(
            (self.output / "dataset_manifest.json").read_text(encoding="utf-8")
        )

    def test_exif_orientation_is_baked_before_export(self):
        self.image("rotated.jpg", size=(80, 120), orientation=6)
        labels = {
            "rotated.jpg": {
                "width": 120,
                "height": 80,
                "boxes": [[12, 8, 108, 72]],
            }
        }
        result = self.run_prepare(labels)
        self.assertEqual(result.returncode, 0, result.stderr)
        coco = json.loads(
            (self.output / "annotations" / "instances_train2017.json").read_text(
                encoding="utf-8"
            )
        )
        self.assertEqual(
            (coco["images"][0]["width"], coco["images"][0]["height"]), (120, 80)
        )
        self.assertEqual(coco["annotations"][0]["bbox"], [12.0, 8.0, 96.0, 64.0])
        with Image.open(
            self.output / "train2017" / coco["images"][0]["file_name"]
        ) as exported:
            self.assertEqual(exported.size, (120, 80))

    def test_invalid_boxes_fail_before_writing_a_dataset(self):
        self.image("invalid.jpg")
        labels = {
            "invalid.jpg": {
                "width": 120,
                "height": 80,
                "boxes": [[10, 10, 10, 30], [0, 0, 500, 40]],
            }
        }
        result = self.run_prepare(labels)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn(self.key("invalid.jpg")[:12], result.stderr)
        self.assertFalse(self.output.exists())

    def test_exact_pixel_duplicates_are_excluded_and_audited(self):
        self.image("first.jpg", color=(10, 20, 30))
        self.image("copy.jpg", color=(10, 20, 30), orientation=1)
        box = [10, 8, 110, 72]
        labels = {
            "first.jpg": {"width": 120, "height": 80, "boxes": [box]},
            "copy.jpg": {"width": 120, "height": 80, "boxes": [box]},
        }
        result = self.run_prepare(labels)
        self.assertEqual(result.returncode, 0, result.stderr)
        manifest = self.read_manifest()
        self.assertEqual(manifest["counts"]["unique_images"], 1)
        self.assertEqual(manifest["counts"]["duplicates_excluded"], 1)
        self.assertEqual(
            manifest["duplicates"][0]["duplicate_sha256"], self.key("copy.jpg")
        )
        self.assertEqual(
            manifest["duplicates"][0]["kept_sha256"], self.key("first.jpg")
        )

    def test_duplicate_pixels_with_conflicting_boxes_fail_before_export(self):
        self.image("first.jpg", color=(10, 20, 30))
        self.image("copy.jpg", color=(10, 20, 30), orientation=1)
        labels = {
            "first.jpg": {
                "width": 120,
                "height": 80,
                "boxes": [[10, 8, 110, 72]],
            },
            "copy.jpg": {
                "width": 120,
                "height": 80,
                "boxes": [[20, 16, 100, 64]],
            },
        }
        result = self.run_prepare(labels)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Conflicting annotations", result.stderr)
        self.assertFalse(self.output.exists())

    def test_grouped_holdout_cannot_leave_training_empty(self):
        labels = {}
        for index in range(2):
            name = f"image_{index}.jpg"
            self.image(name, color=(index * 60 + 20, 40, 80))
            labels[name] = {
                "width": 120,
                "height": 80,
                "boxes": [[10, 8, 110, 72]],
                "group": "same-document",
            }
        result = self.run_prepare(labels, val_count=1)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("leave at least one training image", result.stderr)
        self.assertFalse(self.output.exists())

    def test_duplicate_linked_groups_are_unified_transitively(self):
        labels = {}
        keys = []
        previous_key = ""
        specifications = [
            ((255, 0, 0), "group-a"),
            ((0, 255, 0), "group-b"),
            ((255, 0, 0), "group-b"),
            ((0, 255, 0), "group-a"),
            ((0, 0, 255), "train-c"),
            ((255, 255, 0), "train-d"),
        ]
        for index, (color, group) in enumerate(specifications):
            for nonce in range(1000):
                candidate = self.root / "candidate.png"
                metadata = PngImagePlugin.PngInfo()
                metadata.add_text("nonce", f"{index}-{nonce}")
                Image.new("RGB", (120, 80), color).save(candidate, pnginfo=metadata)
                key = hashlib.sha256(candidate.read_bytes()).hexdigest()
                if key > previous_key:
                    name = f"image_{index}.png"
                    candidate.replace(self.source / name)
                    labels[name] = {
                        "width": 120,
                        "height": 80,
                        "boxes": [[10, 8, 110, 72]],
                        "group": group,
                    }
                    keys.append(key)
                    previous_key = key
                    break
            else:
                self.fail("Could not construct deterministic hash ordering")

        result = self.run_prepare(labels, val_count=1)
        self.assertEqual(result.returncode, 0, result.stderr)
        manifest = json.loads((self.output / "dataset_manifest.json").read_text())
        assignments = {row["sha256"]: row for row in manifest["assignments"]}
        self.assertEqual(assignments[keys[0]]["group"], assignments[keys[1]]["group"])
        self.assertEqual(assignments[keys[0]]["split"], assignments[keys[1]]["split"])

    def test_related_documents_never_cross_splits(self):
        labels = {}
        for index in range(5):
            name = f"image_{index}.jpg"
            self.image(name, color=(20 + index * 20, 30, 40))
            labels[name] = {
                "width": 120,
                "height": 80,
                "boxes": [[10, 8, 110, 72]],
            }
        labels["image_0.jpg"]["group"] = "same-document"
        labels["image_4.jpg"]["group"] = "same-document"
        result = self.run_prepare(labels, val_count=1)
        self.assertEqual(result.returncode, 0, result.stderr)
        assignments = self.read_manifest()["assignments"]
        splits = {
            row["split"] for row in assignments if row["group"] == "same-document"
        }
        self.assertEqual(len(splits), 1)

    def test_independent_test_split_has_no_image_or_group_leakage(self):
        labels = {}
        for index in range(6):
            name = f"image_{index}.jpg"
            self.image(name, color=(20 + index * 30, 30 + index * 20, 40))
            labels[name] = {
                "width": 120,
                "height": 80,
                "boxes": [[10, 8, 110, 72]],
                "group": f"document-{index // 2}",
            }
        result = self.run_prepare(labels, val_count=1, test_count=1)
        self.assertEqual(result.returncode, 0, result.stderr)
        manifest = self.read_manifest()
        self.assertFalse(manifest["val_mirrors_train"])
        self.assertEqual(manifest["counts"]["test_images"], 2)
        split_hashes = {}
        split_groups = {}
        for row in manifest["assignments"]:
            split_hashes.setdefault(row["split"], set()).add(row["sha256"])
            split_groups.setdefault(row["split"], set()).add(row["group"])
        self.assertEqual(set(split_hashes), {"train", "val", "test"})
        for left, right in (("train", "val"), ("train", "test"), ("val", "test")):
            self.assertTrue(split_hashes[left].isdisjoint(split_hashes[right]))
            self.assertTrue(split_groups[left].isdisjoint(split_groups[right]))


if __name__ == "__main__":
    unittest.main()
