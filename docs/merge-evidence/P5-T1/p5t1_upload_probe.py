#!/usr/bin/env python3
"""P5-T1 black-box upload probe (G4) — POSTs the EXACT multipart layout
BridgeMultipartBody.imageBody produces (fields id/text/source + image part
frame.jpg / image/jpeg, closed with \\r\\n--{boundary}--\\r\\n) to a real bridge
on 127.0.0.1:18799 and asserts the server's contract response: HTTP 204
(server.py:898-975 "MUST return exact HTTP 204 No Content").

Also probes the auth gate: same upload WITHOUT a token must be 401.
R14: never touches :18790. R7: dummy token + generated test image only.
The byte layout itself is pinned unit-side by testMultipartImageBodyExactBytes;
this probe proves the real aiohttp parser accepts that layout end-to-end.
"""
from __future__ import annotations

import argparse
import io
import os
import sys
import uuid

import requests
from PIL import Image


def build_image_body(fields: list[tuple[str, str]], image_bytes: bytes, boundary: str) -> bytes:
    """Independent re-implementation of the pinned multipart layout."""
    body = io.BytesIO()
    for name, value in fields:
        body.write(f"--{boundary}\r\n".encode())
        body.write(f'Content-Disposition: form-data; name="{name}"\r\n\r\n'.encode())
        body.write(f"{value}\r\n".encode())
    body.write(f"--{boundary}\r\n".encode())
    body.write(b'Content-Disposition: form-data; name="image"; filename="frame.jpg"\r\n')
    body.write(b"Content-Type: image/jpeg\r\n\r\n")
    body.write(image_bytes)
    body.write(f"\r\n--{boundary}--\r\n".encode())
    return body.getvalue()


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--host", default="127.0.0.1")
    ap.add_argument("--port", type=int, default=18799)
    ap.add_argument("--token", default=os.environ.get("VISION_BRIDGE_TOKEN", ""))
    args = ap.parse_args()
    if not args.token:
        print("ERROR: pass --token (dummy test token only)", file=sys.stderr)
        sys.exit(2)

    # Small valid JPEG (Pillow validates magic + decodes server-side).
    jpeg_buffer = io.BytesIO()
    Image.new("RGB", (64, 64), (200, 30, 30)).save(jpeg_buffer, format="JPEG")
    image_bytes = jpeg_buffer.getvalue()

    boundary = f"VisionBridge-{uuid.uuid4()}"
    body = build_image_body(
        [("id", "ios-p5t1-upload-probe"), ("text", "ti blepeis"), ("source", "iphone")],
        image_bytes,
        boundary,
    )
    url = f"http://{args.host}:{args.port}/upload"

    failures = 0

    # [1] Auth gate: no token -> 401 (server.py:902-903).
    resp = requests.post(url, data=body, headers={"Content-Type": f"multipart/form-data; boundary={boundary}"}, timeout=15)
    print(f"[1] upload without token: {resp.status_code} (expect 401)")
    failures += resp.status_code != 401

    # [2] Authorized upload with the exact client layout -> 204 (server.py:975).
    resp = requests.post(
        url,
        data=body,
        headers={
            "Content-Type": f"multipart/form-data; boundary={boundary}",
            "Authorization": f"Bearer {args.token}",
        },
        timeout=15,
    )
    print(f"[2] upload with client layout: {resp.status_code} (expect 204)")
    failures += resp.status_code != 204

    print(f"UPLOAD PROBE: {'PASS' if failures == 0 else 'FAIL'} ({failures} violations)")
    sys.exit(0 if failures == 0 else 1)


if __name__ == "__main__":
    main()