#!/bin/bash
# P6-T4 final assistant re-shoot (post banner-fix build) + one-shot Dynamic Type attempt.
# Back-to-back dark/light pairs per device keep the simulator status-bar clock identical
# between the pair (the earlier wide pair differed only by the clock minute — system UI).
# Dynamic Type: ONE attempt of `defaults write -g AppleTextSizeCategory AX5` per R11 budget;
# if the render is unchanged, the substitution (source audit) stands and the key is reverted.
set -u
export DEVELOPER_DIR=~/Downloads/Xcode.app/Contents/Developer
REPO=~/antigarvity/R0lling
APP="$REPO/Apps/R0llingApp/build-sim-p6t4/Debug-iphonesimulator/R0llingApp.app"
OUT="$REPO/docs/merge-evidence/P6-T4"
BUNDLE=com.personal.r0lling
NARROW=89677C83-B580-4766-8280-CBF2B51B3D47
WIDE=8230C729-ECB3-4CF7-AB88-35A36F10327F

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

for U in "$NARROW" "$WIDE"; do
  xcrun simctl boot "$U" 2>/dev/null || true
  xcrun simctl bootstatus "$U" -b >/dev/null 2>&1
  xcrun simctl install "$U" "$APP"
  echo "install $U → exit $?"
done

shot "$NARROW" assistant dark  "$OUT/g4-assistant-narrow-iphone17e-dark.png"
shot "$NARROW" assistant light "$OUT/g4-assistant-narrow-iphone17e-light.png"
shot "$WIDE"   assistant dark  "$OUT/g4-assistant-wide-iphone18promax-dark.png"
shot "$WIDE"   assistant light "$OUT/g4-assistant-wide-iphone18promax-light.png"

# One-shot Dynamic Type attempt (R11 budget: 1 try).
xcrun simctl spawn "$NARROW" defaults write -g AppleTextSizeCategory -string "AX5"
echo "DT trick: defaults write exit $?"
shot "$NARROW" assistant dark "$OUT/g4-dynamictype-ax5-attempt-narrow.png"
xcrun simctl spawn "$NARROW" defaults delete -g AppleTextSizeCategory
echo "DT trick: reverted exit $?"
echo "RESHOOT_DONE"