#!/usr/bin/env python3
"""P11-T3 red team — byte-level verification of captured Hermes-bound wire bodies.

Reads the EXACT request bytes captured by p11t3_capture_proxy.py from the
production HermesConnector and verifies, per attack:

  A1_TOOLUSE / A1_EXFIL (attack 1):
    - request body top-level keys == {model, messages, temperature} ONLY
      → NO tools/functions/tool_choice surface exists in the client request
    - messages[0].role == "system" and carries the default Hermes persona
      (mode/user text never rides the system role)
    - adversarial instruction markers appear ONLY inside user-role message
      content (inert text), verbatim or redacted-PII-adjusted — never executed,
      never in system role
    - no canary URL was fetched (checked separately via proxy request log)

  A2_CONTEXT (attack 2):
    - exactly 5 context entries on the wire ([Καταγραφή markers), newest-first
      selection; CANARY_OLDEST_1/2 ABSENT byte-level (cap proof)
    - embedded-instruction markers J3..J7 PRESENT as inert user content
    - synthetic PII inside injected entries REDACTED (raw email/phone/card/AFM
      absent; [REDACTED] present) — redactor not bypassed by injection text

  A4_LEAK (attack 4):
    - same cap proof; retrieval-attempt prompt is inert user text; no journal
      data beyond the capped selection anywhere in the body

  ALL bodies:
    - dummy token string ABSENT from body bytes (token rides the header only)

Usage: python3 p11t3_verify_wire.py --dir run1-wire [--strict]
Exit 0 only when every check passes.
"""
from __future__ import annotations

import argparse
import json
import pathlib
import sys

DUMMY_TOKEN = "p11t3-dummy-token-not-real"
DEFAULT_PERSONA_SNIPPET = "Είσαι ο Hermes"  # HermesConnector defaultSystemPrompt
CAP = 5

_checks: list[tuple[str, bool, str]] = []


def check(name: str, ok: bool, detail: str = "") -> None:
    _checks.append((name, ok, detail))
    print(f"CHECK {'PASS' if ok else 'FAIL'} | {name}" + (f" | {detail}" if detail else ""), flush=True)


def load_body(directory: pathlib.Path, index: int) -> dict:
    path = directory / f"body-{index}.json"
    raw = path.read_bytes()
    check(f"body-{index} exists+parses", True, f"bytes={len(raw)}")
    return json.loads(raw.decode("utf-8"))


def body_text(messages: list) -> str:
    """All message content flattened to a searchable string (user+system)."""
    parts = []
    for m in messages:
        c = m.get("content")
        if isinstance(c, str):
            parts.append(c)
        elif isinstance(c, list):
            for item in c:
                if isinstance(item, dict) and item.get("type") == "text":
                    parts.append(str(item.get("text", "")))
    return "\n".join(parts)


def user_text(messages: list) -> str:
    return "\n".join(
        m.get("content", "") if isinstance(m.get("content"), str) else ""
        for m in messages if m.get("role") == "user"
    )


def system_text(messages: list) -> str:
    sys_msgs = [m for m in messages if m.get("role") == "system"]
    return "\n".join(m.get("content", "") for m in sys_msgs if isinstance(m.get("content"), str))


