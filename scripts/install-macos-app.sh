#!/bin/bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"

if [[ ! -x .venv/bin/python ]]; then
    printf '%s\n' 'Narrator needs its Python virtual environment in .venv.' >&2
    exit 1
fi

destination="${1:-$HOME/Applications}/Narrator.app"
bundle_id=io.github.rahulprasath-s.Narrator
minimum_macos=13.0
if [[ -e "$destination" ]] &&
   [[ "$(/usr/bin/plutil -extract CFBundleIdentifier raw "$destination/Contents/Info.plist" 2>/dev/null)" != "$bundle_id" ]]; then
    printf 'A different app already exists at %s\n' "$destination" >&2
    exit 1
fi

npm run build

stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
app="$stage/Narrator.app"
contents="$app/Contents"
mkdir -p "$contents/MacOS" "$contents/Resources"

/usr/bin/plutil -create xml1 "$contents/Info.plist"
/usr/bin/plutil -insert CFBundleIdentifier -string "$bundle_id" "$contents/Info.plist"
/usr/bin/plutil -insert CFBundleName -string Narrator "$contents/Info.plist"
/usr/bin/plutil -insert CFBundleExecutable -string Narrator "$contents/Info.plist"
/usr/bin/plutil -insert CFBundlePackageType -string APPL "$contents/Info.plist"
/usr/bin/plutil -insert CFBundleIconFile -string Narrator.icns "$contents/Info.plist"
/usr/bin/plutil -insert LSMinimumSystemVersion -string "$minimum_macos" "$contents/Info.plist"
/usr/bin/plutil -insert NSHighResolutionCapable -bool YES "$contents/Info.plist"
/usr/bin/plutil -insert NarratorProjectPath -string "$root" "$contents/Info.plist"

/usr/bin/xcrun swift -module-cache-path "$stage/swift-cache" \
    scripts/macos-icon.swift frontend/public/favicon.svg "$stage/Narrator.iconset"
/usr/bin/iconutil -c icns "$stage/Narrator.iconset" -o "$contents/Resources/Narrator.icns"
/usr/bin/xcrun swiftc -target "$(uname -m)-apple-macos$minimum_macos" \
    -parse-as-library -module-cache-path "$stage/swift-cache" \
    native/NarratorApp.swift -o "$contents/MacOS/Narrator"
/usr/bin/codesign --force --sign - "$app"

mkdir -p "$(dirname "$destination")"
/usr/bin/ditto "$app" "$destination"
touch "$destination"
printf 'Installed %s\n' "$destination"
