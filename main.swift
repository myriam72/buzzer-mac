// Steuerung des Mac über den timeBuzzer (USB-MIDI). Protokoll: siehe README.md
import AppKit
import AudioToolbox
import CoreAudio
import CoreMIDI
import CryptoKit
import EventKit
import IOKit.pwr_mgt

// MARK: Konfiguration
let kennung = "local.buzzer-mac"
/// Persönliche Einstellungen, änderbar im Einstellungsfenster
let einstellungen = (Bundle.main.bundleIdentifier == kennung ? nil : UserDefaults(suiteName: kennung)) ?? .standard
func einstellung(_ name: String) -> String? {
    let w = einstellungen.string(forKey: name)?.trimmingCharacters(in: .whitespacesAndNewlines)
    return w?.isEmpty == false ? w : nil
}
var kurzbefehlLang: String? { einstellung("kurzbefehl") }
var hueBridge: String? { einstellung("hueBridge") }
var hueZertifikat: String? { einstellung("hueZertifikat") }  // SHA-256, wird bei der Kopplung gespeichert
var hueZone: String { einstellung("hueZone") ?? "" }         // Name einer Zone oder eines Raums
var hueEingerichtet: Bool { hueBridge != nil && hueZertifikat != nil && !hueZone.isEmpty }
var kalenderAktiv: Bool { einstellungen.bool(forKey: "kalenderAktiv") }
let mindestHelligkeit = 10.0, ersatzHelligkeit = 80.0  // gilt nur beim Einschalten
var amphetamineStunden: Int { max(1, Int(einstellung("amphetamineStunden") ?? "") ?? 8) }
let meetingVorlauf = 300.0      // Sekunden vor Beginn, ab denen die LED blau pulsiert
let dimmenProSchritt = 5.0  // Prozentpunkte, eine Umdrehung hat 20 Schritte
let lichtmodusDauer = 8.0   // Sekunden nach der letzten Bedienung bis zurück zur Lautstärke
let lautstaerkeProSchritt: Float = 0.02
let langAb = 0.8            // Sekunden bis zum langen Druck
let mehrfachBis = 0.35      // maximale Pause zwischen mehreren Drücken
let teamsBundle = "com.microsoft.teams2"

let testlauf = CommandLine.arguments.contains("--dry-run") || CommandLine.arguments.contains("--bild")
let protokoll = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/buzzer-mac.log")
// Als App gestartet: Protokoll in eine Datei schreiben, ab 1 MB neu beginnen
if Bundle.main.bundleIdentifier == kennung && CommandLine.arguments.allSatisfy({ !$0.hasPrefix("--") }) {
    let groesse = (try? FileManager.default.attributesOfItem(atPath: protokoll.path)[.size] as? Int) ?? 0
    freopen(protokoll.path, groesse > 1_000_000 ? "w" : "a", stdout)
}
setvbuf(stdout, nil, _IOLBF, 0)
func log(_ s: String) {
    let f = DateFormatter(); f.dateFormat = "HH:mm:ss"
    print("\(f.string(from: Date()))  \(s)")
}

// MARK: MIDI
var client = MIDIClientRef(), eingang = MIDIPortRef(), ausgang = MIDIPortRef()
var quelle: MIDIEndpointRef = 0, ziel: MIDIEndpointRef = 0
var letztesSignal = Date.distantPast

func midiName(_ o: MIDIObjectRef) -> String {
    var s: Unmanaged<CFString>?
    MIDIObjectGetStringProperty(o, kMIDIPropertyDisplayName, &s)
    return (s?.takeRetainedValue() as String?) ?? ""
}

func verbinden() {
    if quelle != 0 { MIDIPortDisconnectSource(eingang, quelle) }
    quelle = (0..<MIDIGetNumberOfSources()).map { MIDIGetSource($0) }.first { midiName($0).contains("timeBuzzer") } ?? 0
    ziel = (0..<MIDIGetNumberOfDestinations()).map { MIDIGetDestination($0) }.first { midiName($0).contains("timeBuzzer") } ?? 0
    if quelle != 0 { MIDIPortConnectSource(eingang, quelle, nil) }
}

func led(_ r: UInt8, _ g: UInt8, _ b: UInt8) {
    guard ziel != 0, !testlauf else { return }
    for segment in 0..<3 {
        for (i, wert) in [r, g, b].enumerated() {
            var liste = MIDIPacketList()
            let p = MIDIPacketListInit(&liste)
            _ = MIDIPacketListAdd(&liste, MemoryLayout<MIDIPacketList>.size, p, 0, 3, [0xBB, UInt8(70 + segment * 3 + i), wert])
            MIDISend(ausgang, ziel, &liste)
        }
    }
}

var lichtmodus = false
var lichtTimer: DispatchWorkItem?
enum Mikrofon { case keinMeeting, stumm, offen }
var mikrofon = Mikrofon.keinMeeting
var meldungAktiv = false

var amphetamineAktiv = false
var meetingBald = false
var nachrichtUngelesen = false

/// Farbton über die Einstellung "farbeNachricht" (drei Zahlen von 0 bis 127) anpassbar.
func ledNachricht() {
    let f = (einstellungen.array(forKey: "farbeNachricht") ?? []).compactMap { Int("\($0)") }.map { UInt8(max(0, min(127, $0))) }
    if f.count == 3 { led(f[0], f[1], f[2]) } else { led(127, 90, 0) }
}

/// Helligkeit aus der Uhrzeit, eine Periode dauert 2 s. Ein Zeitgeber ruft grundfarbe() dafür alle 0,1 s auf.
func ledPuls() {
    let phase = Date().timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 2) / 2
    let anteil: Double = 0.5 - 0.5 * cos(phase * 2 * Double.pi)
    led(0, 0, UInt8(12 + 115 * anteil))
}

/// Daueranzeige: gelb im Lichtmodus, im Meeting rot (stumm) oder grün (offen), blau pulsierend vor einem Meeting, orange bei ungelesenen Nachrichten, pink bei laufender Amphetamine-Sitzung, sonst aus.
func grundfarbe() {
    if meldungAktiv { return }
    if lichtmodus { return led(127, 110, 0) }
    switch mikrofon {
    case .stumm: led(127, 0, 0)
    case .offen: led(0, 127, 0)
    case .keinMeeting: if meetingBald { ledPuls() } else if nachrichtUngelesen { ledNachricht() } else if amphetamineAktiv { led(127, 25, 85) } else { led(0, 0, 0) }
    }
}

