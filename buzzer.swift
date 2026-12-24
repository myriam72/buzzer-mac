import CoreMIDI
import Foundation
setvbuf(stdout, nil, _IOLBF, 0)
func name(_ o: MIDIObjectRef) -> String {
  var s: Unmanaged<CFString>?
  MIDIObjectGetStringProperty(o, kMIDIPropertyDisplayName, &s)
  return (s?.takeRetainedValue() as String?) ?? "?"
}
let live = CommandLine.arguments.contains("live")
var last: [String: UInt8] = [:]
let drehen = CommandLine.arguments.contains("drehen")
var pos: Int? = nil, steps = 0, phase = 0
let t0 = Date()
let logFile: FileHandle? = {
  guard live else { return nil }
  let p = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().appendingPathComponent("live.log").path
  if !FileManager.default.fileExists(atPath: p) { FileManager.default.createFile(atPath: p, contents: nil) }
  let h = FileHandle(forWritingAtPath: p); h?.seekToEndOfFile(); return h
}()
func log(_ s: String) {
  let l = String(format: "%7.2f  ", Date().timeIntervalSince(t0)) + s
  print(l); logFile?.write((l + "\n").data(using: .utf8)!)
}
guard let src = (0..<MIDIGetNumberOfSources()).map({ MIDIGetSource($0) }).first(where: { name($0).contains("timeBuzzer") }),
      let dst = (0..<MIDIGetNumberOfDestinations()).map({ MIDIGetDestination($0) }).first(where: { name($0).contains("timeBuzzer") })
else { print("timeBuzzer nicht gefunden"); exit(1) }
var client = MIDIClientRef(), inP = MIDIPortRef(), outP = MIDIPortRef()
print("client", MIDIClientCreateWithBlock("buzzertest" as CFString, &client, nil))
print("in", MIDIInputPortCreateWithBlock(client, "in" as CFString, &inP) { list, _ in
  for p in list.unsafeSequence() {
    let raw = p.bytes()
    if drehen {
      var i = 0
      while i + 2 < raw.count {
        let c = Int(raw[i+1]), v = Int(raw[i+2]); i += 3
        DispatchQueue.main.async { zaehlen(c, v) }
      }
      continue
    }
    if live {
      var i = 0
      while i + 2 < raw.count {
        let c = Int(raw[i+1]), v = Int(raw[i+2])
        let k = String(c), old = last[k].map(Int.init)
        if old != v {
          last[k] = UInt8(v)
          switch c {
          case 80:
            var d = v - (old ?? v)
            if d > 64 { d -= 128 }; if d < -64 { d += 128 }
            log("DREHEN     Wert \(v)  Schritt \(d)")
            DispatchQueue.main.async { if d > 0 { all(0,0,127) } else if d < 0 { all(127,50,0) } }
          case 81:
            log("BERUEHRUNG Wert \(v)  (\(v == 0 ? "Hand da" : "Hand weg"))")
            DispatchQueue.main.async { if v == 0 { all(127,0,0) } else { all(0,127,0) } }
          case 82:
            log("TASTE      Wert \(v)")
            DispatchQueue.main.async { all(127,127,127) }
          default: log("UNBEKANNT  Controller \(c) Wert \(v) Status \(raw[i])")
          }
        }
        i += 3
      }
      continue
    }
    let b = p.bytes().map { String(format: "%02X", $0) }.joined(separator: " ")
    log("IN  " + b)
  }
})
print("out", MIDIOutputPortCreate(client, "out" as CFString, &outP))
print("connect", MIDIPortConnectSource(inP, src, nil))
func cc(_ c: Int, _ v: Int) {
  var l = MIDIPacketList()
  let p = MIDIPacketListInit(&l)
  _ = MIDIPacketListAdd(&l, MemoryLayout<MIDIPacketList>.size, p, 0, 3, [0xBB, UInt8(c), UInt8(v)])
  let r = MIDISend(outP, dst, &l)
  if r != 0 { log("Sendefehler \(r)") }
  usleep(3000)
}
func seg(_ i: Int, _ r: Int, _ g: Int, _ b: Int) { cc(70+i*3, r); cc(71+i*3, g); cc(72+i*3, b) }
func all(_ r: Int, _ g: Int, _ b: Int) { for i in 0..<3 { seg(i, r, g, b) } }
func wait(_ s: Double) { RunLoop.current.run(until: Date().addingTimeInterval(s)) }
func zaehlen(_ c: Int, _ v: Int) {
  if c == 80 {
    var d = pos.map { v - $0 } ?? 1
    if d > 64 { d -= 128 }; if d < -64 { d += 128 }
    pos = v
    if phase == 1 { steps += d; print("Schritte: \(steps)") }
  } else if c == 82 && v == 127 {
    if phase == 0 { phase = 1; steps = 0; all(0,127,0); print("ZAEHLUNG LAEUFT: jetzt 3 volle Umdrehungen, dann druecken") }
    else {
      all(0,0,127)
      let r = "ERGEBNIS: \(steps) Schritte gesamt, \(Double(steps)/3) pro Umdrehung bei 3 Umdrehungen"
      print(r)
      let u = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().appendingPathComponent("drehen.log")
      try? (((try? String(contentsOf: u, encoding: .utf8)) ?? "") + r + "\n").write(to: u, atomically: true, encoding: .utf8)
      exit(0)
    }
  }
}
if drehen {
  all(127,50,0); print("BEREIT (orange): einmal druecken zum Starten")
  wait(Double(CommandLine.arguments.last ?? "") ?? 120)
  print("Zeit abgelaufen, Schritte bisher: \(steps)"); exit(0)
}
if CommandLine.arguments.count == 5, CommandLine.arguments[1] == "set" {
  let a = CommandLine.arguments[2...4].map { min(127, max(0, Int($0) ?? 0)) }
  all(a[0], a[1], a[2]); wait(0.3); print("gesetzt", a); exit(0)
}
if CommandLine.arguments.contains("segmente") {
  seg(0,127,0,0); seg(1,0,127,0); seg(2,0,0,127); wait(0.3); print("Segmente gesetzt"); exit(0)
}
if CommandLine.arguments.contains("led") {
  let steps: [(String, () -> Void)] = [
    ("alle rot", { all(127,0,0) }), ("alle gruen", { all(0,127,0) }), ("alle blau", { all(0,0,127) }),
    ("nur Segment 0 weiss", { all(0,0,0); seg(0,127,127,127) }),
    ("nur Segment 1 weiss", { all(0,0,0); seg(1,127,127,127) }),
    ("nur Segment 2 weiss", { all(0,0,0); seg(2,127,127,127) })]
  for (n, f) in steps { log("LED " + n); f(); wait(4) }
}
let secs = Double(CommandLine.arguments.last ?? "") ?? 1
log("Mitlesen \(secs)s"); if !live { all(0,40,40) }; wait(secs)
all(0,0,0); log("Ende")
