#!/bin/sh
set -e
cd "$(dirname "$0")"
A=Nimbo.app/Contents
mkdir -p "$A/MacOS"
for ARQ in arm64 x86_64; do
  swiftc -O -swift-version 5 -target $ARQ-apple-macosx15.0 src/*.swift -o "$A/MacOS/NotchCris-$ARQ"
done
lipo -create "$A/MacOS/NotchCris-arm64" "$A/MacOS/NotchCris-x86_64" -output "$A/MacOS/NotchCris"
rm "$A/MacOS/NotchCris-arm64" "$A/MacOS/NotchCris-x86_64"
cat > "$A/Info.plist" <<'FIN'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>NotchCris</string>
<key>CFBundleIdentifier</key><string>pe.cris.notchcris</string>
<key>CFBundleName</key><string>Nimbo</string>
<key>CFBundleDisplayName</key><string>Nimbo</string>
<key>CFBundleIconFile</key><string>Nimbo</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>LSUIElement</key><true/>
<key>LSMinimumSystemVersion</key><string>15.0</string>
<key>NSRemindersFullAccessUsageDescription</key><string>Nimbo muestra, crea y completa tus recordatorios.</string>
<key>NSAppleEventsUsageDescription</key><string>Nimbo muestra y controla la canción que suena, y sincroniza la nota "NotchCris" de Notas.</string>
</dict></plist>
FIN
mkdir -p "$A/Resources"
cp icono/Nimbo.icns "$A/Resources/"
codesign --force --sign - Nimbo.app
echo LISTO
