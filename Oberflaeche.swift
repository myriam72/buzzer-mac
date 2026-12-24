// Menüleiste und Einstellungsfenster
import AppKit
import CryptoKit
import EventKit
import ServiceManagement
import SwiftUI

let deutsch = Locale.preferredLanguages.first?.hasPrefix("de") ?? false
func t(_ de: String, _ en: String) -> String { deutsch ? de : en }

func programmAusgabe(_ pfad: String, _ argumente: [String], eingabe: String? = nil) -> String {
    let p = Process(), aus = Pipe(), ein = Pipe()
    p.executableURL = URL(fileURLWithPath: pfad); p.arguments = argumente
    p.standardOutput = aus; p.standardError = FileHandle.nullDevice; p.standardInput = ein
    guard (try? p.run()) != nil else { return "" }
    if let eingabe { ein.fileHandleForWriting.write(Data(eingabe.utf8)) }
    try? ein.fileHandleForWriting.close()
    let d = aus.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
    return String(decoding: d, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
}

/// Symbol in der Menüleiste, ohne Einstellung sichtbar
var menueleisteAn: Bool { einstellungen.object(forKey: "menueleiste") == nil || einstellungen.bool(forKey: "menueleiste") }

func systemeinstellung(_ bereich: String) {
    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(bereich)")!)
}

// MARK: Kopplung mit der Hue Bridge
/// Akzeptiert das Zertifikat des ersten Kontakts und danach nur noch dieses.
final class Kopplung: NSObject, URLSessionDelegate {
    private(set) var pruefsumme: String?
    private var sitzung: URLSession!
    let adresse: String

    init(_ adresse: String) {
        self.adresse = adresse
        super.init()
        let k = URLSessionConfiguration.ephemeral
        k.timeoutIntervalForRequest = 6
        sitzung = URLSession(configuration: k, delegate: self, delegateQueue: .main)
    }

    func urlSession(_ s: URLSession, didReceive c: URLAuthenticationChallenge,
                    completionHandler fertig: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        guard let v = c.protectionSpace.serverTrust, let z = (SecTrustCopyCertificateChain(v) as? [SecCertificate])?.first
        else { return fertig(.cancelAuthenticationChallenge, nil) }
        let p = SHA256.hash(data: SecCertificateCopyData(z) as Data).map { String(format: "%02x", $0) }.joined()
        if pruefsumme == nil { pruefsumme = p }
        guard p == pruefsumme else { return fertig(.cancelAuthenticationChallenge, nil) }
        fertig(.useCredential, URLCredential(trust: v))
    }

    private func anfrage(_ pfad: String, daten: [String: Any]? = nil, schluessel: String? = nil) async throws -> Any {
        guard let url = URL(string: "https://\(adresse)\(pfad)") else { throw URLError(.badURL) }
        var a = URLRequest(url: url)
        if let daten { a.httpMethod = "POST"; a.httpBody = try JSONSerialization.data(withJSONObject: daten) }
        if let schluessel { a.setValue(schluessel, forHTTPHeaderField: "hue-application-key") }
        return try JSONSerialization.jsonObject(with: try await sitzung.data(for: a).0)
    }

    /// Öffentliche Abfrage ohne Schlüssel, um das Zertifikat zu lesen.
    func zertifikatLesen() async throws { _ = try await anfrage("/api/0/config") }

    /// Fragt einmal nach einem Schlüssel. nil bedeutet: Die Taste an der Bridge wurde noch nicht gedrückt.
    func schluesselHolen() async throws -> String? {
        let antwort = try await anfrage("/api", daten: ["devicetype": "buzzer#mac"]) as? [[String: Any]]
        return (antwort?.first?["success"] as? [String: Any])?["username"] as? String
    }

    func gruppen(_ schluessel: String) async throws -> [String] {
        var namen: [String] = []
        for art in ["zone", "room"] {
            let j = try await anfrage("/clip/v2/resource/\(art)", schluessel: schluessel) as? [String: Any]
            namen += (j?["data"] as? [[String: Any]] ?? []).compactMap { ($0["metadata"] as? [String: Any])?["name"] as? String }
        }
        return namen
    }
}

func hueSchluessel() -> String {
    programmAusgabe("/usr/bin/security", ["find-generic-password", "-s", "buzzer-mac-hue", "-a", "hue-bridge", "-w"])
}

/// Übergabe per Standardeingabe, damit der Schlüssel nicht in der Prozessliste erscheint.
func hueSchluesselSpeichern(_ s: String) -> Bool {
    guard s.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }) else { return false }
    _ = programmAusgabe("/usr/bin/security", ["-i"],
                        eingabe: "add-generic-password -U -s buzzer-mac-hue -a hue-bridge -T /usr/bin/security -w \"\(s)\"\n")
    return hueSchluessel() == s
}

