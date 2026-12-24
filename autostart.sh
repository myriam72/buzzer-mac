#!/bin/zsh
# Baut die Hintergrund-App und richtet den Autostart ein.
# Aufruf: ./autostart.sh einrichten | entfernen
set -e
QUELLE=${0:A:h}
NAME=local.buzzer-mac
APP="$HOME/Applications/Buzzer-Steuerung.app"
AGENT="$HOME/Library/LaunchAgents/$NAME.plist"
LOG="$HOME/Library/Logs/buzzer-steuerung.log"

launchctl bootout "gui/$UID/$NAME" 2>/dev/null || true
if [[ $1 == entfernen ]]; then
  rm -f "$AGENT"; echo "Autostart entfernt, die App bleibt unter $APP"; exit 0
fi
[[ $1 == einrichten ]] || { echo "Aufruf: $0 einrichten | entfernen"; exit 2; }

mkdir -p "$APP/Contents/MacOS" "$HOME/Library/LaunchAgents" "$HOME/Library/Logs"
swiftc -O "$QUELLE/steuerung.swift" -o "$APP/Contents/MacOS/steuerung"
cp "$QUELLE/Info.plist" "$APP/Contents/Info.plist"
codesign --force --sign - --identifier "$NAME" "$APP"
cat > "$AGENT" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>Label</key><string>$NAME</string>
<key>ProgramArguments</key><array><string>$APP/Contents/MacOS/steuerung</string></array>
<key>RunAtLoad</key><true/>
<key>KeepAlive</key><dict><key>SuccessfulExit</key><false/></dict>
<key>ProcessType</key><string>Interactive</string>
<key>LimitLoadToSessionType</key><string>Aqua</string>
<key>StandardOutPath</key><string>$LOG</string>
<key>StandardErrorPath</key><string>$LOG</string>
</dict></plist>
P
plutil -lint -s "$AGENT"
# Die bisherige Freigabe gilt nicht für die neue Signatur, macOS fragt beim Start neu
tccutil reset Accessibility "$NAME" >/dev/null || true
tccutil reset Calendar "$NAME" >/dev/null || true
sleep 1
launchctl bootstrap "gui/$UID" "$AGENT"
echo "Autostart eingerichtet, Protokoll: $LOG"
