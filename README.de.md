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

- macOS 14 oder neuer
- Xcode Command Line Tools: `xcode-select --install`
- timeBuzzer per USB
- optional: Teams, Hue Bridge, [Amphetamine](https://apps.apple.com/app/amphetamine/id937984704), WhatsApp

Die Beschriftung des Mikrofonknopfs in Teams wird auf Deutsch und Englisch erkannt.

## Einrichtung

1. Projekt herunterladen und den Ordner im Terminal öffnen:

   ```bash
   git clone https://github.com/myriam72/buzzer-mac.git
   cd buzzer-mac
   ```

   Alternativ auf GitHub „Code > Download ZIP“ wählen, das Archiv entpacken und im Terminal mit `cd` in den Ordner wechseln.

2. Hintergrund-App bauen, Autostart einrichten und starten:

   ```bash
   ./autostart.sh einrichten
   ```

3. „Buzzer-Steuerung“ unter Systemeinstellungen > Datenschutz & Sicherheit > Bedienungshilfen aktivieren. macOS fragt außerdem nach Kalender, lokalem Netzwerk und Automation (Amphetamine). Jede Freigabe ist nur für die jeweilige Funktion nötig.

4. Optional Hue koppeln. Nach dem Aufruf die Taste an der Bridge drücken:

   ```bash
   python3 hue_koppeln.py <Adresse der Bridge> "<Name der Zone>"
   ```

5. Weitere Einstellungen setzen und die Steuerung neu starten:

   ```bash
   launchctl kickstart -k gui/$UID/local.buzzer-mac
   ```

Autostart entfernen: `./autostart.sh entfernen`. Nach Codeänderungen erneut `./autostart.sh einrichten` ausführen und die Freigabe für Bedienungshilfen neu erteilen, da sie an die Signatur der App gebunden ist.

## Einstellungen

Setzen mit `defaults write local.buzzer-mac <Name> <Wert>`:

| Name | Beispiel | Bedeutung |
|---|---|---|
| `kurzbefehl` | `"Mein Kurzbefehl"` | Kurzbefehl für langes Drücken |
| `hueZone` | `"Arbeitszimmer"` | Name der Hue-Zone |
| `amphetamineStunden` | `8` | Laufzeit der Sitzung |
| `kalender` | `-array "iCloud/Privat" "Firma/Kalender"` | berücksichtigte Kalender als Konto/Name, die verfügbaren Namen stehen im Protokoll. Ohne Angabe gelten alle Exchange-Kalender. |
| `farbeNachricht` | `-array 127 90 0` | LED-Farbe für Nachrichten (Rot, Grün, Blau, je 0 bis 127) |

`hueBridge` und `hueZertifikat` setzt `hue_koppeln.py`.

- Termine: Exchange-Termine zählen nur mit weiteren Teilnehmenden, in anderen Kalendern zählt jeder Termin mit Uhrzeit. Ganztägige, abgesagte und abgelehnte Termine werden ignoriert.
- Nachrichten: Die Programme müssen im Dock liegen und dort Kennzeichen anzeigen.

## Fehlersuche

- Protokoll: `~/Library/Logs/buzzer-steuerung.log`. Es enthält die Namen der Kalender, aber keine Termin- oder Nachrichteninhalte.
- Vor den folgenden Aufrufen kompilieren: `swiftc -O steuerung.swift -o steuerung`

| Aufruf | Funktion |
|---|---|
| `./steuerung --selbsttest` | Bedienlogik ohne Gerät prüfen, ändert kurz die Lautstärke |
| `./steuerung --dry-run` | Bedienung nur anzeigen, vorher die Hintergrund-App beenden |
| `./steuerung --teamstest` | im laufenden Meeting das Mikrofon zweimal umschalten |
| `./steuerung --huetest` | Hue-Zone schalten und dimmen |
| `./steuerung --fenstertest` | Fenster minimieren und wiederherstellen |
| `./steuerung --amphetaminetest` | Sitzung zweimal umschalten |

Meldet das Protokoll ein abweichendes Zertifikat der Hue Bridge, `hue_koppeln.py` erneut ausführen.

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
