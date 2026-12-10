#!/usr/bin/env python3
"""P6-T4 contrast measurement tool — stdlib-only PNG pixel sampling + WCAG ratios.

Substitution note (documented in the evidence README): Pillow/PIL is NOT installed on
this host (checked: system python3.9 + homebrew 3.11/3.12/3.15). Installing packages
into the host environment is out of task scope, so this tool implements the SAME
methodology with the stdlib only: decode 8-bit RGB/RGBA PNGs (zlib + scanline
unfiltering), sample pixel regions, compute WCAG 2.x relative luminance + contrast
ratios. Simulator screenshots are 8-bit PNGs, fully covered.

Usage:
    python3 png_contrast.py <image.png> region <x0> <y0> <x1> <y1>
        -> mean color + extreme-luminance pixels of the region
    python3 png_contrast.py <image.png> ratio <fg-hex> <bg-hex>
        -> WCAG contrast ratio of two hex colors (source-declared cross-check)
    python3 png_contrast.py <image.png> table
        -> run the pinned P6-T4 pair table (regions filled after visual inspection)
"""

from __future__ import annotations

import struct
import sys
import zlib


# ---------------------------------------------------------------- PNG decoding

def _paeth(a: int, b: int, c: int) -> int:
    p = a + b - c
    pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
    if pa <= pb and pa <= pc:
        return a
    if pb <= pc:
        return b
    return c


def load_png(path: str):
    """Decode an 8-bit non-interlaced RGB/RGBA PNG. Returns (w, h, channels, rows).

    rows: list of bytearrays, each w*channels bytes (raw RGB/RGBA per pixel).
    """
    with open(path, "rb") as fh:
        data = fh.read()
    if data[:8] != b"\x89PNG\r\n\x1a\n":
        raise ValueError("not a PNG file")
    pos = 8
    width = height = channels = None
    idat = bytearray()
    while pos < len(data):
        (length,) = struct.unpack(">I", data[pos:pos + 4])
        ctype = data[pos + 4:pos + 8]
        chunk = data[pos + 8:pos + 8 + length]
        pos += 12 + length
        if ctype == b"IHDR":
            width, height, bit_depth, color_type, _, _, interlace = struct.unpack(">IIBBBBB", chunk)
            if bit_depth != 8 or interlace != 0:
                raise ValueError(f"unsupported PNG (bit_depth={bit_depth}, interlace={interlace})")
            channels = {0: 1, 2: 3, 4: 2, 6: 4}[color_type]
        elif ctype == b"IDAT":
            idat += chunk
        elif ctype == b"IEND":
            break
    if width is None:
        raise ValueError("missing IHDR")
    raw = zlib.decompress(bytes(idat))
    stride = width * channels
    rows = []
    prev = bytearray(stride)
    pos = 0
    for _ in range(height):
        filter_type = raw[pos]
        pos += 1
        line = bytearray(raw[pos:pos + stride])
        pos += stride
        if filter_type == 1:  # Sub
            for i in range(channels, stride):
                line[i] = (line[i] + line[i - channels]) & 0xFF
        elif filter_type == 2:  # Up
            for i in range(stride):
                line[i] = (line[i] + prev[i]) & 0xFF
        elif filter_type == 3:  # Average
            for i in range(stride):
                left = line[i - channels] if i >= channels else 0
                line[i] = (line[i] + ((left + prev[i]) >> 1)) & 0xFF
        elif filter_type == 4:  # Paeth
            for i in range(stride):
                left = line[i - channels] if i >= channels else 0
                upleft = prev[i - channels] if i >= channels else 0
                line[i] = (line[i] + _paeth(left, prev[i], upleft)) & 0xFF
        elif filter_type != 0:
            raise ValueError(f"unknown PNG filter {filter_type}")
        rows.append(line)
        prev = line
    return width, height, channels, rows


