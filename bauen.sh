#!/bin/zsh
# Baut build/Buzzer-Steuerung.app und das DMG für Apple Silicon und Intel.
set -e
cd ${0:A:h}
APP=build/Buzzer-Steuerung.app
VERSION=$(plutil -extract CFBundleShortVersionString raw Info.plist)
rm -rf build && mkdir -p $APP/Contents/MacOS $APP/Contents/Resources build/AppIcon.iconset build/dmg
for a in arm64 x86_64; do
  swiftc -O -swift-version 5 -target $a-apple-macos14.0 main.swift Oberflaeche.swift -o build/steuerung-$a &
done
swiftc symbol.swift -o build/symbol && build/symbol build/AppIcon.iconset && iconutil -c icns build/AppIcon.iconset -o $APP/Contents/Resources/AppIcon.icns
wait
lipo -create build/steuerung-arm64 build/steuerung-x86_64 -output $APP/Contents/MacOS/steuerung
cp Info.plist $APP/Contents/
codesign --force --sign - --identifier local.buzzer-mac $APP
cp -R $APP dmg/*.txt build/dmg/ && ln -s /Applications build/dmg/Programme
hdiutil create -quiet -fs HFS+ -format UDZO -volname "Buzzer-Steuerung" -srcfolder build/dmg build/Buzzer-Steuerung-$VERSION.dmg
rm -rf build/dmg build/AppIcon.iconset build/symbol build/steuerung-*
echo "Fertig: $APP und build/Buzzer-Steuerung-$VERSION.dmg"
