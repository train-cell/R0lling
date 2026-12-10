#!/usr/bin/env python3
"""P8-T2 G4 — byte-level verification of the payload captured by the local logging proxy.

Proves the REDACTION contract on the real outbound wire bytes (not unit tests):
  * every synthetic PII token is ABSENT from the captured request body, and
  * redaction markers + non-PII text + structure are PRESENT.

Usage: python3 p8t2_verify_capture.py <captured_payload.json>
Exit 0 = all checks pass; 1 = any leak or missing marker.
"""
import json
import pathlib
import sys

# Synthetic fixtures only (R7) — mirrors p8t2_payload_probe.swift.
MUST_NOT_CONTAIN = [
    "synthetic.user@example.com",   # email in prompt
    "6912345678",                   # bare GR mobile in prompt
    "Μαρία Παπαδοπούλου",           # labeled Greek name value
    "Οδός Παπανδρέου 25",           # street-marker address
    "999999993",                    # bare checksum-valid AFM
    "4111 1111 1111 1111",          # card in journal context
    "GR12 0110 1250 0000 0001 2345 678",  # IBAN in journal context
    "090000045",                    # labeled AFM in journal context
    "+30 210 123 4567",             # intl phone in locationName
]
MUST_CONTAIN = [
    "[REDACTED]",        # redaction marker present
    "Επικοινώνησε",      # non-PII prompt text preserved
    "[Καταγραφή",        # journal context marker (entry was sent — redacted)
    "hermes-agent",      # model field intact
]


def main() -> int:
    if len(sys.argv) != 2:
        print("usage: p8t2_verify_capture.py <captured_payload.json>")
        return 2
    raw = pathlib.Path(sys.argv[1]).read_bytes()
    text = raw.decode("utf-8")

    failures = 0
    print(f"captured bytes: {len(raw)}")

    # Structure: valid JSON with messages array (redaction never corrupts the body).
    try:
        body = json.loads(text)
        messages = body["messages"]
        assert isinstance(messages, list) and messages, "messages missing"
        print("STRUCTURE OK: valid JSON, messages array present")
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