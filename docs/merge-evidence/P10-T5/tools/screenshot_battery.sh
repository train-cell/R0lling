#!/bin/bash
# P10-T5 G4 screenshot battery — VM substitution for manual QA (DEV-3).
# Devices: NARROW iPhone 17e, WIDE iPhone 18 Pro Max (both erased → fresh R7 containers).
# Destinations: assistant, settings, journal (DEV-10 R0LLING_INITIAL_DESTINATION hook).
# Appearances: dark + light (app pins .preferredColorScheme(.dark) — light shots verify
# the pin by pixel identity, not assumed). Plus ONE headless Dynamic Type AX5 attempt
# (R11 budget; P6-T4 precedent: no-op) on the narrow assistant.
# R7: fresh containers → dummy/empty state only; screenshots inspected after capture.
set -u
export DEVELOPER_DIR=~/Downloads/Xcode.app/Contents/Developer
REPO=~/antigarvity/R0lling
APP="$REPO/Apps/R0llingApp/build-sim-p10t5/Debug-iphonesimulator/R0llingApp.app"
OUT="$REPO/docs/merge-evidence/P10-T5"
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
  echo "launch $dest/$appearance → exit $?"
  sleep 7
  xcrun simctl io "$udid" screenshot "$out"
  echo "shot $(basename "$out") → exit $?"
}

boot_device "$NARROW"
shot "$NARROW" assistant dark   "$OUT/g4-assistant-narrow-iphone17e-dark.png"
shot "$NARROW" assistant light  "$OUT/g4-assistant-narrow-iphone17e-light.png"
shot "$NARROW" settings dark    "$OUT/g4-settings-narrow-iphone17e-dark.png"
shot "$NARROW" settings light   "$OUT/g4-settings-narrow-iphone17e-light.png"
shot "$NARROW" journal dark     "$OUT/g4-journal-narrow-iphone17e-dark.png"
shot "$NARROW" journal light    "$OUT/g4-journal-narrow-iphone17e-light.png"

# ONE headless Dynamic Type attempt (R11): AX5 via defaults, relaunch, shoot, revert.
xcrun simctl ui "$NARROW" appearance dark
xcrun simctl spawn "$NARROW" defaults write -g AppleTextSizeCategory -string AX5
echo "DT-write → exit $?"
xcrun simctl terminate "$NARROW" "$BUNDLE" 2>/dev/null || true
xcrun simctl spawn "$NARROW" launchctl setenv R0LLING_INITIAL_DESTINATION assistant
xcrun simctl launch "$NARROW" "$BUNDLE" >/dev/null
echo "DT-launch → exit $?"
sleep 7
xcrun simctl io "$NARROW" screenshot "$OUT/g4-dynamictype-ax5-attempt-narrow.png"
echo "shot dt-attempt → exit $?"
xcrun simctl spawn "$NARROW" defaults delete -g AppleTextSizeCategory
echo "DT-revert → exit $?"

boot_device "$WIDE"
shot "$WIDE" assistant dark   "$OUT/g4-assistant-wide-iphone18promax-dark.png"
shot "$WIDE" assistant light  "$OUT/g4-assistant-wide-iphone18promax-light.png"
shot "$WIDE" settings dark    "$OUT/g4-settings-wide-iphone18promax-dark.png"
shot "$WIDE" settings light   "$OUT/g4-settings-wide-iphone18promax-light.png"
shot "$WIDE" journal dark     "$OUT/g4-journal-wide-iphone18promax-dark.png"
shot "$WIDE" journal light    "$OUT/g4-journal-wide-iphone18promax-light.png"

echo "BATTERY_DONE"