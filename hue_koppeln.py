#!/usr/bin/env python3
"""Koppelt die Buzzer-Steuerung mit einer Philips Hue Bridge.

Aufruf: hue_koppeln.py <Adresse der Bridge> [Name der Zone]
Die Adresse (IP oder Hostname) steht in der Hue-App in den Einstellungen der Bridge.

Der Zugangsschlüssel wird im macOS-Schlüsselbund abgelegt und nicht ausgegeben.
Adresse, Zone und Prüfsumme des Zertifikats werden als Einstellungen gespeichert.
"""
import hashlib, http.client, json, ssl, subprocess, sys, time

KENNUNG = "local.buzzer-mac"
DIENST, KONTO = "buzzer-mac-hue", "hue-bridge"
WARTEZEIT = 60
# Die Bridge nutzt ein eigenes Zertifikat. Nach dem ersten Kontakt wird nur noch dieses akzeptiert.
KONTEXT = ssl.create_default_context()
KONTEXT.check_hostname = False
KONTEXT.verify_mode = ssl.CERT_NONE
pruefsumme = None


def anfrage(host, pfad, daten=None, schluessel=None):
    global pruefsumme
    v = http.client.HTTPSConnection(host, timeout=8, context=KONTEXT)
    try:
        v.connect()
        p = hashlib.sha256(v.sock.getpeercert(True)).hexdigest()
        if pruefsumme is None:
            pruefsumme = p
        elif p != pruefsumme:
            sys.exit("FEHLER: Das Zertifikat der Bridge hat sich während der Kopplung geändert.")
        kopf = {"hue-application-key": schluessel} if schluessel else {}
        v.request("POST" if daten else "GET", pfad, json.dumps(daten) if daten else None, kopf)
        return json.load(v.getresponse())
    finally:
        v.close()


def speichern(schluessel):
    # Übergabe per Standardeingabe, damit der Schlüssel nicht in der Prozessliste erscheint
    p = subprocess.run(["/usr/bin/security", "-i"], text=True, capture_output=True,
                       input=f'add-generic-password -U -s {DIENST} -a {KONTO} -T /usr/bin/security -w "{schluessel}"\n')
    gelesen = subprocess.run(["/usr/bin/security", "find-generic-password", "-s", DIENST, "-a", KONTO, "-w"],
                             text=True, capture_output=True).stdout.strip()
    return p.returncode == 0 and gelesen == schluessel


def einstellung(name, wert):
    subprocess.run(["/usr/bin/defaults", "write", KENNUNG, name, "-string", wert], check=True)


def main():
    if len(sys.argv) not in (2, 3) or sys.argv[1].startswith("-"):
        print(__doc__)
        return 2
    host, zone = sys.argv[1], sys.argv[2] if len(sys.argv) == 3 else None
    ende, letzter = time.monotonic() + WARTEZEIT, None
    print("Bitte jetzt die runde Taste an der Hue Bridge drücken.", flush=True)
    while time.monotonic() < ende:
        try:
            antwort = anfrage(host, "/api", {"devicetype": "buzzer#mac"})[0]
        except (OSError, ValueError, http.client.HTTPException) as f:
            antwort = {"error": {"description": f"Bridge nicht erreichbar: {type(f).__name__}"}}
        if "success" in antwort:
            schluessel = antwort["success"]["username"]
            if not speichern(schluessel):
                print("FEHLER beim Speichern im Schlüsselbund")
                return 1
            einstellung("hueBridge", host)
            einstellung("hueZertifikat", pruefsumme)
            print("Gekoppelt, Schlüssel im Schlüsselbund gespeichert.")
            zonen = [z["metadata"]["name"] for z in anfrage(host, "/clip/v2/resource/zone", schluessel=schluessel)["data"]]
            if zone in zonen:
                einstellung("hueZone", zone)
                print(f"Zone: {zone}")
            else:
                print("Vorhandene Zonen:", ", ".join(zonen) or "keine, bitte zuerst in der Hue-App anlegen")
                print(f'Zone festlegen mit: defaults write {KENNUNG} hueZone -string "Name der Zone"')
            return 0
        text = antwort["error"]["description"]
        if text != letzter:
            print(time.strftime("%H:%M:%S"), text, flush=True)
            letzter = text
        time.sleep(2)
    print("Wartezeit abgelaufen, nicht gekoppelt")
    return 1


if __name__ == "__main__":
    sys.exit(main())
