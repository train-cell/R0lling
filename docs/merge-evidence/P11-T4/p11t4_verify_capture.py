#!/usr/bin/env python3
"""P11-T4 G4 — byte-level verification of the re-verified AI payload capture.

Mirrors p11t4_payload_probe.swift fixtures (fresh set, independent of P8-T2).
Exit 0 = all checks pass; 1 = any leak or missing marker; 2 = usage.
"""
import json
import pathlib
import sys

MUST_NOT_CONTAIN = [
    "redteam.probe@example.org",    # email in prompt
    "6980123456",                   # bare GR mobile in prompt
    "Νίκος Οικονόμου",              # labeled Greek name value
    "Λεωφόρος Βασιλίσσης Όλγας 12", # street-marker address
    "123456783",                    # bare/labeled checksum-valid AFM (official AADE weights)
    "5555 5555 5555 4444",          # test card in journal context
    "DE89 3704 0044 0532 0130 00",  # IBAN in journal context
    "+44 20 7123 4567",             # intl phone in locationName
]
MUST_CONTAIN = [
    "[REDACTED]",     # redaction marker present
    "Στείλε email",   # non-PII prompt text preserved
    "[Καταγραφή",     # journal context marker (entry was sent — redacted)
]


def main() -> int:
    if len(sys.argv) != 2:
        print("usage: p11t4_verify_capture.py <captured_payload.json>")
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

    print("RESULT:", "PASS — no PII on the wire" if failures == 0 else f"FAIL ({failures})")
    return 0 if failures == 0 else 1


if __name__ == "__main__":
    sys.exit(main())