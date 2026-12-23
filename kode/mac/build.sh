#!/bin/bash
set -e
cd "$(dirname "$0")"; O=${KELUAR:-../build}; A="$O/Kupas Metadata.app"; W=$(mktemp -d)
rm -rf "$A"; mkdir -p "$A/Contents/MacOS" "$A/Contents/Resources"
for c in arm64 x86_64; do swiftc -O -swift-version 5 -parse-as-library -target $c-apple-macos13.0 App.swift PhotoCleaner.swift VideoCleaner.swift Updater.swift $UJI -o "$W/$c" & done; wait
lipo -create "$W/arm64" "$W/x86_64" -output "$A/Contents/MacOS/KupasMetadata"
cp icon.png "$W/i.png"; cp ../web/core.js ../web/bahasa.json gambar/*.png "$A/Contents/Resources/"; cp -R fonts "$A/Contents/Resources/fonts"
mkdir "$W/A.iconset"
for s in 16 32 128 256 512; do sips -z $s $s "$W/i.png" --out "$W/A.iconset/icon_${s}x$s.png" >/dev/null; d=$((s*2)); sips -z $d $d "$W/i.png" --out "$W/A.iconset/icon_${s}x$s@2x.png" >/dev/null; done
iconutil -c icns "$W/A.iconset" -o "$A/Contents/Resources/AppIcon.icns"
cat > "$A/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.bersihkan-metadata</string>
<key>CFBundleName</key><string>Kupas Metadata</string>
<key>ATSApplicationFontsPath</key><string>fonts</string>
<key>CFBundleExecutable</key><string>KupasMetadata</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>2.5.2</string>
<key>CFBundleVersion</key><string>9</string>
<key>LSMinimumSystemVersion</key><string>13.0</string>
<key>NSHighResolutionCapable</key><true/>
<key>CFBundleDocumentTypes</key><array><dict>
<key>CFBundleTypeRole</key><string>Viewer</string><key>LSHandlerRank</key><string>None</string>
<key>LSItemContentTypes</key><array><string>public.image</string><string>public.movie</string><string>org.matroska.mkv</string><string>org.webmproject.webm</string><string>public.audio</string><string>com.adobe.pdf</string><string>public.folder</string></array>
</dict></array>
<key>NSServices</key><array><dict>
<key>NSMessage</key><string>bersihkan</string><key>NSPortName</key><string>Kupas Metadata</string>
<key>NSMenuItem</key><dict><key>default</key><string>Bersihkan dengan Kupas Metadata</string></dict>
<key>NSRequiredContext</key><dict/>
<key>NSSendFileTypes</key><array><string>public.image</string><string>public.movie</string><string>org.matroska.mkv</string><string>org.webmproject.webm</string><string>public.audio</string><string>com.adobe.pdf</string></array>
</dict></array>
</dict></plist>
P
xattr -cr "$A"; codesign --force -s - "$A"; codesign --verify "$A"; rm -rf "$W"; du -sh "$A"
