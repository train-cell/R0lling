#!/usr/bin/env python3
"""P12-T1 fixture generator — bounded, one-shot.

Creates (in fixtures/):
  - normal.jpg        : small valid JPEG (happy-path upload)
  - bomb_30mp.png     : 6000x5000 = 30 MP solid PNG (~tens of KB on disk).
                        > MAX_IMAGE_PIXELS (25M) but < 2x (50M) -> Pillow
                        DecompressionBombWarning + full decode (~90MB RAM).
  - bomb_56mp.png     : 8000x7000 = 56 MP > 2x cap (50M) ->
                        DecompressionBombError expected.
  - notanimage.bin    : random bytes (invalid image payload)

R14: local fixtures only. Memory bounded: peak allocation ~170MB during
generation of bomb_56mp (mode "L" grayscale), released after save.
"""
from __future__ import annotations

import os
import sys
from pathlib import Path

from PIL import Image

FIX = Path(__file__).resolve().parent / "fixtures"
FIX.mkdir(parents=True, exist_ok=True)


def main() -> int:
    # normal small JPEG
    Image.new("RGB", (64, 64), (200, 30, 30)).save(FIX / "normal.jpg", format="JPEG", quality=80)

    # 30 MP bomb (warning zone: >25M, <=50M)
    img = Image.new("L", (6000, 5000), 128)
    img.save(FIX / "bomb_30mp.png", format="PNG", compress_level=9)
    del img

    # 56 MP bomb (error zone: >2x25M=50M)
    img = Image.new("L", (8000, 7000), 64)
    img.save(FIX / "bomb_56mp.png", format="PNG", compress_level=9)
    del img

    # invalid image payload
    (FIX / "notanimage.bin").write_bytes(os.urandom(4096))

    for p in sorted(FIX.iterdir()):
        print(f"{p.name}: {p.stat().st_size} bytes")
    return 0


if __name__ == "__main__":
    sys.exit(main())