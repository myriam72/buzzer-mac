# buzzer-mac

Use a timeBuzzer® USB device as a control knob and status light for your Mac: Microsoft Teams, Philips Hue, calendar, messages and volume. No vendor software, account or cloud service required.

[Deutsche Anleitung](README.de.md)

| Input | In a Teams meeting | Otherwise |
|---|---|---|
| Press once | toggle microphone | minimize all windows, press again to restore |
| Press twice | switch on a Hue zone, turn to dim | same |
| Press three times | start or end an 8-hour Amphetamine session | same |
| Long press | hang up | run a macOS Shortcut |
| Turn | volume | volume |

| LED | Meaning |
|---|---|
| red / green | microphone muted / open |
| yellow | dimming mode |
| blue, pulsing | an event starts within 5 minutes |
| orange | unread message in WhatsApp or Apple Messages |
| pink | Amphetamine session active |
| white / violet (short) | action done / error |

## Requirements

macOS 14 or later, Xcode Command Line Tools (`xcode-select --install`), a timeBuzzer connected via USB. Teams, Hue, Amphetamine and WhatsApp are optional. Teams button labels are recognized in German and English.

## Installation

1. Download the project and open the folder in Terminal:

   ```bash
   git clone https://github.com/myriam72/buzzer-mac.git
   cd buzzer-mac
   ```

   Or choose "Code > Download ZIP" on GitHub, unpack the archive and change to the folder with `cd`.

2. Build the background app, install the LaunchAgent and start it:

   ```bash
   ./autostart.sh einrichten
   ```

3. Enable "Buzzer-Steuerung" under System Settings > Privacy & Security > Accessibility. macOS also asks for access to calendar, local network and automation (Amphetamine). Each permission is only needed for the respective function.

4. Optional: pair with Hue. Run the command, then press the button on the bridge:

   ```bash
   python3 hue_koppeln.py <bridge address> "<zone name>"
   ```

5. Change further settings and restart:

   ```bash
   launchctl kickstart -k gui/$UID/local.buzzer-mac
   ```

Remove the LaunchAgent with `./autostart.sh entfernen`. After code changes, run `./autostart.sh einrichten` again and renew the Accessibility permission, because it is bound to the signature of the app.

## Settings

Set with `defaults write local.buzzer-mac <name> <value>`:

| Name | Example | Meaning |
|---|---|---|
| `kurzbefehl` | `"My Shortcut"` | Shortcut for long press |
| `hueZone` | `"Office"` | name of the Hue zone |
| `amphetamineStunden` | `8` | session duration in hours |
| `kalender` | `-array "iCloud/Private" "Work/Calendar"` | calendars as account/name, available names are listed in the log. Default: all Exchange calendars |
| `farbeNachricht` | `-array 127 90 0` | LED color for messages (red, green, blue, 0 to 127 each) |

Exchange events only count if they have other attendees. In other calendars, every event with a time counts. All-day, cancelled and declined events are ignored. For messages, the apps must be in the Dock and show badges.

## Troubleshooting

- Log: `~/Library/Logs/buzzer-steuerung.log`. It contains calendar names, but no event or message content.
- Microphone, hang up or windows do not respond: remove "Buzzer-Steuerung" from the Accessibility list and add it again.
- Hue does not respond: check System Settings > Privacy & Security > Local Network. If the log reports a different certificate, run `hue_koppeln.py` again.
- Test without device: `swiftc -O steuerung.swift -o steuerung && ./steuerung --selbsttest`

The MIDI protocol is documented in [README.de.md](README.de.md#protokoll-des-geräts). Source comments and log output are in German.

## Privacy

Everything runs locally. The only network connection is the one to your own Hue Bridge. The Hue key is stored in the macOS keychain. For messages, only the badge counter in the Dock is read, never the content.

## Disclaimer

Independent project, not affiliated with or endorsed by the manufacturer of the timeBuzzer, Microsoft, Signify, Apple, WhatsApp or the developer of Amphetamine. All trademarks belong to their owners. Provided without warranty, see [LICENSE](LICENSE).
