#!/bin/bash
# P10-T6 G3 screenshot battery — UI functional validation (DEV-3 VM-only substitute for
# physical Device Hub; DEV-10 R0LLING_INITIAL_DESTINATION hook for headless navigation).
# Devices: NARROW iPhone 17 (task-specified), WIDE iPhone 18 Pro Max. Both ERASED first
# (P10-T5 precedent) → deterministic dummy/empty containers (R7). Appearance: dark only —
# the app pins .preferredColorScheme(.dark) (R0llingApp.swift:34) and P10-T5 §4 pixel-proved
# light==dark identity; re-shooting light adds no functional signal.
# Journal flow: P7-T1 G4b pattern — probe-seeded TODAY-dated capture (production persistence
# stack) copied into the iPhone 17 container → journal tab renders entry + thumbnail; then
# terminate→reopen to prove the render survives a full app restart.
# R7: every screenshot visually inspected after capture (see README inventory).
set -u
export DEVELOPER_DIR=~/Downloads/Xcode.app/Contents/Developer
REPO=~/antigarvity/R0lling
APP="$REPO/Apps/R0llingApp/build-sim-p10t6/Debug-iphonesimulator/R0llingApp.app"
OUT="$REPO/docs/merge-evidence/P10-T6"
SEED=/private/var/folders/wh/r6p39p_14955ntkrfjt6ks8w0000gn/T/opencode/p10t6-journal-seed
BUNDLE=com.personal.r0lling
NARROW=EAE185CF-3E58-405F-BD6F-AB0AB2BDE439   # iPhone 17
WIDE=8230C729-ECB3-4CF7-AB88-35A36F10327F     # iPhone 18 Pro Max

reset_device() {
  local udid=$1
  xcrun simctl shutdown "$udid" >/dev/null 2>&1 || true
  xcrun simctl erase "$udid" >/dev/null 2>&1
  echo "erase $udid → exit $?"
  xcrun simctl boot "$udid" >/dev/null 2>&1 || true
  xcrun simctl bootstatus "$udid" -b >/dev/null 2>&1
  echo "boot $udid → exit $?"
  xcrun simctl install "$udid" "$APP" >/dev/null 2>&1
  echo "install $udid → exit $?"
  xcrun simctl ui "$udid" appearance dark >/dev/null 2>&1
  echo "appearance-dark $udid → exit $?"
}

shot() { # udid dest outfile
  local udid=$1 dest=$2 out=$3
  xcrun simctl terminate "$udid" "$BUNDLE" >/dev/null 2>&1 || true
  xcrun simctl spawn "$udid" launchctl setenv R0LLING_INITIAL_DESTINATION "$dest"
  echo "setenv $dest → exit $?"
  xcrun simctl launch "$udid" "$BUNDLE" >/dev/null
  echo "launch $dest → exit $?"
  sleep 7
  xcrun simctl io "$udid" screenshot "$out" >/dev/null 2>&1
  echo "shot $(basename "$out") → exit $?"
}

# ---------- NARROW: iPhone 17 ----------
reset_device "$NARROW"
# First launch creates container dirs (Application Support/R0lling, Documents/R0lling/Media)
xcrun simctl spawn "$NARROW" launchctl setenv R0LLING_INITIAL_DESTINATION today
xcrun simctl launch "$NARROW" "$BUNDLE" >/dev/null; echo "priming-launch → exit $?"
sleep 6
xcrun simctl terminate "$NARROW" "$BUNDLE" >/dev/null 2>&1; echo "priming-terminate → exit $?"

# Seed journal via probe output (P7-T1 G4b pattern): production persistence stack wrote it.
CONTAINER=$(xcrun simctl get_app_container "$NARROW" "$BUNDLE" data)
echo "container=$CONTAINER"
AS_DIR="$CONTAINER/Library/Application Support/R0lling"
DOCS_MEDIA="$CONTAINER/Documents/R0lling/Media"
mkdir -p "$AS_DIR" "$DOCS_MEDIA"
echo "mkdir → exit $?"
cp "$SEED/R0lling/journal_v1.json" "$AS_DIR/journal_v1.json"
echo "seed-journal-copy → exit $?"
cp -R "$SEED/R0lling/Media/." "$DOCS_MEDIA/" 2>/dev/null
echo "seed-media-copy → exit $?"
python3 - "$AS_DIR/journal_v1.json" "$DOCS_MEDIA" <<'PYEOF'
import json, sys
j = json.load(open(sys.argv[1]))
entries = j.get("entries", [])
print(f"container journal entries: {len(entries)}")
ok = len(entries) == 1
for e in entries:
    att = e.get("attachments", [])
    print(f"source={e.get('source')} attachments={len(att)}")
    for a in att:
        import os
        p = os.path.join(sys.argv[2], a.get("relativePath", ""))
        exists = os.path.exists(p)
        soi_eoi = False
        if exists:
            b = open(p, "rb").read()
            soi_eoi = b[:2] == b"\xff\xd8" and b[-2:] == b"\xff\xd9"
        print(f"media exists={exists} SOI/EOI valid={soi_eoi}")
        ok = ok and exists and soi_eoi
print("SEED_READBACK:", "PASS" if ok else "FAIL")
sys.exit(0 if ok else 1)
PYEOF
echo "seed-readback → exit $?"

shot "$NARROW" journal  "$OUT/p10t6-journal-seeded-iphone17.png"
# terminate → reopen: seeded entry must still render (save→reopen at UI level)
xcrun simctl terminate "$NARROW" "$BUNDLE" >/dev/null 2>&1; echo "reopen-terminate → exit $?"
shot "$NARROW" journal  "$OUT/p10t6-journal-seeded-reopen-iphone17.png"
shot "$NARROW" assistant "$OUT/p10t6-assistant-iphone17.png"
shot "$NARROW" settings  "$OUT/p10t6-settings-iphone17.png"
shot "$NARROW" fitness   "$OUT/p10t6-fitness-iphone17.png"
shot "$NARROW" wellness  "$OUT/p10t6-wellness-iphone17.png"
shot "$NARROW" today     "$OUT/p10t6-today-iphone17.png"

# ---------- WIDE: iPhone 18 Pro Max ----------
reset_device "$WIDE"
shot "$WIDE" assistant "$OUT/p10t6-assistant-iphone18promax.png"
shot "$WIDE" settings  "$OUT/p10t6-settings-iphone18promax.png"
shot "$WIDE" journal   "$OUT/p10t6-journal-iphone18promax.png"
shot "$WIDE" fitness   "$OUT/p10t6-fitness-iphone18promax.png"
shot "$WIDE" wellness  "$OUT/p10t6-wellness-iphone18promax.png"
shot "$WIDE" today     "$OUT/p10t6-today-iphone18promax.png"

# Crash scan on both devices (R9: no silent crashes behind pretty screenshots)
for udid in "$NARROW" "$WIDE"; do
  xcrun simctl spawn "$udid" ls /Library/Logs/CrashReporter/ 2>/dev/null | grep -i r0lling
  echo "crash-scan $udid → exit $? (1 = no r0lling crash reports)"
done

echo "BATTERY_DONE"