#!/bin/bash
# UD-1-2 G4 screenshot battery — VM substitution for manual QA (DEV-3; P10-T5/UD-3 method).
# Devices: NARROW iPhone 17e, WIDE iPhone 18 Pro Max. Destinations: settings (§1 glasses
# section with the new «Οδηγίες σύνδεσης» button) + assistant (Greek capture UI strings),
# via the DEV-10 R0LLING_INITIAL_DESTINATION debug hook. Dark appearance (app pins dark).
# The instructions-sheet PRESENTATION needs a tap → headless-blocked (documented); this
# battery proves the entry point + localized assistant render on both devices.
set -u
export DEVELOPER_DIR=~/Downloads/Xcode.app/Contents/Developer
REPO=~/antigarvity/R0lling
APP="$REPO/build-sim-ud12/Debug-iphonesimulator/R0llingApp.app"
OUT="$REPO/docs/merge-evidence/UD-1-2"
BUNDLE=com.personal.r0lling
NARROW=89677C83-B580-4766-8280-CBF2B51B3D47
WIDE=8230C729-ECB3-4CF7-AB88-35A36F10327F

boot_device() {
  local udid=$1
  xcrun simctl boot "$udid" 2>/dev/null || true
  xcrun simctl bootstatus "$udid" -b >/dev/null 2>&1
  echo "boot $udid → exit $?"
  xcrun simctl install "$udid" "$APP"
  echo "install $udid → exit $?"
}

shot() { # udid dest outfile
  local udid=$1 dest=$2 out=$3
  xcrun simctl ui "$udid" appearance dark
  xcrun simctl terminate "$udid" "$BUNDLE" 2>/dev/null || true
  xcrun simctl spawn "$udid" launchctl setenv R0LLING_INITIAL_DESTINATION "$dest"
  xcrun simctl launch "$udid" "$BUNDLE" >/dev/null
  echo "launch $dest → exit $?"
  sleep 8
  xcrun simctl io "$udid" screenshot "$out"
  echo "shot $(basename "$out") → exit $?"
}

boot_device "$NARROW"
shot "$NARROW" settings  "$OUT/g4-settings-narrow-iphone17e-dark.png"
shot "$NARROW" assistant "$OUT/g4-assistant-narrow-iphone17e-dark.png"

boot_device "$WIDE"
shot "$WIDE" settings  "$OUT/g4-settings-wide-iphone18promax-dark.png"
shot "$WIDE" assistant "$OUT/g4-assistant-wide-iphone18promax-dark.png"

echo "BATTERY_DONE"