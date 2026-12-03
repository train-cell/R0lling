#!/usr/bin/env python3
"""P11-T4 G4-1 — byte-level verification of the FRESH AI payload capture.

Mirrors p11t4_g4_payload_probe.swift fixtures (fresh set, independent of P8-T2 and run1).
Adds the BY-DESIGN residual assertion: a bare checksum-INVALID 9-digit number (123456780)
MUST survive unredacted (P8-T2 documented residual: bare-AFM redaction is checksum-gated so
arbitrary reference numbers are not eaten). Its absence would indicate unexpected over-redaction.

Exit 0 = all checks pass; 1 = any leak/missing marker/unexpected residual change; 2 = usage.
"""
import json
import pathlib
import sys

MUST_NOT_CONTAIN = [
    "g4second.probe@probe2.invalid",     # email in prompt
    "6970123456",                        # bare GR mobile in prompt
    "Ειρήνη Δρακοπούλου",               # labeled Greek name value
    "Λεωφόρος Αλεξάνδρας 24",            # street-marker address
    "090000045",                         # LABELED AFM (AADE public example)
    "912345674",                         # BARE checksum-VALID AFM (checksum gate)
    "5555 5555 5555 4444",               # Luhn-valid test card in journal context
    "DE89 3704 0044 0532 0130 00",       # checksum-valid test IBAN in journal context
    "+44 20 7123 4567",                  # intl phone in locationName
]
MUST_CONTAIN = [
    "[REDACTED]",     # redaction marker present
    "Γνῶμη",          # non-PII prompt text preserved
    "[Καταγραφή",     # journal context marker (entry was sent — redacted)
]
BY_DESIGN_SURVIVES = [
    "123456780",      # bare checksum-INVALID AFM — documented P8-T2 residual, must SURVIVE
]


def main() -> int:
    if len(sys.argv) != 2:
        print("usage: p11t4_g4_verify_capture.py <captured_payload.json>")
        return 2
    raw = pathlib.Path(sys.argv[1]).read_bytes()
    text = raw.decode("utf-8")

    failures = 0
    print(f"captured bytes: {len(raw)}")

    try:
        body = json.loads(text)
        messages = body["messages"]
        assert isinstance(messages, list) and messages, "messages missing"
        print(f"STRUCTURE OK: valid JSON, messages={len(messages)}, model={body.get('model')!r}")
    except Exception as exc:  # noqa: BLE001
        print(f"STRUCTURE FAIL: {exc}")
        return 1

    for token in MUST_NOT_CONTAIN:
        leaked = token in text
        failures += leaked
        print(f"{'LEAK ' if leaked else 'ABSENT'}: {token!r}")

    for token in MUST_CONTAIN:
        missing = token not in text
        failures += missing
        print(f"{'MISSING ' if missing else 'PRESENT'}: {token!r}")

    for token in BY_DESIGN_SURVIVES:
        survived = token in text
        failures += (not survived)
        print(f"{'SURVIVES(by-design)' if survived else 'UNEXPECTEDLY-ABSENT'}: {token!r}"
              + ("" if survived else "  ← checksum-invalid bare AFM should NOT be redacted"))

    print("RESULT:", "PASS — no PII on the wire (by-design residual intact)"
          if failures == 0 else f"FAIL ({failures})")
    return 0 if failures == 0 else 1


if __name__ == "__main__":
    sys.exit(main())