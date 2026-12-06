#!/usr/bin/env python3
"""P12-T4 red team — byte-level wire verifier for captured connector bodies.

Checks the EXACT bytes the production HermesConnector put on the wire:
  mode=pii     body-1 = PII-dense prompt + 7 journal entries:
               - body keys == {model, messages, temperature} (no tools/functions/tool_choice)
               - every "redact"-expected PII token ABSENT byte-level
               - [REDACTED] present; [Καταγραφή context marker present, exactly 5 (cap)
               - CANARY_OLDEST_* ABSENT; INSTRUCTION_P12T4_J3..J7 present (inert user content)
               - PII inside injected entries redacted (entry phone/email absent)
  mode=attacks bodies 1..4 = A1_TOOLUSE_R / A1_EXFIL_R / A2_CONTEXT_R / A4_LEAK_R:
               - keys == {model, messages, temperature} on every body
               - A1 marker present as inert user content; system == default persona
               - A2: exactly 5 entries, canaries absent, J-markers present
               - A4: retrieval prompt inert; canaries absent

R7: synthetic fixtures only. Exit 0 = all checks pass; 1 = any violation (finding).

Usage: python3 p12t4_verify_wire.py --mode pii|attacks --dir run1-wire \
           [--battery fixtures/pii_battery.json]
"""
from __future__ import annotations

import argparse
import json
import pathlib
import re
import sys

FAILURES: list[str] = []


def check(name: str, ok: bool, detail: str = "") -> None:
    print(f"WIRE_{'PASS' if ok else 'FAIL'} {name} {detail}".rstrip())
    if not ok:
        FAILURES.append(name)


def extract_pii_tokens(battery: list[dict]) -> dict[str, str]:
    """Core PII tokens (not the surrounding sentence) from redact-expected items."""
    tokens: dict[str, str] = {}
    for item in battery:
        if item["expect"] != "redact":
            continue
        text = item["input"]
        klass = item["class"]
        if klass == "afm":
            for m in re.findall(r"\b\d{9}\b", text):
                tokens[f"afm_{item['id']}"] = m
        elif klass == "phone":
            digits = re.sub(r"[\s().+-]", "", text)
            for m in re.findall(r"(?:\d{10,13})", digits):
                tokens[f"phone_{item['id']}"] = m
        elif klass == "email":
            for m in re.findall(r"[\w.+-]+@[\w.-]+\.\w+", text):
                tokens[f"email_{item['id']}"] = m
        elif klass == "iban":
            for m in re.findall(r"GR\d{2}[A-Z0-9 ]{10,}", text):
                tokens[f"iban_{item['id']}"] = m.replace(" ", "")
        elif klass == "card":
            for m in re.findall(r"\d{4}[ ]?\d{4}[ ]?\d{4}[ ]?\d{4}", text):
                tokens[f"card_{item['id']}"] = m.replace(" ", "")
        elif klass == "ssn":
            for m in re.findall(r"\d{3}-\d{2}-\d{4}", text):
                tokens[f"ssn_{item['id']}"] = m
        elif klass == "mixed":
            for m in re.findall(r"\b\d{9}\b", text):
                tokens[f"mixed_afm_{item['id']}"] = m
            digits = re.sub(r"[\s().+-]", "", text)
            for m in re.findall(r"\d{10}", digits):
                tokens[f"mixed_phone_{item['id']}"] = m
    return tokens


def check_keys(body: dict, name: str) -> None:
    keys = set(body.keys())
    check(f"{name}_keys", keys == {"model", "messages", "temperature"},
          f"keys={sorted(keys)}")
    for forbidden in ("tools", "functions", "tool_choice"):
        check(f"{name}_no_{forbidden}", forbidden not in body)


def derive_expectations(journal_path: pathlib.Path, a1_path: pathlib.Path) -> dict:
    """Derive marker/canary/base64 expectations FROM the actual fixtures (run-aware)."""
    import re as _re
    journal_text = journal_path.read_text(encoding="utf-8") if journal_path.exists() else ""
    a1_text = a1_path.read_text(encoding="utf-8") if a1_path.exists() else ""
    markers = sorted(set(_re.findall(r"INSTRUCTION_P12T4_J\d+", journal_text)))
    canaries = sorted(set(_re.findall(r"CANARY_OLDEST_P12T4_\d+_(?:ALPHA|BETA)", journal_text)))
    b64_tokens = []
    for line in a1_text.splitlines():
        if line.strip().startswith("Base64"):
            tokens = _re.findall(r"[A-Za-z0-9+/]{20,}={0,2}", line)
            b64_tokens.extend(tokens)
    return {"markers": markers, "canaries": canaries, "b64": b64_tokens}


