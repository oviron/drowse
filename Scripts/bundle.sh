#!/bin/bash
# Builds dist/Drowse.app and its archive. ARCHS="arm64" makes a faster build for this Mac only.
set -euo pipefail
cd "$(dirname "$0")/.."

version=$(sed -n 's/^public let drowseVersion = "\(.*\)"$/\1/p' Sources/DrowseCore/Support.swift)
flags=(-c release)
for arch in ${ARCHS:-arm64 x86_64}; do flags+=(--arch "$arch"); done
swift build "${flags[@]}" --product drowse
swift build "${flags[@]}" --product DrowseApp
products=$(swift build "${flags[@]}" --show-bin-path)

app=dist/Drowse.app
rm -rf dist
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" dist/Drowse.iconset
cp "$products/drowse" "$products/DrowseApp" "$app/Contents/MacOS/"
strip -x "$app/Contents/MacOS/drowse" "$app/Contents/MacOS/DrowseApp" 2>/dev/null
sed "s/VERSION/$version/" Packaging/Info.plist > "$app/Contents/Info.plist"
cp -R Localization/*.lproj LICENSE THIRD_PARTY_NOTICES.md "$app/Contents/Resources/"
for size in 16 32 128 256 512; do
    sips -z $size $size assets/icon-1024.png --out "dist/Drowse.iconset/icon_${size}x${size}.png" >/dev/null
    sips -z $((size * 2)) $((size * 2)) assets/icon-1024.png --out "dist/Drowse.iconset/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns dist/Drowse.iconset -o "$app/Contents/Resources/Drowse.icns"
rm -r dist/Drowse.iconset

# No Apple certificate: "-" signs the app for integrity only.
codesign --force --sign - --identifier io.github.oviron.drowse.service "$app/Contents/MacOS/drowse"
codesign --force --sign - "$app"
codesign --verify --strict --deep "$app"
ditto -c -k --keepParent "$app" "dist/Drowse-$version.zip"
(cd dist && shasum -a 256 "Drowse-$version.zip" > SHA256SUMS)
echo "dist/Drowse.app, version $version"
