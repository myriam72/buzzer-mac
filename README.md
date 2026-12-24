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

macOS 14 or later (Apple Silicon or Intel) and a timeBuzzer connected via USB. Teams, Hue, Amphetamine and WhatsApp are optional. Teams button labels are recognized in German and English.

## Installation

1. Download `Buzzer-Steuerung-….dmg` from [Releases](https://github.com/myriam72/buzzer-mac/releases/latest) and open it.
2. Drag "Buzzer-Steuerung" onto the "Applications" folder and open it there.
3. macOS blocks the first start because the app is not notarized by Apple. Close the message, open System Settings > Privacy & Security, scroll down and click "Open Anyway".
4. In the settings window, open the Accessibility permission and switch on "Buzzer-Steuerung".
5. Switch on "Start at login" and set up the functions you want.

The settings appear when you open the app or via the dial symbol in the menu bar. The app keeps running after you close the window. To uninstall, switch off "Start at login", quit the app and delete it from "Applications".

## Settings

- **Menu bar icon:** can be hidden
- **Long press:** choose a Shortcut
- **Press three times:** duration of the Amphetamine session in hours
- **Philips Hue:** click "Pair", press the button on the bridge, then choose a zone or room
- **Calendar:** switch on the reminder and choose calendars

Exchange events only count if they have other attendees. In other calendars, every event with a time counts. All-day, cancelled and declined events are ignored. For messages, the apps must be in the Dock and show badges.

## Troubleshooting

- Log: choose "Open log" in the settings window. It contains calendar names, but no event or message content.
- Microphone, hang up or windows do not respond, for example after an update: remove "Buzzer-Steuerung" from the Accessibility list and add it again.
- Hue does not respond: check System Settings > Privacy & Security > Local Network. If the certificate has changed, pair the bridge again.

## Build from source

Requires the Xcode Command Line Tools (`xcode-select --install`).

```bash
git clone https://github.com/myriam72/buzzer-mac.git
cd buzzer-mac
./bauen.sh
```

App and DMG are created in `build`. The MIDI protocol is documented in [README.de.md](README.de.md#protokoll-des-geräts). Source comments and log output are in German.

## Privacy

Everything runs locally. The only network connection is the one to your own Hue Bridge. The Hue key is stored in the macOS keychain. For messages, only the badge counter in the Dock is read, never the content.

## Disclaimer

Independent project, not affiliated with or endorsed by the manufacturer of the timeBuzzer, Microsoft, Signify, Apple, WhatsApp or the developer of Amphetamine. All trademarks belong to their owners. Provided without warranty, see [LICENSE](LICENSE).