class Image:
    def __init__(self, path: str):
        self.w, self.h, self.ch, self.rows = load_png(path)

    def pixel(self, x: int, y: int):
        row = self.rows[y]
        i = x * self.ch
        if self.ch >= 3:
            return row[i], row[i + 1], row[i + 2]
        v = row[i]
        return v, v, v

    def region(self, x0: int, y0: int, x1: int, y1: int):
        """Mean color + extreme-luminance pixels (lightest/darkest) of a region."""
        xs0, ys0 = max(0, x0), max(0, y0)
        xs1, ys1 = min(self.w, x1), min(self.h, y1)
        if xs0 >= xs1 or ys0 >= ys1:
            raise ValueError("empty region")
        sr = sg = sb = n = 0
        lightest = (None, -1.0)
        darkest = (None, 2.0)
        for y in range(ys0, ys1):
            for x in range(xs0, xs1):
                r, g, b = self.pixel(x, y)
                sr += r
                sg += g
                sb += b
                n += 1
                lum = rel_luminance((r, g, b))
                if lum > lightest[1]:
                    lightest = ((r, g, b), lum)
                if lum < darkest[1]:
                    darkest = ((r, g, b), lum)
        mean = (sr // n, sg // n, sb // n)
        return {
            "mean": mean,
            "lightest": lightest[0],
            "darkest": darkest[0],
            "lightest_lum": lightest[1],
            "darkest_lum": darkest[1],
            "pixels": n,
        }


# ---------------------------------------------------------------- WCAG math

def _to_linear(channel8: int) -> float:
    c = channel8 / 255.0
    if c <= 0.04045:
        return c / 12.92
    return ((c + 0.055) / 1.055) ** 2.4


def rel_luminance(rgb) -> float:
    r, g, b = (_to_linear(v) for v in rgb[:3])
    return 0.2126 * r + 0.7152 * g + 0.0722 * b


def contrast_ratio(fg, bg) -> float:
    lf, lb = rel_luminance(fg), rel_luminance(bg)
    if lf < lb:
        lf, lb = lb, lf
    return (lf + 0.05) / (lb + 0.05)


def hex_to_rgb(hex_str: str):
    h = hex_str.lstrip("#")
    if len(h) == 6:
        return tuple(int(h[i:i + 2], 16) for i in (0, 2, 4))
    if len(h) == 8:  # RRGGBBAA — alpha ignored for source-hex cross-check
        return tuple(int(h[i:i + 2], 16) for i in (0, 2, 4))
    raise ValueError(f"bad hex color: {hex_str}")


def composite(fg_rgb, alpha: float, bg_rgb) -> tuple:
    """sRGB alpha compositing (what SwiftUI renders for .opacity over a solid bg)."""
    return tuple(round(alpha * f + (1 - alpha) * b) for f, b in zip(fg_rgb, bg_rgb))


def classify(ratio: float, large_text: bool = False) -> str:
    threshold = 3.0 if large_text else 4.5
    return "PASS" if ratio >= threshold else "FAIL"


# ---------------------------------------------------------------- CLI

def main(argv) -> int:
    if len(argv) < 3:
        print(__doc__)
        return 2
    mode = argv[2]
    if mode in ("ratio", "composite"):
        # Pure-math modes: no image needed.
        if mode == "ratio":
            fg, bg = hex_to_rgb(argv[3]), hex_to_rgb(argv[4])
            large = len(argv) > 5 and argv[5] == "large"
            ratio = contrast_ratio(fg, bg)
            print(f"fg=#{''.join(f'{v:02X}' for v in fg)} bg=#{''.join(f'{v:02X}' for v in bg)} "
                  f"ratio={ratio:.2f}:1 {classify(ratio, large)} ({'large/3:1' if large else 'normal/4.5:1'})")
        else:
            fg, alpha, bg = hex_to_rgb(argv[3]), float(argv[4]), hex_to_rgb(argv[5])
            out = composite(fg, alpha, bg)
            print(f"composite #{''.join(f'{v:02X}' for v in fg)} @{alpha} over "
                  f"#{''.join(f'{v:02X}' for v in bg)} = #{out[0]:02X}{out[1]:02X}{out[2]:02X} {out}")
        return 0
    path = argv[1]
    img = Image(path)
    print(f"image: {path}  {img.w}x{img.h} channels={img.ch}")
    if mode == "region":
        x0, y0, x1, y1 = (int(v) for v in argv[3:7])
        info = img.region(x0, y0, x1, y1)
        print(f"region ({x0},{y0})-({x1},{y1}): pixels={info['pixels']}")
        print(f"  mean     = #{info['mean'][0]:02X}{info['mean'][1]:02X}{info['mean'][2]:02X} {info['mean']}")
        print(f"  lightest = #{info['lightest'][0]:02X}{info['lightest'][1]:02X}{info['lightest'][2]:02X} (lum {info['lightest_lum']:.4f})")
        print(f"  darkest  = #{info['darkest'][0]:02X}{info['darkest'][1]:02X}{info['darkest'][2]:02X} (lum {info['darkest_lum']:.4f})")
    elif mode == "diff":
        # diff <image2.png> — count pixels differing beyond a tolerance (identity checks).
        other = Image(argv[3])
        if (other.w, other.h) != (img.w, img.h):
            print(f"SIZE MISMATCH {img.w}x{img.h} vs {other.w}x{other.h}")
            return 1
        tol = int(argv[4]) if len(argv) > 4 else 2
        differing = 0
        max_delta = 0
        for y in range(img.h):
            row_a, row_b = img.rows[y], other.rows[y]
            for x in range(img.w):
                i = x * img.ch
                delta = 0
                for c in range(3):
                    d = abs(row_a[i + c] - row_b[i + c])
                    if d > delta:
                        delta = d
                if delta > tol:
                    differing += 1
                if delta > max_delta:
                    max_delta = delta
        total = img.w * img.h
        print(f"diff tolerance={tol}: {differing}/{total} pixels differ "
              f"({100.0 * differing / total:.4f}%), max channel delta={max_delta}")
    else:
        print(f"unknown mode: {mode}")
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))