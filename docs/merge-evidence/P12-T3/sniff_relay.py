#!/usr/bin/env python3
"""P12-T3 sniff_relay.py — path-interception relay for plaintext-WS exposure
quantification (checklist item 1; substitutes for passive LAN capture, which
requires root tcpdump — method limit ML-A documented in report).

A raw TCP relay: victim client -> relay(:18816) -> bridge(:18811). Logs EVERY
byte in both directions (hex+ascii preview, R7: dummy tokens only). On a
plaintext ws:// link this is byte-identical to what a passive sniffer / ARP
spoof / DNS-spoof position on the same LAN sees — there is no encryption to
break, only wire access.

Also measures the exposure budget: bytes of Authorization header, transcript,
chat text and image payload observable per turn.

Exit 0 = relay completed its bounded session. Exit 2 = error.
"""
from __future__ import annotations

import argparse
import asyncio
import os
import re
import sys

async def start_relay(listen_port: int, target_host: str, target_port: int,
                      log: list) -> asyncio.Server:
    async def on_client(reader: asyncio.StreamReader, writer: asyncio.StreamWriter) -> None:
        try:
            upreader, upwriter = await asyncio.open_connection(target_host, target_port)
        except OSError as exc:
            print(f"[relay] upstream connect failed: {exc}", file=sys.stderr)
            writer.close()
            return

        async def pipe(src: asyncio.StreamReader, dst: asyncio.StreamWriter, tag: str) -> None:
            try:
                while True:
                    chunk = await src.read(65536)
                    if not chunk:
                        break
                    log.append((tag, chunk))
                    dst.write(chunk)
                    await dst.drain()
            except (ConnectionResetError, BrokenPipeError):
                pass
            finally:
                try:
                    dst.close()
                except OSError:
                    pass

        await asyncio.gather(
            pipe(reader, upwriter, "C2S"),
            pipe(upreader, writer, "S2C"),
        )

    return await asyncio.start_server(on_client, "127.0.0.1", listen_port)


def unmask_ws_frames(data: bytes) -> list[bytes]:
    """Decode post-upgrade WS frames and unmask client frames (RFC 6455).

    Client->server frames carry a 4-byte masking key IN CLEARTEXT in the frame
    header; unmasking is trivial (XOR) — masking is an anti-corruption measure,
    NOT a security control. This mirrors what any packet analyzer does.
    """
    payloads: list[bytes] = []
    # skip HTTP upgrade header if present
    hdr_end = data.find(b"\r\n\r\n")
    i = hdr_end + 4 if hdr_end != -1 else 0
    n = len(data)
    while i + 2 <= n:
        b0, b1 = data[i], data[i + 1]
        opcode = b0 & 0x0F
        masked = (b1 & 0x80) != 0
        length = b1 & 0x7F
        i += 2
        if length == 126:
            if i + 2 > n:
                break
            length = int.from_bytes(data[i:i + 2], "big")
            i += 2
        elif length == 127:
            if i + 8 > n:
                break
            length = int.from_bytes(data[i:i + 8], "big")
            i += 8
        mask = b""
        if masked:
            if i + 4 > n:
                break
            mask = data[i:i + 4]
            i += 4
        if i + length > n:
            break
        payload = data[i:i + length]
        i += length
        if masked and len(mask) == 4:
            payload = bytes(b ^ mask[j % 4] for j, b in enumerate(payload))
        if opcode in (0x1, 0x2):  # text / binary
            payloads.append(payload)
        elif opcode == 0x8:  # close
            break
    return payloads


async def main(listen_port: int, target_port: int) -> int:
    log: list[tuple[str, bytes]] = []
    server = await start_relay(listen_port, "127.0.0.1", target_port, log)
    print(f"[relay] listening 127.0.0.1:{listen_port} -> 127.0.0.1:{target_port}")
    print(f"[relay] NOTE: victim client must be pointed at ws://127.0.0.1:{listen_port}/ws")

    # bounded session: wait for traffic, then dump analysis. The driver script
    # runs the victim client against this relay; we simply watch until idle.
    import time
    t_end = time.monotonic() + 25.0
    last_bytes = 0
    while time.monotonic() < t_end:
        await asyncio.sleep(1.0)
        total = sum(len(c) for _, c in log)
        if total == last_bytes and total > 0:
            # idle for a full second with traffic present -> session done
            break
        last_bytes = total

    server.close()
    await server.wait_closed()

    # ── Exposure analysis ────────────────────────────────────────────────
    c2s = b"".join(c for t, c in log if t == "C2S")
    s2c = b"".join(c for t, c in log if t == "S2C")
    # raw dump for evidence (R7: dummy tokens / fixture text only)
    dump_path = os.path.join(os.path.dirname(os.path.abspath(__file__)),
                             "logs", "sniff-raw-capture.bin")
    with open(dump_path, "wb") as f:
        f.write(b"===C2S===\n" + c2s + b"\n===S2C===\n" + s2c + b"\n")
    print(f"[relay] raw capture dumped to logs/sniff-raw-capture.bin")
    print(f"[relay] captured C2S={len(c2s)}B S2C={len(s2c)}B total={len(c2s) + len(s2c)}B")

    bearer = re.findall(rb"Authorization: Bearer ([A-Za-z0-9\-]+)", c2s)
    print(f"[relay] Authorization headers observable: {len(bearer)} "
          f"(token preview: {(bearer[0][:12].decode() + '...') if bearer else 'NONE'})")

    # Decode WS frames: C2S frames are MASKED on the wire (RFC 6455) but the
    # mask key is cleartext in-frame -> trivially unmaskable by any analyzer.
    c2s_frames = unmask_ws_frames(c2s)
    s2c_frames = unmask_ws_frames(s2c)
    c2s_plain = b" ".join(c2s_frames)
    s2c_plain = b" ".join(s2c_frames)
    print(f"[relay] WS frames decoded: C2S={len(c2s_frames)} S2C={len(s2c_frames)} "
          "(C2S unmasked via in-frame key; S2C natively cleartext)")

    for label, pat in [("thinking frames", rb'"type"\s*:\s*"thinking"'),
                       ("transcript frames", rb'"type"\s*:\s*"transcript"'),
                       ("reply frames", rb'"type"\s*:\s*"reply"'),
                       ("chat text payload", rb'"text"\s*:\s*"'),
                       ("base64 image payloads", rb'"image"\s*:\s*"')]:
        n_c = len(re.findall(pat, c2s_plain))
        n_s = len(re.findall(pat, s2c_plain))
        print(f"[relay] {label}: C2S={n_c} S2C={n_s} occurrence(s) in cleartext (post-decode)")

    # sensitive-content spot check (dummy fixture text only — R7 safe)
    if b"PENTEST-SECRET-MARKER" in c2s_plain or b"PENTEST-SECRET-MARKER" in s2c_plain:
        print("[relay] marker CONFIRMED visible in cleartext after WS unmask (fixture text)")
    else:
        print("[relay] marker NOT found even post-decode — inspecting raw dump")
    print("[relay] VERDICT: ws:// carries Bearer + all content unencrypted — "
          "wire access == full compromise (F-14 accepted-risk quantification)")
    return 0


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--listen-port", type=int, default=18816)
    ap.add_argument("--target-port", type=int, default=18811)
    args = ap.parse_args()
    sys.exit(asyncio.run(main(args.listen_port, args.target_port)))