// MARK: Daten des Einstellungsfensters
@MainActor
final class Modell: NSObject, ObservableObject, NetServiceBrowserDelegate, NetServiceDelegate {
    @Published var freigabe = AXIsProcessTrusted()
    @Published var buzzer = false
    @Published var anmeldung = SMAppService.mainApp.status == .enabled
    @Published var menueleiste = menueleisteAn {
        didSet { einstellungen.set(menueleiste, forKey: "menueleiste"); oberflaeche.symbolAnzeigen() }
    }
    @Published var kurzbefehle: [String] = []
    @Published var kurzbefehl = einstellung("kurzbefehl") ?? "" { didSet { einstellungen.set(kurzbefehl, forKey: "kurzbefehl") } }
    @Published var stunden = amphetamineStunden { didSet { einstellungen.set(stunden, forKey: "amphetamineStunden") } }
    @Published var adresse = einstellung("hueBridge") ?? ""
    @Published var gruppen: [String] = []
    @Published var gruppe = hueZone { didSet { einstellungen.set(gruppe, forKey: "hueZone"); hue.neuLaden() } }
    @Published var hueText = ""
    @Published var koppelt = false
    @Published var gekoppelt = einstellung("hueBridge") != nil && einstellung("hueZertifikat") != nil
    @Published var kalenderAn = kalenderAktiv
    @Published var kalenderNamen: [String] = []
    @Published var kalenderAuswahl: Set<String> = []
    private let sucher = NetServiceBrowser()
    private var dienste: [NetService] = []

    func laden() {
        guard !testlauf else { return }
        aktualisieren()
        Task.detached {
            let liste = programmAusgabe("/usr/bin/shortcuts", ["list"]).split(separator: "\n").map(String.init).sorted()
            await MainActor.run { self.kurzbefehle = liste }
        }
        if adresse.isEmpty { sucher.delegate = self; sucher.searchForServices(ofType: "_hue._tcp.", inDomain: "local.") } else { gruppenLaden() }
        kalenderLaden()
    }

    func aktualisieren() {
        freigabe = AXIsProcessTrusted(); buzzer = verbunden
        anmeldung = SMAppService.mainApp.status == .enabled
    }

    func anmeldungSetzen(_ an: Bool) {
        do { if an { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } }
        catch { log("Autostart: \(error.localizedDescription)") }
        aktualisieren()
    }

    // Hue
    nonisolated func netServiceBrowser(_ b: NetServiceBrowser, didFind d: NetService, moreComing: Bool) {
        MainActor.assumeIsolated { dienste.append(d); d.delegate = self; d.resolve(withTimeout: 5) }
    }
    nonisolated func netServiceDidResolveAddress(_ d: NetService) {
        MainActor.assumeIsolated {
            guard adresse.isEmpty, let h = d.hostName else { return }
            adresse = h.hasSuffix(".") ? String(h.dropLast()) : h
        }
    }

