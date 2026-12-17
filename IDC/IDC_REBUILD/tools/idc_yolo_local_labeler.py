"""Local-only bounding-box annotation UI for private IDC images."""

from __future__ import annotations

import argparse
import hashlib
import io
import json
import os
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import urlparse

import numpy as np
from PIL import Image, ImageOps

HTML = Path(__file__).with_name("idc_yolo_local_labeler.html")
EXTENSIONS = {".jpg", ".jpeg", ".png", ".webp"}


def digest(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()


def read_image(path: Path):
    with Image.open(path) as image:
        return ImageOps.exif_transpose(image).convert("RGB")


def marked_box(path: Path):
    image = np.asarray(read_image(path))
    r, g, b = image[:, :, 0], image[:, :, 1], image[:, :, 2]
    ys, xs = np.where((r > 170) & (g < 90) & (b < 90))
    # User-drawn red outlines occupy hundreds of thousands of pixels;
    # small red seals/security marks are not annotation hints.
    if len(xs) < 100_000:
        return None
    return [int(xs.min()), int(ys.min()), int(xs.max()) + 1, int(ys.max()) + 1]


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--images", required=True, type=Path)
    parser.add_argument("--pdfs", type=Path)
    parser.add_argument("--output", required=True, type=Path)
    parser.add_argument("--port", type=int, default=8765)
    args = parser.parse_args()
    paths = sorted(
        p
        for p in args.images.iterdir()
        if p.is_file() and p.suffix.lower() in EXTENSIONS
    )
    if args.pdfs:
        try:
            import fitz
        except ImportError as error:
            raise SystemExit(
                "PDF rendering needs PyMuPDF; image-only labeling works without it"
            ) from error
        rendered_dir = args.output.parent / "rendered_pdf_pages"
        rendered_dir.mkdir(parents=True, exist_ok=True)
        for document_index, pdf_path in enumerate(sorted(args.pdfs.glob("*.pdf")), 1):
            document = fitz.open(pdf_path)
            for page_index, page in enumerate(document, 1):
                pixmap = page.get_pixmap(matrix=fitz.Matrix(1.5, 1.5), alpha=False)
                page_path = (
                    rendered_dir / f"document_{document_index:02}_{page_index:02}.png"
                )
                pixmap.save(page_path)
                paths.append(page_path)
            document.close()
    if not paths:
        raise SystemExit("No supported image files found")
    files = {digest(p): p for p in paths}
    args.output.parent.mkdir(parents=True, exist_ok=True)
    if not args.output.exists():
        initial = {}
        for key, path in files.items():
            box = marked_box(path)
            if box:
                img = read_image(path)
                initial[key] = {
                    "width": img.width,
                    "height": img.height,
                    "boxes": [box],
                }
        args.output.write_text(json.dumps(initial, indent=2), encoding="utf-8")

    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *_args):
            pass

        def send_bytes(self, data, mime):
            self.send_response(200)
            self.send_header("Content-Type", mime)
            self.send_header("Content-Length", str(len(data)))
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            self.wfile.write(data)

        def do_GET(self):
            route = urlparse(self.path).path
            if route == "/":
                return self.send_bytes(HTML.read_bytes(), "text/html; charset=utf-8")
            if route == "/api/images":
                rows = []
                for n, (key, path) in enumerate(files.items(), 1):
                    img = read_image(path)
                    rows.append(
                        {
                            "id": key,
                            "label": f"Foto {n}",
                            "width": img.width,
                            "height": img.height,
                        }
                    )
                return self.send_bytes(json.dumps(rows).encode(), "application/json")
            if route == "/api/labels":
                return self.send_bytes(args.output.read_bytes(), "application/json")
            if route.startswith("/image/"):
                path = files.get(route.rsplit("/", 1)[-1])
                if path:
                    buffer = io.BytesIO()
                    read_image(path).save(
                        buffer, format="JPEG", quality=95, subsampling=0
                    )
                    return self.send_bytes(buffer.getvalue(), "image/jpeg")
            self.send_error(404)

        def do_POST(self):
            if urlparse(self.path).path != "/api/labels":
                return self.send_error(404)
            length = int(self.headers.get("Content-Length", "0"))
            data = json.loads(self.rfile.read(length))
            if not isinstance(data, dict) or any(key not in files for key in data):
                return self.send_error(400)
            for item in data.values():
                if item is not None and (
                    not isinstance(item, dict)
                    or not isinstance(item.get("boxes"), list)
                    or any(
                        not isinstance(box, list)
                        or len(box) != 4
                        or any(type(v) is not int for v in box)
                        for box in item["boxes"]
                    )
                ):
                    return self.send_error(400)
            temp = args.output.with_suffix(args.output.suffix + ".tmp")
            temp.write_text(json.dumps(data, indent=2), encoding="utf-8")
            os.replace(temp, args.output)
            self.send_bytes(b"saved", "text/plain")

    server = ThreadingHTTPServer(("127.0.0.1", args.port), Handler)
    print(f"Local-only labeler: http://127.0.0.1:{args.port}/", flush=True)
    print(
        f"Photos: {len(paths)}; labels saved outside the repo: {args.output}",
        flush=True,
    )
    server.serve_forever()


if __name__ == "__main__":
    main()
