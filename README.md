# buzzer-mac

Use a timeBuzzer® USB device as a control knob and status light for your Mac: Microsoft Teams, Philips Hue, calendar, messages and volume. No vendor software, account or cloud service required.

[Deutsche Anleitung](README.de.md) (complete setup guide)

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

## Quick start

```bash
./autostart.sh einrichten
```

This builds the background app, installs a LaunchAgent and starts it. Then allow "Buzzer-Steuerung" under System Settings > Privacy & Security > Accessibility. For Hue, pair once:

```bash
python3 hue_koppeln.py <bridge address> "<zone name>"
```

Run `./autostart.sh einrichten` again afterwards. To remove the LaunchAgent: `./autostart.sh entfernen`. The MIDI protocol and all settings are documented in [README.de.md](README.de.md). Source comments and log output are in German.

## Privacy

Everything runs locally. The only network connection is the one to your own Hue Bridge. The Hue key is stored in the macOS keychain. For messages, only the badge counter in the Dock is read, never the content.

## Disclaimer

Independent project, not affiliated with or endorsed by the manufacturer of the timeBuzzer, Microsoft, Signify, Apple, WhatsApp or the developer of Amphetamine. All trademarks belong to their owners. Provided without warranty, see [LICENSE](LICENSE).
