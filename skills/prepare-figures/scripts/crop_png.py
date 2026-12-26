#!/usr/bin/env python3
# /// script
# requires-python = ">=3.10"
# dependencies = ["Pillow>=11"]
# ///

import argparse
from pathlib import Path
from tempfile import NamedTemporaryFile

from PIL import Image, ImageOps


def main():
    parser = argparse.ArgumentParser(description="Crop a raster image into a new PNG.")
    parser.add_argument("source", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("bounds", nargs=4, type=int, metavar="BOUND")
    args = parser.parse_args()

    if args.output.suffix.lower() != ".png":
        parser.error("output must end in .png")
    if args.output.exists():
        parser.error(f"output already exists: {args.output}")

    try:
        with Image.open(args.source) as source:
            if getattr(source, "n_frames", 1) != 1:
                parser.error("select and export a single frame before cropping")
            image = ImageOps.exif_transpose(source)
            left, top, right, bottom = args.bounds
            if not (0 <= left < right <= image.width and 0 <= top < bottom <= image.height):
                parser.error(f"crop must fit within the oriented {image.width} × {image.height} image")
            crop = image.crop((left, top, right, bottom))
            if crop.mode not in {"1", "L", "LA", "P", "RGB", "RGBA", "I;16"}:
                crop = crop.convert("RGB")

            with NamedTemporaryFile(dir=args.output.parent, suffix=".png") as temporary:
                crop.save(temporary.name, format="PNG")
                with Image.open(temporary.name) as written:
                    written.verify()
                args.output.hardlink_to(temporary.name)
    except (OSError, ValueError) as error:
        parser.exit(1, f"{error}\n")

    print(f"{args.output} ({crop.width} × {crop.height})")


if __name__ == "__main__":
    main()