/// Aktiviert den Lichtmodus oder verlängert ihn. Danach regelt Drehen wieder die Lautstärke.
func lichtmodusStarten() {
    if !lichtmodus { log("Lichtmodus an") }
    lichtmodus = true; grundfarbe(); lichtTimer?.cancel()
    let t = DispatchWorkItem { lichtmodus = false; grundfarbe(); log("Lichtmodus aus, Drehen regelt die Lautstärke") }
    lichtTimer = t
    DispatchQueue.main.asyncAfter(deadline: .now() + lichtmodusDauer, execute: t)
}

/// Kurze Meldung: weiß für ausgeführt, violett für Fehler. Rot und Grün bleiben dem Mikrofon vorbehalten.
func rueckmeldung(_ ok: Bool) {
    meldungAktiv = true
    if ok { led(127, 127, 127) } else { led(127, 0, 127) }
    DispatchQueue.main.asyncAfter(deadline: .now() + (ok ? 0.3 : 1.5)) { meldungAktiv = false; grundfarbe() }
}

// MARK: Lautstärke
func ausgabegeraet() -> AudioDeviceID {
    var id = AudioDeviceID(0), groesse = UInt32(MemoryLayout<AudioDeviceID>.size)
    var a = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                       mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &groesse, &id)
    return id
}
var lautAdresse = AudioObjectPropertyAddress(mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
                                             mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
func lautstaerke() -> Float? {
    var v = Float32(0), groesse = UInt32(MemoryLayout<Float32>.size)
    return AudioObjectGetPropertyData(ausgabegeraet(), &lautAdresse, 0, nil, &groesse, &v) == 0 ? v : nil
}
func setzeLautstaerke(_ v: Float) -> Bool {
    var w = Float32(min(1, max(0, v)))
    return AudioObjectSetPropertyData(ausgabegeraet(), &lautAdresse, 0, nil, UInt32(MemoryLayout<Float32>.size), &w) == 0
}

/// Sendet die Lautstärketaste mit Umschalt+Option: feine Stufen von 1/64, macOS blendet die Lautstärke ein.
/// Benötigt die Freigabe für Bedienungshilfen.
func lautstaerketaste(lauter: Bool) {
    let taste = lauter ? 0 : 1  // NX_KEYTYPE_SOUND_UP, NX_KEYTYPE_SOUND_DOWN
    for zustand in [0xA, 0xB] { // gedrückt, losgelassen
        let flags = NSEvent.ModifierFlags(rawValue: UInt(zustand << 8)).union([.shift, .option])
        NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
                           context: nil, subtype: 8, data1: (taste << 16) | (zustand << 8), data2: -1)?
            .cgEvent?.post(tap: .cghidEventTap)
    }
}

