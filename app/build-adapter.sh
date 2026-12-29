#!/bin/sh
# Baut MediaRemoteAdapter.framework (Vendor/mediaremote-adapter) in die App.
set -eu
src="$SRCROOT/Vendor/mediaremote-adapter"
fw="$TARGET_BUILD_DIR/$FRAMEWORKS_FOLDER_PATH/MediaRemoteAdapter.framework"
bin="$fw/Versions/A/MediaRemoteAdapter"
# Nur neu bauen, wenn sich etwas geändert hat.
if [ -f "$bin" ] && [ -z "$(find "$src" "$SRCROOT/build-adapter.sh" -type f -newer "$bin" | head -1)" ]; then exit 0; fi
rm -rf "$fw"
mkdir -p "$fw/Versions/A/Resources"
nice -n 15 xcrun clang -dynamiclib -arch arm64 -mmacosx-version-min=26.0 -O2 -fobjc-arc -fvisibility=default -w \
  -I "$src/include" -I "$src/src" \
  $(find "$src/src" -name '*.m' ! -name test.m) \
  -framework Foundation -framework AppKit -framework UniformTypeIdentifiers -framework MediaPlayer \
  -install_name "@rpath/MediaRemoteAdapter.framework/Versions/A/MediaRemoteAdapter" -o "$bin"
cat > "$fw/Versions/A/Resources/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>de.keks.brimsy.mediaremote-adapter</string>
<key>CFBundleExecutable</key><string>MediaRemoteAdapter</string>
<key>CFBundlePackageType</key><string>FMWK</string>
<key>CFBundleShortVersionString</key><string>0.9.1</string>
<key>CFBundleVersion</key><string>0.9.1</string>
</dict></plist>
PLIST
ln -s A "$fw/Versions/Current"
ln -s Versions/Current/MediaRemoteAdapter "$fw/MediaRemoteAdapter"
ln -s Versions/Current/Resources "$fw/Resources"
# Für die Notarisierung braucht ein Release den Zeitstempel von Apple.
identity="${EXPANDED_CODE_SIGN_IDENTITY:--}"
stamp=--timestamp=none
[ "$identity" != "-" ] && [ "${CONFIGURATION:-}" = "Release" ] && stamp=--timestamp
codesign --force --options runtime "$stamp" --sign "$identity" "$fw"
