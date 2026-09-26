#!/bin/zsh
# Kullanım: ./build.sh          -> dist/Gezgin.app
#           ./build.sh install  -> ayrıca /Applications içine kopyalar
set -e
cd "$(dirname "$0")"
APP="dist/Gezgin.app"
rm -rf dist build
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" build/Gezgin.iconset
cp Gezgin.swift IconGenerator.swift build/
swiftc -O build/Gezgin.swift -o "$APP/Contents/MacOS/Gezgin" -framework Cocoa -framework Quartz
swiftc build/IconGenerator.swift -o build/IconGenerator -framework Cocoa
build/IconGenerator build/icon-1024.png
for size in 16 32 128 256 512; do
	sips -z "$size" "$size" build/icon-1024.png --out "build/Gezgin.iconset/icon_${size}x${size}.png" >/dev/null
	double=$((size * 2))
	sips -z "$double" "$double" build/icon-1024.png --out "build/Gezgin.iconset/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns build/Gezgin.iconset -o "$APP/Contents/Resources/Gezgin.icns"
cp Info.plist "$APP/Contents/Info.plist"
codesign --force --sign - "$APP" >/dev/null
if [[ "$1" == "install" ]]; then
	rm -rf /Applications/Gezgin.app
	cp -R "$APP" /Applications/
	echo "Yüklendi: /Applications/Gezgin.app"
fi
echo "Hazır: $APP"