// MARK: Aktionen
/// Führt einen AppleScript-Befehl für Amphetamine aus. macOS fragt beim ersten Mal nach der Freigabe für Automation.
func amphetamine(_ befehl: String, _ fertig: @escaping (String?, String) -> Void) {
    guard NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.if.Amphetamine") != nil else { return fertig(nil, "Programm nicht installiert") }
    let p = Process(), aus = Pipe(), err = Pipe()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
    p.arguments = ["-e", "tell application \"Amphetamine\"\n\(befehl)\nend tell"]
    p.standardOutput = aus; p.standardError = err
    p.terminationHandler = { q in
        func text(_ r: Pipe) -> String {
            (String(data: r.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let a = text(aus), e = text(err)
        DispatchQueue.main.async { fertig(q.terminationStatus == 0 ? a : nil, e) }
    }
    do { try p.run() } catch { fertig(nil, error.localizedDescription) }
}

/// Beendet eine laufende Sitzung, sonst startet eine neue mit fester Laufzeit. Meldet, ob danach eine Sitzung läuft.
func amphetamineUmschalten(_ fertig: ((Bool, Bool) -> Void)? = nil) {
    amphetamine("return session is active") { aktiv, fehler in
        guard let aktiv else { log("Amphetamine: kein Zugriff \(fehler)"); rueckmeldung(false); fertig?(false, false); return }
        if aktiv != "true" { return amphetamineStarten { fertig?($0, true) } }
        amphetamine("end session\nreturn session is active") { danach, fehler in
            let ok = danach == "false"
            log(ok ? "Amphetamine: Sitzung beendet" : "Amphetamine: Beenden fehlgeschlagen \(fehler)")
            rueckmeldung(ok); fertig?(ok, !ok)
        }
    }
}

/// Startet eine Sitzung mit fester Laufzeit.
func amphetamineStarten(_ fertig: ((Bool) -> Void)? = nil) {
    // Amphetamine verlangt alle drei Angaben, die Einstellung zum Ruhezustand des Bildschirms bleibt erhalten
    let start = "set d to display sleep allowed\nstart new session with options {duration:\(amphetamineStunden), interval:hours, displaySleepAllowed:d}"
    amphetamine(start) { _, fehler in
        amphetamine("return session time remaining") { rest, _ in
            let sekunden = Int(rest ?? "") ?? -3
            let ok = abs(sekunden - amphetamineStunden * 3600) < 120
            log(ok ? "Amphetamine: Sitzung mit \(amphetamineStunden) Stunden gestartet" : "Amphetamine: Start fehlgeschlagen \(fehler)")
            rueckmeldung(ok); fertig?(ok)
        }
    }
}

func kurzbefehl(_ name: String) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
    p.arguments = ["run", name]
    // Ausgaben des Kurzbefehls gehören nicht ins Protokoll
    p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
    p.terminationHandler = { q in
        DispatchQueue.main.async {
            log("Kurzbefehl \(name): \(q.terminationStatus == 0 ? "ausgeführt" : "fehlgeschlagen")")
            rueckmeldung(q.terminationStatus == 0)
        }
    }
    do { try p.run() } catch { log("Kurzbefehl \(name): \(error.localizedDescription)"); rueckmeldung(false) }
}

func axWert(_ e: AXUIElement, _ name: String) -> AnyObject? {
    var v: AnyObject?
    return AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success ? v : nil
}

let kennungMikrofon = "microphone-button", kennungAuflegen = "hangup-button"

/// Sucht einen Knopf im Meetingfenster über seine sprachunabhängige Kennung.
func teamsKnopf(_ kennung: String, _ e: AXUIElement, _ tiefe: Int = 0) -> AXUIElement? {
    if axWert(e, "AXDOMIdentifier") as? String == kennung { return e }
    guard tiefe < 60 else { return nil }
    for kind in axWert(e, "AXChildren") as? [AXUIElement] ?? [] {
        if let k = teamsKnopf(kennung, kind, tiefe + 1) { return k }
    }
    return nil
}

/// Betätigt den Mikrofonknopf in Teams, ohne das Fenster zu wechseln, und prüft den neuen Zustand.
func teamsStumm(letzterVersuch: Bool = false, _ fertig: ((Bool) -> Void)? = nil) {
    func ende(_ ok: Bool, _ text: String) { log("Teams: \(text)"); if !ok { rueckmeldung(false) }; fertig?(ok) }
    guard AXIsProcessTrusted() else { return ende(false, "Freigabe für Bedienungshilfen fehlt") }
    guard let teams = NSRunningApplication.runningApplications(withBundleIdentifier: teamsBundle).first else {
        return ende(false, "nicht gestartet")
    }
    let app = AXUIElementCreateApplication(teams.processIdentifier)
    AXUIElementSetMessagingTimeout(app, 1)
    let fenster = axWert(app, "AXWindows") as? [AXUIElement] ?? []
    guard let knopf = fenster.lazy.compactMap({ teamsKnopf(kennungMikrofon, $0) }).first else {
        if letzterVersuch { return ende(false, "kein laufendes Meeting gefunden") }
        // Teams stellt seine Bedienelemente erst nach dieser Anforderung bereit
        AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { teamsStumm(letzterVersuch: true, fertig) }
        return
    }
    let vorher = axWert(knopf, "AXTitle") as? String ?? ""
    guard AXUIElementPerformAction(knopf, "AXPress" as CFString) == .success else {
        return ende(false, "Mikrofonknopf reagiert nicht")
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
        mikrofonPruefen()
        let neu = fenster.lazy.compactMap({ teamsKnopf(kennungMikrofon, $0) }).first.flatMap { axWert($0, "AXTitle") as? String } ?? ""
        ende(!neu.isEmpty && neu != vorher, neu == vorher ? "Zustand unverändert" : "umgeschaltet, Knopf zeigt jetzt \"\(neu)\"")
    }
}

func knopfImMeeting(_ kennung: String) -> AXUIElement? {
    guard AXIsProcessTrusted(),
          let teams = NSRunningApplication.runningApplications(withBundleIdentifier: teamsBundle).first else { return nil }
    let app = AXUIElementCreateApplication(teams.processIdentifier)
    AXUIElementSetMessagingTimeout(app, 1)
    return (axWert(app, "AXWindows") as? [AXUIElement] ?? []).lazy.compactMap { teamsKnopf(kennung, $0) }.first
}

/// Sucht unter den aktiven Energiesparsperren aller Programme nach einem passenden Namen.
func energiesparsperre(_ passt: (String) -> Bool) -> Bool {
    var liste: Unmanaged<CFDictionary>?
    guard IOPMCopyAssertionsByProcess(&liste) == kIOReturnSuccess,
          let prozesse = liste?.takeRetainedValue() as? [NSNumber: [[String: Any]]] else { return false }
    return prozesse.values.joined().contains { passt($0["AssertName"] as? String ?? "") }
}

/// Amphetamine hält während jeder Sitzung eine Energiesparsperre, unabhängig davon, wie die Sitzung gestartet wurde.
func amphetaminePruefen() {
    let neu = energiesparsperre { $0.hasPrefix("Amphetamine (") }
    guard neu != amphetamineAktiv else { return }
    amphetamineAktiv = neu
    log("Amphetamine: \(neu ? "Sitzung aktiv (pink)" : "keine Sitzung")")
    grundfarbe()
}

let nachrichtenProgramme = ["net.whatsapp.WhatsApp", "com.apple.MobileSMS"]
let dockWarteschlange = DispatchQueue(label: "dock")

/// Liest die Zähler an den Programmsymbolen im Dock. Nachrichteninhalte werden nicht gelesen.
func dockZaehler() -> [String: String] {
    guard AXIsProcessTrusted(), let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else { return [:] }
    let app = AXUIElementCreateApplication(dock.processIdentifier)
    AXUIElementSetMessagingTimeout(app, 1)
    var zaehler: [String: String] = [:]
    for liste in axWert(app, "AXChildren") as? [AXUIElement] ?? [] {
        for symbol in axWert(liste, "AXChildren") as? [AXUIElement] ?? [] {
            guard let z = axWert(symbol, "AXStatusLabel") as? String, !z.isEmpty,
                  let url = axWert(symbol, "AXURL") as? URL, let kennung = Bundle(url: url)?.bundleIdentifier else { continue }
            zaehler[kennung] = z
        }
    }
    return zaehler
}

func istUngelesen(_ zaehler: [String: String]) -> Bool { nachrichtenProgramme.contains { zaehler[$0] != nil } }

func nachrichtenPruefen() {
    dockWarteschlange.async {
        let neu = istUngelesen(dockZaehler())
        DispatchQueue.main.async {
            guard neu != nachrichtUngelesen else { return }
            nachrichtUngelesen = neu
            log(neu ? "Nachrichten: ungelesen (orange)" : "Nachrichten: alles gelesen")
            grundfarbe()
        }
    }
}

let kalender = EKEventStore()
let kalenderWarteschlange = DispatchQueue(label: "kalender")

/// Exchange-Termine zählen nur mit weiteren Teilnehmenden, damit eigene Blocker keinen Hinweis auslösen.
/// In privaten Kalendern zählt jeder Termin mit Uhrzeit.
func istMeeting(ganztaegig: Bool, abgesagt: Bool, abgelehnt: Bool, teilnehmende: Bool, exchange: Bool) -> Bool {
    !ganztaegig && !abgesagt && !abgelehnt && (teilnehmende || !exchange)
}

func kalendername(_ k: EKCalendar) -> String { "\(k.source?.title ?? "?")/\(k.title)" }

/// Auswahl über die Einstellung "kalender" (Liste aus Konto/Name). Ohne Einstellung gelten alle außer Geburtstagen und Abonnements.
func relevanteKalender() -> [EKCalendar] {
    let alle = kalender.calendars(for: .event)
    guard let auswahl = einstellungen.stringArray(forKey: "kalender") else { return alle.filter { $0.type != .birthday && $0.type != .subscription } }
    return alle.filter { auswahl.contains(kalendername($0)) }
}

func stehtBevor(_ beginn: Date, _ jetzt: Date) -> Bool {
    let rest = beginn.timeIntervalSince(jetzt)
    return rest > 0 && rest <= meetingVorlauf
}

func meetings(_ von: Date, _ bis: Date) -> [EKEvent] {
    let auswahl = relevanteKalender()
    if auswahl.isEmpty { return [] }  // eine leere Liste würde EventKit als "alle Kalender" auslegen
    return kalender.events(matching: kalender.predicateForEvents(withStart: von, end: bis, calendars: auswahl)).filter { e in
        let personen = e.attendees ?? []
        return istMeeting(ganztaegig: e.isAllDay, abgesagt: e.status == .canceled,
                          abgelehnt: personen.contains { $0.isCurrentUser && $0.participantStatus == .declined },
                          teilnehmende: personen.contains { !$0.isCurrentUser }, exchange: e.calendar.source?.sourceType == .exchange)
    }
}

func meetingPruefen() {
    guard kalenderAktiv, EKEventStore.authorizationStatus(for: .event) == .fullAccess else {
        if meetingBald { meetingBald = false; grundfarbe() }
        return
    }
    kalenderWarteschlange.async {
        let jetzt = Date()
        let neu = meetings(jetzt, jetzt.addingTimeInterval(meetingVorlauf + 60)).contains { stehtBevor($0.startDate, jetzt) }
        DispatchQueue.main.async {
            guard neu != meetingBald else { return }
            meetingBald = neu
            log(neu ? "Kalender: Meeting beginnt in höchstens \(Int(meetingVorlauf / 60)) Minuten (blau)" : "Kalender: Hinweis auf Meeting beendet")
            grundfarbe()
        }
    }
}

/// Fragt die Freigabe an und protokolliert nur Anzahlen, keine Termininhalte.
func kalenderVerbinden() {
    kalender.requestFullAccessToEvents { ok, fehler in
        guard ok else { return DispatchQueue.main.async { log("Kalender: kein Zugriff \(fehler?.localizedDescription ?? "")") } }
        kalenderWarteschlange.async {
            let jetzt = Date(), v = meetings(jetzt, jetzt.addingTimeInterval(28 * 86400))
            let verfuegbar = kalender.calendars(for: .event).map(kalendername).sorted().joined(separator: " | ")
            let genutzt = relevanteKalender().map { k in "\(kalendername(k)) (\(v.filter { $0.calendar.calendarIdentifier == k.calendarIdentifier }.count))" }
            let formular = DateFormatter(); formular.dateFormat = "dd.MM. HH:mm"
            let naechstes = v.compactMap { $0.startDate }.filter { $0 > jetzt }.min().map { formular.string(from: $0) } ?? "keiner"
            DispatchQueue.main.async {
                log("Kalender verfügbar: \(verfuegbar)")
                log("Kalender genutzt, Termine in 28 Tagen: \(genutzt.joined(separator: ", ")), nächster: \(naechstes)")
                meetingPruefen()
            }
        }
    }
}

/// Prüft zusätzlich die Energiesparsperre, die Teams während eines Anrufs hält. Sie gilt auch, solange der Knopf noch nicht lesbar ist.
func imMeeting() -> Bool {
    if mikrofon != .keinMeeting { return true }
    return energiesparsperre { $0.contains("Teams Call in progress") }
}

var minimierteFenster: [AXUIElement] = []     // vom Buzzer minimiert, in Reihenfolge
var programmVorMinimieren: NSRunningApplication?

/// Minimiert die Fenster aller Programme im Dock. Ist kein Fenster mehr offen, werden die zuvor minimierten wiederhergestellt.
/// Vollbildfenster lassen sich nicht minimieren und bleiben offen.
func fensterMinimieren(_ fertig: (([AXUIElement], [String]) -> Void)? = nil) {
    guard AXIsProcessTrusted() else {
        log("Fenster minimieren: Freigabe für Bedienungshilfen fehlt"); return rueckmeldung(false)
    }
    let vorn = NSWorkspace.shared.frontmostApplication
    let programme = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && !$0.isHidden }
    DispatchQueue.global(qos: .userInitiated).async {
        let sperre = NSLock()
        var erledigt: [AXUIElement] = [], offen: [String] = []
        DispatchQueue.concurrentPerform(iterations: programme.count) { i in
            let app = AXUIElementCreateApplication(programme[i].processIdentifier)
            AXUIElementSetMessagingTimeout(app, 1)
            for f in axWert(app, "AXWindows") as? [AXUIElement] ?? [] {
                guard axWert(f, "AXMinimized") as? Bool == false, axWert(f, "AXMinimizeButton") != nil else { continue }
                let vollbild = axWert(f, "AXFullScreen") as? Bool == true
                let ok = !vollbild && AXUIElementSetAttributeValue(f, "AXMinimized" as CFString, kCFBooleanTrue) == .success
                sperre.lock()
                if ok { erledigt.append(f) } else { offen.append((programme[i].localizedName ?? "?") + (vollbild ? " (Vollbild)" : "")) }
                sperre.unlock()
            }
        }
        DispatchQueue.main.async {
            if erledigt.isEmpty && !minimierteFenster.isEmpty { fensterWiederherstellen(); fertig?([], offen); return }
            if !erledigt.isEmpty {
                minimierteFenster = minimierteFenster.filter { axWert($0, "AXMinimized") as? Bool == true } + erledigt
                programmVorMinimieren = vorn
            }
            log("Fenster minimiert: \(erledigt.count)" + (offen.isEmpty ? "" : ", nicht möglich: \(offen.joined(separator: ", "))"))
            rueckmeldung(true); fertig?(erledigt, offen)
        }
    }
}

/// Stellt nur Fenster wieder her, die der Buzzer minimiert hat und die noch minimiert sind.
func fensterWiederherstellen() {
    let fenster = minimierteFenster.filter { axWert($0, "AXMinimized") as? Bool == true }
    minimierteFenster = []
    let anzahl = fenster.filter { AXUIElementSetAttributeValue($0, "AXMinimized" as CFString, kCFBooleanFalse) == .success }.count
    log("Fenster wiederhergestellt: \(anzahl) von \(fenster.count)")
    rueckmeldung(anzahl == fenster.count)
    let programm = programmVorMinimieren
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { _ = programm?.activate() }
}

enum LangAktion { case auflegen, kurzbefehl, fehler }
/// Im Anruf wird nie ersatzweise der Kurzbefehl gestartet, auch wenn der Auflegen-Knopf nicht gefunden wird.
func langAktion(knopfGefunden: Bool, imMeeting: Bool) -> LangAktion {
    knopfGefunden ? .auflegen : imMeeting ? .fehler : .kurzbefehl
}

func langGedrueckt() {
    let knopf = knopfImMeeting(kennungAuflegen)
    switch langAktion(knopfGefunden: knopf != nil, imMeeting: imMeeting()) {
    case .auflegen:
        let ok = AXUIElementPerformAction(knopf!, "AXPress" as CFString) == .success
        log(ok ? "Teams: aufgelegt" : "Teams: Auflegen fehlgeschlagen")
        rueckmeldung(ok)
    case .fehler: log("Teams: Auflegen-Knopf nicht gefunden"); rueckmeldung(false)
    case .kurzbefehl:
        guard let kurzbefehlLang else { log("Kurzbefehl: nicht eingerichtet (Einstellung kurzbefehl)"); return rueckmeldung(false) }
        kurzbefehl(kurzbefehlLang)
    }
}

/// Leitet den Zustand aus der Beschriftung ab (deutsch oder englisch).
func mikrofonzustand(_ beschriftung: String?) -> Mikrofon {
    guard let t = beschriftung?.lowercased() else { return .keinMeeting }
    if ["aktivieren", "aufheben", "unmute"].contains(where: t.contains) { return .stumm }
    if ["stummschalten", "mute"].contains(where: t.contains) { return .offen }
    return .keinMeeting
}

let teamsWarteschlange = DispatchQueue(label: "teams-status")
var gemerkterKnopf: AXUIElement?          // nur in teamsWarteschlange verwenden
var naechsteSuche = Date.distantPast      // nur in teamsWarteschlange verwenden

/// Liest den Mikrofonzustand im Hintergrund. Gesucht wird höchstens alle 3 s, sonst genügt der gemerkte Knopf.
func mikrofonPruefen() {
    teamsWarteschlange.async {
        var text = gemerkterKnopf.flatMap { axWert($0, "AXTitle") as? String }
        if text == nil {
            gemerkterKnopf = nil
            if Date() >= naechsteSuche {
                naechsteSuche = Date().addingTimeInterval(3)
                if let teams = NSRunningApplication.runningApplications(withBundleIdentifier: teamsBundle).first {
                    let app = AXUIElementCreateApplication(teams.processIdentifier)
                    AXUIElementSetMessagingTimeout(app, 1)
                    gemerkterKnopf = (axWert(app, "AXWindows") as? [AXUIElement] ?? []).lazy.compactMap { teamsKnopf(kennungMikrofon, $0) }.first
                    text = gemerkterKnopf.flatMap { axWert($0, "AXTitle") as? String }
                }
            }
        }
        let neu = mikrofonzustand(text)
        DispatchQueue.main.async {
            guard neu != mikrofon else { return }
            mikrofon = neu
            log("Mikrofon: \(neu == .stumm ? "stumm (rot)" : neu == .offen ? "offen (grün)" : "kein Meeting")")
            grundfarbe()
        }
    }
}

// MARK: Hue
/// Steuert eine Hue-Zone im lokalen Netz. Der Zugangsschlüssel liegt im Schlüsselbund (siehe Oberflaeche.swift).
final class Hue: NSObject, URLSessionDelegate {
    private var sitzung: URLSession!
    private var schluessel = ""
    private var gruppe: String?
    private var offen = 0.0, sendet = false

    override init() {
        super.init()
        let k = URLSessionConfiguration.ephemeral
        k.timeoutIntervalForRequest = 5
        sitzung = URLSession(configuration: k, delegate: self, delegateQueue: .main)
        neuLaden()
    }

    /// Liest den Zugangsschlüssel und verwirft die gemerkte Gruppe, nötig nach geänderten Einstellungen.
    func neuLaden() {
        gruppe = nil
        let p = Process(), rohr = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        p.arguments = ["find-generic-password", "-s", "buzzer-mac-hue", "-a", "hue-bridge", "-w"]
        p.standardOutput = rohr; p.standardError = FileHandle.nullDevice
        if (try? p.run()) != nil {
            let d = rohr.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
            schluessel = String(decoding: d, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    // Die Bridge nutzt ein eigenes Zertifikat. Akzeptiert wird nur das hinterlegte.
    func urlSession(_ s: URLSession, didReceive c: URLAuthenticationChallenge,
                    completionHandler fertig: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        guard let t = c.protectionSpace.serverTrust, let z = (SecTrustCopyCertificateChain(t) as? [SecCertificate])?.first,
              SHA256.hash(data: SecCertificateCopyData(z) as Data).map({ String(format: "%02x", $0) }).joined() == hueZertifikat
        else { log("Hue: Zertifikat der Bridge stimmt nicht überein"); return fertig(.cancelAuthenticationChallenge, nil) }
        fertig(.useCredential, URLCredential(trust: t))
    }

    private func anfrage(_ pfad: String, _ daten: [String: Any]? = nil, _ fertig: @escaping ([[String: Any]]?) -> Void) {
        guard hueEingerichtet, let hueBridge, let url = URL(string: "https://\(hueBridge)/clip/v2/resource/\(pfad)") else {
            log("Hue: nicht eingerichtet, siehe Einstellungen"); return fertig(nil)
        }
        guard !schluessel.isEmpty else { log("Hue: nicht gekoppelt, siehe Einstellungen"); return fertig(nil) }
        var a = URLRequest(url: url)
        a.setValue(schluessel, forHTTPHeaderField: "hue-application-key")
        if let daten { a.httpMethod = "PUT"; a.httpBody = try? JSONSerialization.data(withJSONObject: daten) }
        sitzung.dataTask(with: a) { d, antwort, f in
            let status = (antwort as? HTTPURLResponse)?.statusCode ?? 0
            let j = d.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
            if status != 200 { log("Hue: Anfrage fehlgeschlagen (Status \(status)) \(f?.localizedDescription ?? "")") }
            fertig(status == 200 ? j?["data"] as? [[String: Any]] : nil)
        }.resume()
    }

    private func mitGruppe(_ fertig: @escaping (String?) -> Void) {
        if let gruppe { return fertig(gruppe) }
        suche(["zone", "room"], fertig)
    }
    private func suche(_ arten: [String], _ fertig: @escaping (String?) -> Void) {
        guard let art = arten.first else { log("Hue: \(hueZone) nicht gefunden"); return fertig(nil) }
        anfrage(art) { [self] liste in
            guard let liste else { return fertig(nil) }
            let z = liste.first { ($0["metadata"] as? [String: Any])?["name"] as? String == hueZone }
            gruppe = (z?["services"] as? [[String: Any]])?.first { $0["rtype"] as? String == "grouped_light" }?["rid"] as? String
            if gruppe != nil { fertig(gruppe) } else { suche(Array(arten.dropFirst()), fertig) }
        }
    }

    func zustand(_ fertig: @escaping (_ an: Bool?, _ helligkeit: Double) -> Void) {
        mitGruppe { [self] g in
            guard let g else { return fertig(nil, 0) }
            anfrage("grouped_light/\(g)") { d in
                fertig((d?.first?["on"] as? [String: Any])?["on"] as? Bool,
                       (d?.first?["dimming"] as? [String: Any])?["brightness"] as? Double ?? 0)
            }
        }
    }

    func schalten(_ an: Bool, _ fertig: @escaping (Bool) -> Void) {
        mitGruppe { [self] g in
            guard let g else { return fertig(false) }
            anfrage("grouped_light/\(g)", ["on": ["on": an]]) { d in
                if d != nil { log("Hue: \(hueZone) \(an ? "an" : "aus")") }
                fertig(d != nil)
                if d != nil && an { DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [self] in helligkeitAnheben(g) } }
            }
        }
    }

    /// Hue schaltet mit der letzten Helligkeit ein. War die Zone fast ganz gedimmt, wird sie angehoben.
    private func helligkeitAnheben(_ g: String) {
        zustand { [self] an, helligkeit in
            guard an == true, helligkeit < mindestHelligkeit else { return }
            anfrage("grouped_light/\(g)", ["dimming": ["brightness": ersatzHelligkeit]]) { d in
                if d != nil { log("Hue: Helligkeit auf \(Int(ersatzHelligkeit)) % angehoben") }
            }
        }
    }

    /// Fasst schnelle Drehschritte zusammen, damit die Bridge höchstens etwa vier Befehle pro Sekunde erhält.
    func dimmen(_ prozent: Double) { offen += prozent; naechster() }
    private func naechster() {
        guard !sendet, offen != 0 else { return }
        sendet = true
        let delta = max(-100, min(100, offen)); offen = 0
        mitGruppe { [self] g in
            guard let g else { sendet = false; return rueckmeldung(false) }
            anfrage("grouped_light/\(g)", ["dimming_delta": ["action": delta > 0 ? "up" : "down", "brightness_delta": abs(delta)]]) { [self] d in
                if d == nil { rueckmeldung(false) }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [self] in sendet = false; naechster() }
            }
        }
    }
}
let hue = Hue()

/// Licht aus: einschalten und dimmen. Licht an: nur dimmen. Erneut im Lichtmodus: ausschalten.
func lichtTaste() {
    if lichtmodus {
        lichtTimer?.cancel(); lichtmodus = false
        return hue.schalten(false, rueckmeldung)
    }
    lichtmodusStarten()
    hue.zustand { an, _ in
        guard let an else { return rueckmeldung(false) }
        if !an { hue.schalten(true) { ok in if !ok { rueckmeldung(false) } } }
    }
}

// MARK: Bedienlogik
final class Bedienung {
    var aktion: (String) -> Void
    private var position: Int?
    private var gedrueckt = false, langAusgeloest = false, anzahl = 0
    private var langTimer: DispatchWorkItem?, zaehlTimer: DispatchWorkItem?
    init(_ a: @escaping (String) -> Void) { aktion = a }

    func zuruecksetzen() { position = nil; gedrueckt = false; anzahl = 0; langTimer?.cancel(); zaehlTimer?.cancel() }

    func signal(_ controller: Int, _ wert: Int) {
        switch controller {
        case 80:
            if let alt = position {
                var d = wert - alt
                if d > 64 { d -= 128 }; if d < -64 { d += 128 }
                if d != 0 { aktion("drehen \(d)") }
            }
            position = wert
        case 82 where wert == 127 && !gedrueckt:
            gedrueckt = true; langAusgeloest = false
            zaehlTimer?.cancel()
            let t = DispatchWorkItem { [self] in langAusgeloest = true; anzahl = 0; aktion("lang") }
            langTimer = t
            DispatchQueue.main.asyncAfter(deadline: .now() + langAb, execute: t)
        case 82 where wert == 0 && gedrueckt:
            gedrueckt = false; langTimer?.cancel()
            if langAusgeloest { return }
            anzahl += 1
            if anzahl == 3 { anzahl = 0; aktion("dreifach"); return }
            let t = DispatchWorkItem { [self] in
                let n = anzahl; anzahl = 0
                aktion(n == 2 ? "doppelt" : "kurz")
            }
            zaehlTimer = t
            DispatchQueue.main.asyncAfter(deadline: .now() + mehrfachBis, execute: t)
        default: break
        }
    }
}

func ausfuehren(_ a: String) {
    if testlauf { log("Dry-Run: \(a)"); return }
    if lichtmodus && a.hasPrefix("drehen") {
        lichtmodusStarten()
        hue.dimmen((Double(a.split(separator: " ").last ?? "0") ?? 0) * dimmenProSchritt)
        return
    }
    switch a {
    case "lang": langGedrueckt()
    case "doppelt": lichtTaste()
    case "dreifach": amphetamineUmschalten()
    case "kurz": if imMeeting() { teamsStumm() } else { fensterMinimieren() }
    default:
        let d = Float(a.split(separator: " ").last ?? "0") ?? 0
        if AXIsProcessTrusted() && lautstaerke() != nil {
            for _ in 0..<min(20, abs(Int(d))) { lautstaerketaste(lauter: d > 0) }
            return
        }
        guard let v = lautstaerke(), setzeLautstaerke(v + d * lautstaerkeProSchritt) else {
            log("Lautstärke des Ausgabegeräts ist nicht steuerbar"); return rueckmeldung(false)
        }
    }
}

// MARK: Selbsttest ohne Gerät
if CommandLine.arguments.contains("--selbsttest") {
    var ist: [String] = []
    let b = Bedienung { ist.append($0) }
    func pause(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
    func druck(_ s: Double) { b.signal(82, 127); pause(s); b.signal(82, 0) }
    var fehler = 0
    func pruefe(_ name: String, _ soll: [String]) {
        pause(0.6); let ok = ist == soll; if !ok { fehler += 1 }
        print("\(ok ? "OK    " : "FEHLER") \(name): \(ist)"); ist = []
    }
    druck(0.1); pruefe("kurz", ["kurz"])
    druck(0.1); pause(0.15); druck(0.1); pruefe("doppelt", ["doppelt"])
    for _ in 0..<3 { druck(0.1); pause(0.15) }; pruefe("dreifach", ["dreifach"])
    for _ in 0..<4 { druck(0.1); pause(0.15) }; pruefe("vierfach", ["dreifach", "kurz"])
    druck(1.2); pruefe("lang", ["lang"])
    druck(0.1); pause(0.15); druck(1.2); pruefe("kurz und lang", ["lang"])
    druck(0.1); pause(0.6); druck(0.1); pruefe("zwei einzelne", ["kurz", "kurz"])
    b.signal(80, 126); b.signal(80, 127); b.signal(80, 0); b.signal(80, 127); pruefe("drehen mit Überlauf", ["drehen 1", "drehen 1", "drehen -1"])
    if let v = lautstaerke() {
        let gesetzt = setzeLautstaerke(v + 0.02), neu = lautstaerke() ?? -1
        _ = setzeLautstaerke(v)
        let ok = gesetzt && abs(neu - min(1, v + 0.02)) < 0.015; if !ok { fehler += 1 }
        print("\(ok ? "OK    " : "FEHLER") Lautstärke: \(v) -> \(neu) -> \(lautstaerke() ?? -1)")
    } else { fehler += 1; print("FEHLER Lautstärke nicht lesbar") }
    for (t, soll) in [("Mikrofon stummschalten", Mikrofon.offen), ("Mikrofon wieder aktivieren", .stumm), ("Stummschaltung aufheben", .stumm),
                      ("Mute mic", .offen), ("Unmute mic", .stumm)] {
        let ok = mikrofonzustand(t) == soll; if !ok { fehler += 1 }
        print("\(ok ? "OK    " : "FEHLER") Beschriftung \(t): \(mikrofonzustand(t))")
    }
    let dockOk = istUngelesen(["net.whatsapp.WhatsApp": "2"]) && istUngelesen(["com.apple.MobileSMS": "1"]) && !istUngelesen(["com.apple.mail": "5"]) && !istUngelesen([:])
    if !dockOk { fehler += 1 }
    print("\(dockOk ? "OK    " : "FEHLER") Nachrichten: Auswahl der Programme, Zähler im Dock gerade lesbar: \(dockZaehler().count)")
    let t0 = Date()
    let kalenderOk = stehtBevor(t0.addingTimeInterval(299), t0) && !stehtBevor(t0.addingTimeInterval(301), t0) && !stehtBevor(t0.addingTimeInterval(-1), t0)
        && istMeeting(ganztaegig: false, abgesagt: false, abgelehnt: false, teilnehmende: true, exchange: true)
        && !istMeeting(ganztaegig: false, abgesagt: false, abgelehnt: false, teilnehmende: false, exchange: true)
        && istMeeting(ganztaegig: false, abgesagt: false, abgelehnt: false, teilnehmende: false, exchange: false)
        && !istMeeting(ganztaegig: true, abgesagt: false, abgelehnt: false, teilnehmende: true, exchange: false)
        && !istMeeting(ganztaegig: false, abgesagt: true, abgelehnt: false, teilnehmende: true, exchange: true)
        && !istMeeting(ganztaegig: false, abgesagt: false, abgelehnt: true, teilnehmende: true, exchange: true)
    if !kalenderOk { fehler += 1 }
    print("\(kalenderOk ? "OK    " : "FEHLER") Kalender: Auswahl der Meetings und Vorlauf von 5 Minuten")
    let okLang = langAktion(knopfGefunden: true, imMeeting: true) == .auflegen && langAktion(knopfGefunden: false, imMeeting: true) == .fehler
        && langAktion(knopfGefunden: false, imMeeting: false) == .kurzbefehl
    if !okLang { fehler += 1 }
    print("\(okLang ? "OK    " : "FEHLER") Langer Druck: im Anruf auflegen, sonst Kurzbefehl")
    print("Auflegen-Knopf gerade vorhanden: \(knopfImMeeting(kennungAuflegen) != nil)")
    let vorher = lautstaerke()
    lichtmodusStarten(); ausfuehren("drehen 0"); pause(0.2)
    let okLicht = lichtmodus && lautstaerke() == vorher; if !okLicht { fehler += 1 }
    print("\(okLicht ? "OK    " : "FEHLER") Lichtmodus: Drehen ändert die Lautstärke nicht")
    pause(lichtmodusDauer + 0.3)
    if lichtmodus { fehler += 1 }
    print("\(lichtmodus ? "FEHLER" : "OK    ") Lichtmodus endet nach \(lichtmodusDauer) s")
    print("Bedienungshilfen freigegeben: \(AXIsProcessTrusted())")
    exit(fehler == 0 ? 0 : 1)
}

// MARK: Test der Lautstärketasten, stellt die Lautstärke wieder her
if CommandLine.arguments.contains("--lauttest") {
    func warte(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
    guard let start = lautstaerke() else { print("FEHLER Lautstärke nicht lesbar"); exit(1) }
    ausfuehren("drehen -4"); warte(1.5); let leiser = lautstaerke() ?? -1
    ausfuehren("drehen 4"); warte(1.5); let zurueck = lautstaerke() ?? -1
    _ = setzeLautstaerke(start)
    let ok = leiser < start && zurueck > leiser
    print(ok ? "OK" : "FEHLER", start, "->", leiser, "->", zurueck); exit(ok ? 0 : 1)
}

// MARK: Test der Teams-Stummschaltung im laufenden Meeting, schaltet zweimal um
if CommandLine.arguments.contains("--teamstest") {
    var ergebnisse: [Bool] = []
    func umschalten() {
        let n = ergebnisse.count; teamsStumm { ergebnisse.append($0) }
        let bis = Date().addingTimeInterval(5)
        while ergebnisse.count == n && Date() < bis { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
    }
    func zustand() -> Mikrofon { mikrofonPruefen(); RunLoop.main.run(until: Date().addingTimeInterval(1)); return mikrofon }
    let start = zustand()
    umschalten(); let mitte = zustand()
    if ergebnisse == [true] { umschalten() }
    let ende = zustand()
    let ok = ergebnisse == [true, true] && start != .keinMeeting && mitte != .keinMeeting && mitte != start && ende == start
    print(ok ? "OK" : "FEHLER", start, mitte, ende); exit(ok ? 0 : 1)
}

// MARK: Test des Minimierens, stellt die Fenster danach wieder her
if CommandLine.arguments.contains("--fenstertest") {
    func warte(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
    print("Meeting erkannt:", imMeeting())
    let vorn = NSWorkspace.shared.frontmostApplication
    func druecken() -> [AXUIElement]? {
        var fenster: [AXUIElement]?
        fensterMinimieren { f, _ in fenster = f }
        let bis = Date().addingTimeInterval(8)
        while fenster == nil && Date() < bis { warte(0.05) }
        warte(1.5)
        return fenster
    }
    guard let f = druecken() else { print("FEHLER Zeitüberschreitung"); exit(1) }
    let zu = f.filter { axWert($0, "AXMinimized") as? Bool == true }.count
    _ = druecken()
    let auf = f.filter { axWert($0, "AXMinimized") as? Bool == false }.count
    let gleich = NSWorkspace.shared.frontmostApplication == vorn
    let ok = zu == f.count && auf == f.count && !f.isEmpty
    if !ok { f.forEach { AXUIElementSetAttributeValue($0, "AXMinimized" as CFString, kCFBooleanFalse) } }
    print(ok ? "OK" : "FEHLER", "minimiert \(zu) von \(f.count), wiederhergestellt \(auf), vorderstes Programm unverändert: \(gleich)"); exit(ok ? 0 : 1)
}

// MARK: Test von Amphetamine, schaltet zweimal um. Eine laufende Sitzung startet dabei mit voller Laufzeit neu.
if CommandLine.arguments.contains("--amphetaminetest") {
    func anzeigeStimmt(_ soll: Bool, _ weiter: @escaping (Bool) -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { amphetaminePruefen(); weiter(amphetamineAktiv == soll) }
    }
    amphetamineUmschalten { ok1, aktiv1 in anzeigeStimmt(aktiv1) { a1 in
        amphetamineUmschalten { ok2, aktiv2 in anzeigeStimmt(aktiv2) { a2 in
            let ok = ok1 && ok2 && aktiv1 != aktiv2 && a1 && a2
            print(ok ? "OK" : "FEHLER", "Sitzung aktiv: \(aktiv1), danach \(aktiv2), Anzeige richtig: \(a1), \(a2)"); exit(ok ? 0 : 1)
        } }
    } }
    RunLoop.main.run(until: Date().addingTimeInterval(20)); print("FEHLER Zeitüberschreitung"); exit(1)
}

// MARK: Test der Hue-Anbindung mit echten Lampen, stellt Schaltzustand und Helligkeit der Zone wieder her
if CommandLine.arguments.contains("--huetest") {
    func warte(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
    func lese() -> (Bool?, Double) {
        var e: (Bool?, Double)?
        hue.zustand { e = ($0, $1) }
        let bis = Date().addingTimeInterval(8)
        while e == nil && Date() < bis { warte(0.05) }
        return e ?? (nil, 0)
    }
    let start = lese(); print("Vorher:", start)
    guard let warAn = start.0 else { exit(1) }
    if !warAn { ausfuehren("doppelt") } else { lichtmodusStarten() }
    warte(5); let an = lese(); print("Nach dem Einschalten:", an, "Lichtmodus:", lichtmodus)
    let richtung = an.1 > 50 ? -1 : 1
    for _ in 0..<6 { ausfuehren("drehen \(richtung)"); warte(0.08) }
    warte(2.5); let gedimmt = lese(); print("Nach 6 Schritten:", gedimmt)
    for _ in 0..<6 { ausfuehren("drehen \(-richtung)"); warte(0.08) }
    warte(2.5); let zurueck = lese(); print("Zurückgedreht:", zurueck)
    if !warAn { ausfuehren("doppelt"); warte(2) }
    let ende = lese(); print("Am Ende:", ende)
    let ok = an.0 == true && abs(abs(gedimmt.1 - an.1) - 30) < 8 && ende.0 == warAn
    print(ok ? "OK" : "FEHLER"); exit(ok ? 0 : 1)
}

// MARK: Start
// Zwei gleichzeitig laufende Instanzen würden jede Aktion doppelt auslösen.
let sperrdatei = open(NSTemporaryDirectory() + "buzzer-mac.lock", O_CREAT | O_RDWR, 0o600)
if sperrdatei >= 0 && flock(sperrdatei, LOCK_EX | LOCK_NB) != 0 {
    log("Die Steuerung läuft bereits, dieser Start wird beendet")
    exit(0)
}
let bedienung = Bedienung(ausfuehren)
MIDIClientCreateWithBlock("timebuzzer-steuerung" as CFString, &client, nil)
MIDIInputPortCreateWithBlock(client, "ein" as CFString, &eingang) { liste, _ in
    for paket in liste.unsafeSequence() {
        let roh = paket.bytes()
        for i in stride(from: 0, to: roh.count - 2, by: 3) where roh[i] == 0xBB {
            let c = Int(roh[i + 1]), w = Int(roh[i + 2])
            DispatchQueue.main.async { letztesSignal = Date(); bedienung.signal(c, w) }
        }
    }
}
MIDIOutputPortCreate(client, "aus" as CFString, &ausgang)
verbinden()
var verbunden = false
// Das Gerät sendet alle 1,5 s ein Signal. Bleibt es aus, wird die Verbindung neu aufgebaut.
Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in
    let aktiv = Date().timeIntervalSince(letztesSignal) < 5
    if aktiv != verbunden { verbunden = aktiv; log(aktiv ? "timeBuzzer verbunden" : "timeBuzzer getrennt"); if aktiv { grundfarbe() } }
    if !aktiv { bedienung.zuruecksetzen(); verbinden() }
}
if !testlauf { Timer.scheduledTimer(withTimeInterval: 0.7, repeats: true) { _ in mikrofonPruefen(); amphetaminePruefen() } }
if !testlauf {
    if kalenderAktiv { kalenderVerbinden() }
    Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { _ in meetingPruefen() }
    Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in nachrichtenPruefen() }
    Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { _ in if meetingBald && mikrofon == .keinMeeting && !lichtmodus { grundfarbe() } }
}
signal(SIGINT, SIG_IGN)
signal(SIGTERM, SIG_IGN)
let endeSignale = [SIGINT, SIGTERM].map { nummer -> DispatchSourceSignal in
    let q = DispatchSource.makeSignalSource(signal: nummer, queue: .main)
    q.setEventHandler { led(0, 0, 0); log("Steuerung beendet"); exit(0) }
    q.resume()
    return q
}
log("Steuerung gestartet\(testlauf ? " (Dry-Run)" : ""), Beenden mit Ctrl+C")
if !testlauf && !AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary) {
    log("Hinweis: Für die Teams-Stummschaltung fehlt die Freigabe unter Datenschutz & Sicherheit > Bedienungshilfen")
}
// Freigabe für Automation schon beim Start abfragen, nur wenn Amphetamine läuft
if !testlauf && !NSRunningApplication.runningApplications(withBundleIdentifier: "com.if.Amphetamine").isEmpty {
    amphetamine("return session is active") { a, f in log(a != nil ? "Amphetamine: verbunden" : "Amphetamine: kein Zugriff \(f)") }
}
if !testlauf && hueEingerichtet { hue.zustand { an, _ in if an != nil { log("Hue: Bridge verbunden") } } }
let oberflaeche = MainActor.assumeIsolated { Oberflaeche() }
NSApplication.shared.delegate = oberflaeche
NSApplication.shared.setActivationPolicy(.accessory)
NSApplication.shared.run()