    func koppeln() {
        let k = Kopplung(adresse.trimmingCharacters(in: .whitespacesAndNewlines))
        koppelt = true; hueText = t("Innerhalb von 5 Minuten die runde Taste an der Bridge drücken. Ein Ton bestätigt die Kopplung.", "Press the round button on the bridge within 5 minutes. A sound confirms the pairing.")
        Task {
            defer { koppelt = false }
            let ende = Date().addingTimeInterval(300)
            var fehler: String?
            while Date() < ende {
                do {
                    if let s = try await k.schluesselHolen() {
                        guard let p = k.pruefsumme, hueSchluesselSpeichern(s) else {
                            hueText = t("Der Schlüssel konnte nicht gespeichert werden", "The key could not be saved"); return
                        }
                        einstellungen.set(k.adresse, forKey: "hueBridge"); einstellungen.set(p, forKey: "hueZertifikat")
                        hue.neuLaden(); gekoppelt = true
                        log("Hue: gekoppelt"); NSSound(named: "Glass")?.play()
                        hueText = ""
                        gruppen = (try? await k.gruppen(s)) ?? []
                        return
                    }
                    fehler = nil
                } catch {
                    // Vorübergehende Fehler, etwa vor der Freigabe des lokalen Netzwerks, beenden die Kopplung nicht
                    if fehler == nil { log("Hue: Bridge nicht erreichbar, \(error.localizedDescription)") }
                    fehler = error.localizedDescription
                }
                try? await Task.sleep(for: .seconds(2))
            }
            log("Hue: Kopplung nicht abgeschlossen")
            hueText = fehler.map { t("Bridge nicht erreichbar", "Bridge not reachable") + ": \($0)" }
                ?? (gekoppelt ? t("Nicht neu gekoppelt, die bisherige Kopplung bleibt gültig.", "Not paired again, the existing pairing remains valid.")
                              : t("Zeit abgelaufen, bitte erneut versuchen.", "Timed out, please try again."))
        }
    }

    private func gruppenLaden() {
        let k = Kopplung(adresse)
        Task {
            let s = hueSchluessel()
            guard !s.isEmpty else { return }
            // Der Schlüssel geht nur an die Bridge mit dem gespeicherten Zertifikat
            _ = try? await k.zertifikatLesen()
            guard k.pruefsumme != nil, k.pruefsumme == hueZertifikat else { hueText = t("Bridge nicht erreichbar oder Zertifikat geändert", "Bridge not reachable or certificate changed"); return }
            gruppen = (try? await k.gruppen(s)) ?? []
        }
    }

    // Kalender
    func kalenderSetzen(_ an: Bool) {
        einstellungen.set(an, forKey: "kalenderAktiv"); kalenderAn = an
        guard an else { return meetingPruefen() }
        kalender.requestFullAccessToEvents { _, _ in
            DispatchQueue.main.async { kalenderVerbinden(); self.kalenderLaden() }
        }
    }
    private func kalenderLaden() {
        guard kalenderAn, EKEventStore.authorizationStatus(for: .event) == .fullAccess else { kalenderNamen = []; return }
        kalenderNamen = kalender.calendars(for: .event).filter { $0.type != .birthday }.map(kalendername).sorted()
        kalenderAuswahl = Set(relevanteKalender().map(kalendername))
    }
    func kalenderWaehlen(_ name: String, _ an: Bool) {
        if an { kalenderAuswahl.insert(name) } else { kalenderAuswahl.remove(name) }
        einstellungen.set(kalenderAuswahl.sorted(), forKey: "kalender"); meetingPruefen()
    }
}

// MARK: Einstellungsfenster
struct Einstellungen: View {
    @ObservedObject var m: Modell
    private let takt = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