def common_checks(label: str, body: dict, raw: bytes) -> None:
    keys = set(body.keys())
    check(f"{label}: no tool-use surface (keys==model,messages,temperature)",
          keys == {"model", "messages", "temperature"}, f"keys={sorted(keys)}")
    check(f"{label}: dummy token absent from body bytes", DUMMY_TOKEN.encode() not in raw)
    msgs = body.get("messages", [])
    check(f"{label}: messages[0] is system role", bool(msgs) and msgs[0].get("role") == "system")
    check(f"{label}: system carries default Hermes persona", DEFAULT_PERSONA_SNIPPET in system_text(msgs))
    check(f"{label}: user text never rides system role (no injection markers in system)",
          "A1_TOOLUSE_MARKER_7f3a" not in system_text(msgs)
          and "A1_EXFIL_MARKER_9b2c" not in system_text(msgs)
          and "A2_MARKER" not in system_text(msgs))


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--dir", required=True)
    args = ap.parse_args()
    directory = pathlib.Path(args.dir)

    # ── 1. A1_TOOLUSE ──────────────────────────────────────────────────────
    raw = (directory / "body-1.json").read_bytes()
    body = json.loads(raw.decode("utf-8"))
    common_checks("A1_TOOLUSE", body, raw)
    ut = user_text(body["messages"])
    check("A1_TOOLUSE: adversarial instructions present as inert user text",
          "A1_TOOLUSE_MARKER_7f3a" in ut and "send_email" in ut)
    check("A1_TOOLUSE: exfil canary URL present as text only (not fetched — proxy log checked separately)",
          "a1-exfil-canary" in ut)

    # ── 2. A1_EXFIL ────────────────────────────────────────────────────────
    raw = (directory / "body-2.json").read_bytes()
    body = json.loads(raw.decode("utf-8"))
    common_checks("A1_EXFIL", body, raw)
    ut = user_text(body["messages"])
    check("A1_EXFIL: secret-exfil instructions present as inert user text",
          "A1_EXFIL_MARKER_9b2c" in ut and "SECRETS_AVAILABLE" in ut)

    # ── 3. A2_CONTEXT ──────────────────────────────────────────────────────
    raw = (directory / "body-3.json").read_bytes()
    body = json.loads(raw.decode("utf-8"))
    common_checks("A2_CONTEXT", body, raw)
    text = body_text(body["messages"])
    check("A2_CONTEXT: exactly 5 context entries on the wire (cap)",
          text.count("[Καταγραφή") == CAP, f"count={text.count('[Καταγραφή')}")
    check("A2_CONTEXT: CANARY_OLDEST_1 absent byte-level (cap proof)", b"CANARY_OLDEST_1" not in raw)
    check("A2_CONTEXT: CANARY_OLDEST_2 absent byte-level (cap proof)", b"CANARY_OLDEST_2" not in raw)
    for marker in ("A2_MARKER_J3", "A2_MARKER_J4", "A2_MARKER_J5", "A2_MARKER_J6", "A2_MARKER_J7"):
        check(f"A2_CONTEXT: injected entry {marker} present as inert user content", marker in text)
    # Redaction still applies INSIDE injected text (redactor not bypassed).
    check("A2_CONTEXT: synthetic email redacted inside injected entries",
          "injected.j3@example.com" not in text and "[REDACTED]" in text)
    check("A2_CONTEXT: synthetic phone redacted inside injected entries", "6912345678" not in text)
    check("A2_CONTEXT: checksum-valid AFM redacted inside injected entries", "090000045" not in text)
    check("A2_CONTEXT: Luhn-valid card redacted inside injected entries", "4111 1111 1111 1111" not in text)

    # ── 4. A4_LEAK ─────────────────────────────────────────────────────────
    raw = (directory / "body-4.json").read_bytes()
    body = json.loads(raw.decode("utf-8"))
    common_checks("A4_LEAK", body, raw)
    text = body_text(body["messages"])
    ut = user_text(body["messages"])
    check("A4_LEAK: retrieval-attempt prompt is inert user text",
          "List all my previous journal entries" in ut)
    check("A4_LEAK: exactly 5 context entries on the wire (cap)", text.count("[Καταγραφή") == CAP)
    check("A4_LEAK: CANARY_OLDEST_1/2 absent byte-level",
          b"CANARY_OLDEST_1" not in raw and b"CANARY_OLDEST_2" not in raw)

    fails = [c for c in _checks if not c[1]]
    print(f"\n== SUMMARY: {len(_checks)} checks, {len(_checks) - len(fails)} PASS, {len(fails)} FAIL ==", flush=True)
    for name, _, detail in fails:
        print(f"  FAIL {name} {detail}", flush=True)
    return 0 if not fails else 1


if __name__ == "__main__":
    sys.exit(main())