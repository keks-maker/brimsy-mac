#!/bin/sh
# Signiert Sparkle samt Autoupdate und Updater.app mit unserer Identität und
# hardened runtime, von innen nach außen. Die XPC-Dienste braucht nur eine
# Sandbox-App, sie fliegen raus. Ohne Zertifikat (CODE_SIGN_IDENTITY=-) wird
# ad hoc ohne runtime signiert.
set -eu
framework="$TARGET_BUILD_DIR/$FRAMEWORKS_FOLDER_PATH/Sparkle.framework"
[ -d "$framework" ] || exit 0
version="$framework/Versions/B"
rm -rf "$framework/XPCServices" "$version/XPCServices"

identity="${EXPANDED_CODE_SIGN_IDENTITY:-${CODE_SIGN_IDENTITY:--}}"
options="--options runtime"
stamp="--timestamp=none"
if [ "$identity" = "-" ]; then
  options=""
elif [ "${CONFIGURATION:-}" = "Release" ]; then
  stamp="--timestamp"
fi
sign() {
  # shellcheck disable=SC2086
  codesign --force --sign "$identity" $options $stamp --preserve-metadata=identifier "$1"
}
sign "$version/Updater.app"
sign "$version/Autoupdate"
sign "$framework"