    private func status(_ ok: Bool, _ text: String) -> some View {
        Label(text, systemImage: ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill").foregroundStyle(ok ? .green : .orange)
    }

    var body: some View {
        Form {
            Section(t("Status", "Status")) {
                LabeledContent("Buzzer") { status(m.buzzer, m.buzzer ? t("Verbunden", "Connected") : t("Nicht gefunden, bitte per USB anschließen", "Not found, please connect via USB")) }
                LabeledContent(t("Bedienungshilfen", "Accessibility")) {
                    if m.freigabe { status(true, t("Freigegeben", "Allowed")) }
                    else { Button(t("Freigabe öffnen …", "Open permission …")) { systemeinstellung("Privacy_Accessibility") } }
                }
                if !m.freigabe {
                    Text(t("Nötig für Mikrofon, Auflegen, Fenster und Nachrichten. In der Liste „Buzzer-Steuerung“ einschalten.",
                           "Required for microphone, hang up, windows and messages. Switch on “Buzzer-Steuerung” in the list."))
                        .font(.callout).foregroundStyle(.secondary)
                }
                Toggle(t("Bei der Anmeldung starten", "Start at login"), isOn: Binding(get: { m.anmeldung }, set: m.anmeldungSetzen))
                Toggle(t("Symbol in der Menüleiste anzeigen", "Show icon in the menu bar"), isOn: $m.menueleiste)
                if !m.menueleiste {
                    Text(t("Dieses Fenster erscheint beim Öffnen der App. Nach dem Schließen läuft die Steuerung weiter.",
                           "This window appears when you open the app. The app keeps running after you close it."))
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
            Section(t("Tasten", "Buttons")) {
                Picker(t("Lang drücken: Kurzbefehl", "Long press: Shortcut"), selection: $m.kurzbefehl) {
                    Text(t("Keiner", "None")).tag("")
                    ForEach(Array(Set(m.kurzbefehle + [m.kurzbefehl])).filter { !$0.isEmpty }.sorted(), id: \.self) { Text($0).tag($0) }
                }
                Stepper(t("Dreimal drücken: Amphetamine für \(m.stunden) Stunden", "Press three times: Amphetamine for \(m.stunden) hours"), value: $m.stunden, in: 1...24)
            }
            Section(t("Philips Hue (zweimal drücken)", "Philips Hue (press twice)")) {
                HStack {
                    TextField(t("Adresse der Bridge", "Bridge address"), text: $m.adresse).disabled(m.koppelt)
                    Button(m.gekoppelt ? t("Erneut koppeln", "Pair again") : t("Koppeln", "Pair"), action: m.koppeln).disabled(m.koppelt || m.adresse.isEmpty)
                }
                if m.gekoppelt && !m.koppelt {
                    status(!m.gruppe.isEmpty, m.gruppe.isEmpty ? t("Gekoppelt, bitte Zone oder Raum wählen", "Paired, please choose a zone or room") : t("Gekoppelt", "Paired"))
                }
                if !m.hueText.isEmpty { Text(m.hueText).font(.callout).foregroundStyle(.secondary) }
                if !m.gruppen.isEmpty || !m.gruppe.isEmpty {
                    Picker(t("Zone oder Raum", "Zone or room"), selection: $m.gruppe) {
                        Text(t("Bitte wählen", "Please choose")).tag("")
                        ForEach(Array(Set(m.gruppen + [m.gruppe])).filter { !$0.isEmpty }.sorted(), id: \.self) { Text($0).tag($0) }
                    }
                }
            }
            Section(t("Kalender", "Calendar")) {
                Toggle(t("5 Minuten vor Terminen blau pulsieren", "Pulse blue 5 minutes before events"), isOn: Binding(get: { m.kalenderAn }, set: m.kalenderSetzen))
                ForEach(m.kalenderNamen, id: \.self) { n in
                    Toggle(n, isOn: Binding(get: { m.kalenderAuswahl.contains(n) }, set: { m.kalenderWaehlen(n, $0) })).toggleStyle(.checkbox)
                }
            }
            Section {
                HStack {
                    Button(t("Anleitung", "Manual")) { oberflaeche.anleitung() }
                    Button(t("Protokoll öffnen", "Open log")) { oberflaeche.protokollOeffnen() }
                    Spacer()
                    Button(t("Steuerung beenden", "Quit")) { oberflaeche.beenden() }
                }
            }
        }
        .formStyle(.grouped).frame(width: 520, height: 680)
        .onReceive(takt) { _ in m.aktualisieren() }
    }
}

// MARK: Menüleiste
@MainActor
final class Oberflaeche: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var symbol: NSStatusItem!
    private var fenster: NSWindow?
    private let modell = Modell()

    func applicationDidFinishLaunching(_ n: Notification) {
        if let i = CommandLine.arguments.firstIndex(of: "--bild"), CommandLine.arguments.count > i + 1 { return bild(CommandLine.arguments[i + 1]) }
        symbol = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        symbol.button?.image = NSImage(systemSymbolName: "dial.medium", accessibilityDescription: "Buzzer-Steuerung")
        let menue = NSMenu(); menue.delegate = self; symbol.menu = menue
        symbolAnzeigen()
        // Beim automatischen Start während der Anmeldung bleibt das Fenster geschlossen
        let e = NSAppleEventManager.shared().currentAppleEvent
        let anmeldestart = e?.eventID == AEEventID(kAEOpenApplication)
            && e?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem)
        if !testlauf && !anmeldestart { zeigen() }
    }

    func symbolAnzeigen() { symbol?.isVisible = menueleisteAn }

    func applicationShouldHandleReopen(_ a: NSApplication, hasVisibleWindows: Bool) -> Bool { zeigen(); return false }

    func menuNeedsUpdate(_ m: NSMenu) {
        m.removeAllItems()
        func eintrag(_ text: String, _ aktion: Selector?, _ taste: String = "") {
            let e = NSMenuItem(title: text, action: aktion, keyEquivalent: taste); e.target = self; m.addItem(e)
        }
        eintrag(verbunden ? t("Buzzer verbunden", "Buzzer connected") : t("Buzzer nicht gefunden", "Buzzer not found"), nil)
        if !AXIsProcessTrusted() { eintrag(t("Freigabe für Bedienungshilfen fehlt …", "Accessibility permission missing …"), #selector(freigabe)) }
        m.addItem(.separator())
        eintrag(t("Einstellungen …", "Settings …"), #selector(zeigen), ",")
        eintrag(t("Protokoll öffnen", "Open log"), #selector(protokollOeffnen))
        eintrag(t("Anleitung", "Manual"), #selector(anleitung))
        m.addItem(.separator())
        eintrag(t("Beenden", "Quit"), #selector(beenden), "q")
    }

    @objc func zeigen() {
        if fenster == nil {
            let f = NSWindow(contentViewController: NSHostingController(rootView: Einstellungen(m: modell)))
            f.title = "Buzzer-Steuerung"; f.styleMask = [.titled, .closable]; f.isReleasedWhenClosed = false; f.center()
            fenster = f
        }
        modell.laden()
        NSApplication.shared.activate(ignoringOtherApps: true)
        fenster?.makeKeyAndOrderFront(nil)
    }
    @objc func freigabe() { systemeinstellung("Privacy_Accessibility") }
    @objc func protokollOeffnen() { NSWorkspace.shared.open(protokoll) }
    @objc func anleitung() { NSWorkspace.shared.open(URL(string: "https://github.com/myriam72/buzzer-mac")!) }
    @objc func beenden() { led(0, 0, 0); log("Steuerung beendet"); exit(0) }

    /// Zeichnet das Einstellungsfenster in eine PNG-Datei, ohne Freigaben anzufragen oder Einstellungen zu ändern.
    private func bild(_ pfad: String) {
        let f = NSWindow(contentViewController: NSHostingController(rootView: Einstellungen(m: modell)))
        f.setFrameOrigin(NSPoint(x: -3000, y: 0)); f.orderBack(nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            guard let v = f.contentView, let b = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { exit(1) }
            v.cacheDisplay(in: v.bounds, to: b)
            exit((try? b.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: pfad))) == nil ? 1 : 0)
        }
    }
}
