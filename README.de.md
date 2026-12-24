# buzzer-mac

Steuerung des Mac über den timeBuzzer®: Microsoft Teams, Philips Hue, Kalender, Nachrichten und Lautstärke. Hersteller-Software, Benutzerkonto und Cloud-Dienst sind nicht erforderlich.

## Bedienung

| Bedienung | Aktion |
|---|---|
| Einmal drücken | im Teams-Meeting Mikrofon umschalten, sonst alle Fenster minimieren (außer Vollbild), erneut drücken stellt sie wieder her |
| Zweimal drücken | Hue-Zone einschalten und Lichtmodus starten, im Lichtmodus: Zone ausschalten |
| Dreimal drücken | Amphetamine: Sitzung mit 8 Stunden starten, eine laufende Sitzung beenden |
| Lang drücken (ab 0,8 s) | im Teams-Anruf auflegen, sonst Kurzbefehl ausführen |
| Drehen | Lautstärke, im Lichtmodus Helligkeit der Hue-Zone |

| LED | Bedeutung |
|---|---|
| Rot / Grün | Mikrofon stumm / offen |
| Gelb | Lichtmodus, endet 8 s nach der letzten Bedienung |
| Blau, pulsierend | In höchstens 5 Minuten beginnt ein Termin |
| Orange | ungelesene Nachricht in WhatsApp oder Nachrichten |
| Pink | Amphetamine-Sitzung läuft |
| Weiß / Violett (kurz) | Aktion ausgeführt / Fehler |

Priorität der Daueranzeige: Lichtmodus, Meeting, Termin, Nachricht, Amphetamine.

## Voraussetzungen

- macOS 14 oder neuer, Apple Silicon oder Intel
- timeBuzzer per USB
- optional: Teams, Hue Bridge, [Amphetamine](https://apps.apple.com/app/amphetamine/id937984704), WhatsApp

Die Beschriftung des Mikrofonknopfs in Teams wird auf Deutsch und Englisch erkannt.

## Installation

1. Unter [Releases](https://github.com/myriam72/buzzer-mac/releases/latest) die Datei `Buzzer-Steuerung-….dmg` herunterladen und öffnen.
2. „Buzzer-Steuerung“ auf den Ordner „Programme“ ziehen und dort öffnen.
3. macOS blockiert den ersten Start, weil die App nicht von Apple beglaubigt (notarisiert) ist. Den Hinweis schließen, Systemeinstellungen > Datenschutz & Sicherheit öffnen, nach unten scrollen und „Dennoch öffnen“ wählen.
4. Im Einstellungsfenster die Freigabe für Bedienungshilfen öffnen und „Buzzer-Steuerung“ einschalten.
5. „Bei der Anmeldung starten“ einschalten und die gewünschten Funktionen einrichten.

Die Einstellungen öffnen sich beim Öffnen der App oder über das Drehregler-Symbol in der Menüleiste. Nach dem Schließen des Fensters läuft die Steuerung weiter.

Deinstallieren: „Bei der Anmeldung starten“ ausschalten, die App beenden und aus dem Ordner „Programme“ löschen.

## Einstellungen

| Einstellung | Bedeutung |
|---|---|
| Symbol in der Menüleiste | Anzeige des Drehregler-Symbols, kann ausgeschaltet werden |
| Lang drücken | Auswahl des Kurzbefehls |
| Dreimal drücken | Laufzeit der Amphetamine-Sitzung in Stunden |
| Philips Hue | „Koppeln“ wählen, die Taste an der Bridge drücken, danach Zone oder Raum auswählen. Die Adresse wird im lokalen Netzwerk gesucht und kann auch eingetragen werden. |
| Kalender | Erinnerung einschalten und Kalender auswählen |

macOS fragt bei der ersten Verwendung nach Kalender, lokalem Netzwerk und Automation (Amphetamine). Jede Freigabe ist nur für die jeweilige Funktion nötig.

- Termine: Exchange-Termine zählen nur mit weiteren Teilnehmenden, in anderen Kalendern zählt jeder Termin mit Uhrzeit. Ganztägige, abgesagte und abgelehnte Termine werden ignoriert.
- Nachrichten: Die Programme müssen im Dock liegen und dort Kennzeichen anzeigen.
- LED-Farbe für Nachrichten (Rot, Grün, Blau, je 0 bis 127): `defaults write local.buzzer-mac farbeNachricht -array 127 90 0`

## Fehlersuche

- Protokoll: „Protokoll öffnen“ im Einstellungsfenster (`~/Library/Logs/buzzer-mac.log`). Es enthält die Namen der Kalender, aber keine Termin- oder Nachrichteninhalte.
- Mikrofon, Auflegen oder Fenster reagieren nicht, zum Beispiel nach einer Aktualisierung: „Buzzer-Steuerung“ aus der Liste der Bedienungshilfen entfernen und neu hinzufügen. Die Freigabe ist an die Signatur der App gebunden.
- Hue reagiert nicht: Systemeinstellungen > Datenschutz & Sicherheit > Lokales Netzwerk prüfen. Bei einem geänderten Zertifikat die Bridge erneut koppeln.

## Selbst bauen

Erforderlich sind die Xcode Command Line Tools (`xcode-select --install`).

```bash
git clone https://github.com/myriam72/buzzer-mac.git
cd buzzer-mac
./bauen.sh
```

Das Skript erstellt App und DMG im Ordner `build`. Die Bedienlogik prüft `build/Buzzer-Steuerung.app/Contents/MacOS/steuerung --selbsttest`, dabei ändert sich kurz die Lautstärke.

## Protokoll des Geräts

Class-compliant USB-MIDI (Vendor-ID 0x16D0, Product-ID 0x1170), Control Change auf Kanal 12 (Statusbyte 0xBB). Ein Startbefehl ist nicht nötig.

| Controller | Richtung | Funktion | Werte |
|---|---|---|---|
| 70, 71, 72 | an das Gerät | LED links: Rot, Grün, Blau | 0 bis 127 |
| 73, 74, 75 | an das Gerät | LED Mitte: Rot, Grün, Blau | 0 bis 127 |
| 76, 77, 78 | an das Gerät | LED rechts: Rot, Grün, Blau | 0 bis 127 |
| 80 | vom Gerät | Drehposition, 20 Schritte pro Umdrehung | rechts +1, links -1, Überlauf zwischen 127 und 0 |
| 81 | vom Gerät | Berührung, etwa alle 1,5 s wiederholt | 0 = Hand aufgelegt, 127 = Hand entfernt |
| 82 | vom Gerät | Taste | 127 = gedrückt, 0 = losgelassen |

`buzzer.swift` ist ein Testprogramm dafür: `swiftc -O buzzer.swift -o buzzer`, danach zum Beispiel `./buzzer live 45` (Signale anzeigen) oder `./buzzer set 0 0 127` (LED-Farbe setzen).

Die Zuordnung der Controller stammt aus [assax11/buzzer_zep](https://github.com/assax11/buzzer_zep) und wurde am Gerät geprüft.

## Datenschutz

Die Verarbeitung erfolgt lokal. Eine Netzwerkverbindung besteht nur zur eigenen Hue Bridge, der Zugangsschlüssel liegt im macOS-Schlüsselbund.

## Hinweis

Unabhängiges Projekt ohne Verbindung zum Hersteller des timeBuzzer, zu Microsoft, Signify, Apple, WhatsApp oder dem Entwickler von Amphetamine. Alle Marken gehören ihren Inhabern. Nutzung ohne Gewähr, siehe [LICENSE](LICENSE).
