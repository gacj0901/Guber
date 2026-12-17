import tempfile
import unittest
from pathlib import Path

from PIL import Image

from idc_yolo_local_labeler import read_image


class LocalLabelerTests(unittest.TestCase):
    def test_read_image_bakes_exif_orientation(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "rotated.jpg"
            image = Image.new("RGB", (80, 120), (20, 30, 40))
            exif = Image.Exif()
            exif[274] = 6
            image.save(path, exif=exif)
            oriented = read_image(path)
            self.assertEqual(oriented.size, (120, 80))


if __name__ == "__main__":
    unittest.main()
