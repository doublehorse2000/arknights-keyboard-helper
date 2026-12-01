#!/bin/zsh
set -euo pipefail
repo_dir=${0:A:h}

if (( $# > 1 )); then
  print -u2 "usage: ./build.sh [output.app]"
  exit 2
fi
app=${1:-"$repo_dir/dist/明日方舟键位助手.app"}
app=${app:a}
version=${ARKNIGHTS_KEYS_VERSION:-1.0.0}
if [[ ${app:t} != *.app ]]; then
  print -u2 "The output path must end in .app."
  exit 2
fi
if [[ ! "$version" =~ '^[0-9]+\.[0-9]+\.[0-9]+$' ]]; then
  print -u2 "ARKNIGHTS_KEYS_VERSION must be a numeric major.minor.patch version."
  exit 2
fi

cd "$repo_dir"
mkdir -p "${app:h}"
if ! mkdir "$app"; then
  print -u2 "Choose a new destination for the app bundle."
  exit 2
fi

built=false
trap 'if [[ $built == false ]]; then rm -r -- "$app"; fi' EXIT
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Resources/*.png "$app/Contents/Resources/"
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
    <key>CFBundleIdentifier</key><string>local.arknights.keys</string>
    <key>CFBundleName</key><string>明日方舟键位助手</string>
    <key>CFBundleDisplayName</key><string>明日方舟键位助手</string>
    <key>CFBundleExecutable</key><string>ArknightsKeys</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$version</string>
    <key>CFBundleVersion</key><string>$version</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>LSUIElement</key><true/>
    <key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
xcrun swiftc -swift-version 5 -O -target arm64-apple-macos14.0 \
  Sources/*.swift -o "$app/Contents/MacOS/ArknightsKeys"
codesign --force --sign - --identifier local.arknights.keys "$app"
codesign --verify --strict "$app"
built=true
printf 'Built %s\n' "$app"
