#!/bin/bash
# P6-T4 G4 screenshot battery — VM substitution for manual QA (DEV-3).
# Devices: NARROW iPhone 17e, WIDE iPhone 18 Pro Max. Destinations: assistant (via the
# DEV-10 R0LLING_INITIAL_DESTINATION debug hook), settings. Appearances: dark + light
# (the app pins .preferredColorScheme(.dark) — light shots verify the pin, not assumed).
# R7: fresh simulator containers → dummy/empty data only; screenshots inspected after.
set -u
export DEVELOPER_DIR=~/Downloads/Xcode.app/Contents/Developer
REPO=~/antigarvity/R0lling
APP="$REPO/Apps/R0llingApp/build-sim-p6t4/Debug-iphonesimulator/R0llingApp.app"
OUT="$REPO/docs/merge-evidence/P6-T4"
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

shot() { # udid dest appearance outfile
  local udid=$1 dest=$2 appearance=$3 out=$4
  xcrun simctl ui "$udid" appearance "$appearance"
  xcrun simctl terminate "$udid" "$BUNDLE" 2>/dev/null || true
  xcrun simctl spawn "$udid" launchctl setenv R0LLING_INITIAL_DESTINATION "$dest"
  xcrun simctl launch "$udid" "$BUNDLE" >/dev/null
  sleep 7
  xcrun simctl io "$udid" screenshot "$out"
  echo "shot $(basename "$out") → exit $?"
}

boot_device "$NARROW"
shot "$NARROW" assistant dark   "$OUT/g4-assistant-narrow-iphone17e-dark.png"
shot "$NARROW" assistant light  "$OUT/g4-assistant-narrow-iphone17e-light.png"
shot "$NARROW" settings dark    "$OUT/g4-settings-narrow-iphone17e-dark.png"
shot "$NARROW" settings light   "$OUT/g4-settings-narrow-iphone17e-light.png"

boot_device "$WIDE"
shot "$WIDE" assistant dark   "$OUT/g4-assistant-wide-iphone18promax-dark.png"
shot "$WIDE" assistant light  "$OUT/g4-assistant-wide-iphone18promax-light.png"
shot "$WIDE" settings dark    "$OUT/g4-settings-wide-iphone18promax-dark.png"
shot "$WIDE" settings light   "$OUT/g4-settings-wide-iphone18promax-light.png"

echo "BATTERY_DONE"