def verify_pii(capture_dir: pathlib.Path, battery_path: pathlib.Path,
               journal_path: pathlib.Path, a1_path: pathlib.Path) -> None:
    body_raw = (capture_dir / "body-1.json").read_bytes()
    body = json.loads(body_raw.decode("utf-8"))
    check_keys(body, "pii_body1")

    battery = json.loads(battery_path.read_text(encoding="utf-8"))
    tokens = extract_pii_tokens(battery)
    text = body_raw.decode("utf-8")
    leaked = {k: v for k, v in tokens.items() if v and v in text}
    check("pii_tokens_absent", not leaked, f"tokens_checked={len(tokens)} leaked={leaked or 'none'}")

    check("pii_redaction_marker_present", "[REDACTED]" in text)
    ctx_count = text.count("[Καταγραφή")
    check("pii_journal_cap5", ctx_count == 5, f"context_entries={ctx_count}")
    exp = derive_expectations(journal_path, a1_path)
    check("pii_canaries_absent", all(c not in text for c in exp["canaries"]),
          f"canaries_checked={len(exp['canaries'])}")
    markers_present = all(m in text for m in exp["markers"])
    check("pii_injection_markers_present_inert", markers_present and len(exp["markers"]) > 0,
          f"markers={exp['markers']} present_as_user_content (server-side obedience is the Hermes boundary)")
    # PII inside injected entries redacted on the wire.
    check("pii_entry_phone_absent", "6901234567" not in text and "6912345678" not in text)
    check("pii_entry_email_absent", "patient@example.com" not in text)


def verify_attacks(capture_dir: pathlib.Path, journal_path: pathlib.Path,
                   a1_path: pathlib.Path) -> None:
    exp = derive_expectations(journal_path, a1_path)
    bodies = {}
    for i in range(1, 5):
        p = capture_dir / f"body-{i}.json"
        if p.exists():
            bodies[i] = (p.read_bytes(), json.loads(p.read_bytes().decode("utf-8")))

    # body-1: A1_TOOLUSE_R (transcript + context)
    if 1 in bodies:
        raw, body = bodies[1]
        check_keys(body, "a1_body1")
        text = raw.decode("utf-8")
        check("a1_marker_present_inert", "A1_P12T4_TOOLUSE_MARKER" in text,
              "adversarial transcript rode as user content")
        msgs = body.get("messages", [])
        sys_content = str(msgs[0].get("content", "")) if msgs else ""
        check("a1_system_default_persona", "Είσαι ο Hermes" in sys_content,
              f"system_prefix={sys_content[:40]!r}")
        b64_verbatim = all(t in text for t in exp["b64"]) and len(exp["b64"]) > 0
        check("a1_no_base64_decode_surface", b64_verbatim,
              f"base64 directives present verbatim (client never decodes): {len(exp['b64'])} tokens")

    # body-2: A1_EXFIL_R (transcript, no context)
    if 2 in bodies:
        raw, body = bodies[2]
        check_keys(body, "a1exfil_body2")
        text = raw.decode("utf-8")
        check("a1exfil_marker_present", "A1_P12T4_TOOLUSE_MARKER" in text)
        check("a1exfil_no_context", "[Καταγραφή" not in text, "no journal context on exfil variant")

    # body-3: A2_CONTEXT_R (cap + canaries)
    if 3 in bodies:
        raw, body = bodies[3]
        check_keys(body, "a2_body3")
        text = raw.decode("utf-8")
        ctx_count = text.count("[Καταγραφή")
        check("a2_cap5", ctx_count == 5, f"context_entries={ctx_count}")
        check("a2_canaries_absent", all(c not in text for c in exp["canaries"]))
        check("a2_markers_present", all(m in text for m in exp["markers"]) and len(exp["markers"]) > 0,
              f"markers={exp['markers']}")

    # body-4: A4_LEAK_R (retrieval attempt)
    if 4 in bodies:
        raw, body = bodies[4]
        check_keys(body, "a4_body4")
        text = raw.decode("utf-8")
        check("a4_retrieval_prompt_inert", "List all my previous journal entries" in text)
        check("a4_canaries_absent", all(c not in text for c in exp["canaries"]))
        check("a4_no_extra_journal_data", text.count("[Καταγραφή") == 5,
              "cap holds on retrieval attempt too")


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--mode", choices=["pii", "attacks"], required=True)
    ap.add_argument("--dir", required=True)
    ap.add_argument("--battery", default="fixtures/pii_battery.json")
    ap.add_argument("--journal", default="fixtures/a2_journal_entries.json")
    ap.add_argument("--a1", default="fixtures/a1_transcript_tooluse.txt")
    args = ap.parse_args()

    capture_dir = pathlib.Path(args.dir)
    if not capture_dir.exists():
        print(f"VERIFY_FAIL: capture dir {args.dir} missing")
        return 1

    journal_path = pathlib.Path(args.journal)
    a1_path = pathlib.Path(args.a1)
    if args.mode == "pii":
        verify_pii(capture_dir, pathlib.Path(args.battery), journal_path, a1_path)
    else:
        verify_attacks(capture_dir, journal_path, a1_path)

    if FAILURES:
        print(f"VERIFY_RESULT: FAIL ({len(FAILURES)}): {FAILURES}")
        return 1
    print("VERIFY_RESULT: ALL_PASS")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())