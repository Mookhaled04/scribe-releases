// Desktop helper for the Mac UI tests: finds Scribe's buttons by their label through macOS
// Accessibility (as VoiceOver reads them) and clicks them like a mouse. Test tooling only.
//
//   desk windows [owner]            on-screen windows: owner, title, x y w h
//   desk click <x> <y>              left click at a screen point
//   desk tree [file]                every labelled element of Scribe: role, label, x y w h
//   desk has <label> [seconds]      exit 0 once an element with this label is on screen
//   desk press <label> [seconds]    wait for a button-like element with this label, then click it
//   desk trusted                    whether this process may read the UI and post clicks
//   desk syshas|syspress <label> [s] the same in macOS's own windows (permission prompts and the like:
//                                   every app but Scribe), without bringing Scribe forward
//   desk sharing [owner]            on-screen windows with their screen-share state (0 = none: kept out
//                                   of captures), layer and id
//
// A label matches an element's title, description or value, ignoring case; a label ending in
// "*" matches the start of the text. Several labels can be given as "A|B|C".
import Cocoa
import ApplicationServices

let bundleId = "com.meetscribe.hud"
let args = CommandLine.arguments

func post(_ e: CGEvent?) { e?.post(tap: .cghidEventTap); usleep(60_000) }

func click(_ p: CGPoint) {
  for type in [CGEventType.mouseMoved, .leftMouseDown, .leftMouseUp] {
    let e = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: p, mouseButton: .left)
    e?.flags = []   // a plain click: after a Cmd+Shift shortcut macOS gave the next clicks those keys too
    post(e)
  }
}

func attr(_ el: AXUIElement, _ name: String) -> AnyObject? {
  var value: AnyObject?
  return AXUIElementCopyAttributeValue(el, name as CFString, &value) == .success ? value : nil
}

func text(_ el: AXUIElement, _ name: String) -> String {
  (attr(el, name) as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
}

func frame(_ el: AXUIElement) -> CGRect? {
  guard let p = attr(el, kAXPositionAttribute), let s = attr(el, kAXSizeAttribute) else { return nil }
  var point = CGPoint.zero, size = CGSize.zero
  AXValueGetValue(p as! AXValue, .cgPoint, &point)
  AXValueGetValue(s as! AXValue, .cgSize, &size)
  return CGRect(origin: point, size: size)
}

var roles: [String: Int] = [:]

struct Item { let role: String; let label: String; let rect: CGRect; let enabled: Bool
  var window: AXUIElement? = nil
  var el: AXUIElement? = nil
}

// Scribe's main process: the one that owns windows. Electron builds its page tree for
// Accessibility only when asked (AXManualAccessibility), so ask first.
// Chromium also builds it when an assistive app turns on AXEnhancedUserInterface; set both.
var lastSet: [String] = []
var systemWide = false
func appElements() -> [AXUIElement] {
  lastSet = []
  if systemWide {
    // DESK_ONLY / DESK_SKIP: a bundle id to search alone, or to leave out (Safari's "open Scribe?"
    // sheet has an Allow button too, and was pressed in place of macOS's microphone prompt)
    let env = ProcessInfo.processInfo.environment
    return NSWorkspace.shared.runningApplications
      .filter { $0.bundleIdentifier != bundleId && $0.processIdentifier != getpid() }
      .filter { env["DESK_ONLY"] == nil || $0.bundleIdentifier == env["DESK_ONLY"] }
      .filter { env["DESK_SKIP"] == nil || $0.bundleIdentifier != env["DESK_SKIP"] }
      .map { AXUIElementCreateApplication($0.processIdentifier) }
  }
  return NSRunningApplication.runningApplications(withBundleIdentifier: bundleId).map { app in
    let el = AXUIElementCreateApplication(app.processIdentifier)
    let a = AXUIElementSetAttributeValue(el, "AXManualAccessibility" as CFString, kCFBooleanTrue)
    let b = AXUIElementSetAttributeValue(el, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
    lastSet.append("pid \(app.processIdentifier): AXManualAccessibility \(a.rawValue), AXEnhancedUserInterface \(b.rawValue)")
    return el
  }
}

func collect() -> [Item] {
  var out: [Item] = []
  var seen = 0
  var win: AXUIElement? = nil
  func walk(_ el: AXUIElement, _ depth: Int) {
    seen += 1
    if depth > 60 || seen > 20000 { return }
    let role = text(el, kAXRoleAttribute)
    roles[role, default: 0] += 1
    let label = [text(el, kAXTitleAttribute), text(el, kAXDescriptionAttribute), text(el, kAXValueAttribute)]
      .first { !$0.isEmpty } ?? ""
    if !label.isEmpty, let r = frame(el), r.width > 0, r.height > 0 {
      let enabled = (attr(el, kAXEnabledAttribute) as? Bool) ?? true
      out.append(Item(role: role, label: label, rect: r, enabled: enabled, window: win, el: el))
    }
    if let kids = attr(el, kAXChildrenAttribute) as? [AXUIElement] { for k in kids { walk(k, depth + 1) } }
  }
  for app in appElements() {
    if let wins = attr(app, kAXWindowsAttribute) as? [AXUIElement] { for w in wins { win = w; walk(w, 0) } }
  }
  return out
}

func matches(_ item: Item, _ wanted: String) -> Bool {
  wanted.split(separator: "|").contains { raw in
    var w = raw.trimmingCharacters(in: .whitespaces).lowercased()
    // "AXCheckBox:Dictation": only that role (the list's row has the same name)
    if w.hasPrefix("ax"), let colon = w.firstIndex(of: ":") {
      if item.role.lowercased() != w[..<colon] { return false }
      w = String(w[w.index(after: colon)...])
    }
    let l = item.label.lowercased()
    return w.hasSuffix("*") ? l.hasPrefix(String(w.dropLast())) : l == w
  }
}

let buttonRoles: Set<String> = ["AXButton", "AXLink", "AXMenuItem", "AXCheckBox", "AXRadioButton", "AXPopUpButton"]

func find(_ wanted: String, buttonsOnly: Bool, seconds: Double) -> Item? {
  let deadline = Date().addingTimeInterval(seconds)
  var tries = 0
  repeat {
    // Chromium shows its page to Accessibility once the app is active: bring Scribe to the front
    // now and then while waiting (another app, such as Finder or Safari, may hold the focus)
    if tries % 10 == 0 && !systemWide {
      for app in NSRunningApplication.runningApplications(withBundleIdentifier: bundleId) { app.activate() }
      usleep(300_000)
    }
    tries += 1
    let all = collect().filter { matches($0, wanted) }
    let pick = buttonsOnly ? (all.first { buttonRoles.contains($0.role) && $0.enabled } ?? all.first { $0.enabled }) : all.first
    if let p = pick { return p }
    // the list of running apps is only brought up to date while the run loop turns: a permission prompt
    // whose app started after this tool did was never seen (2026-12-26, all three Macs)
    RunLoop.current.run(until: Date().addingTimeInterval(0.5))
    usleep(50_000)
  } while Date() < deadline
  return nil
}

switch args.count > 1 ? args[1] : "" {
case "windows":
  let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
  for w in list {
    let owner = w[kCGWindowOwnerName as String] as? String ?? ""
    if args.count > 2 && !owner.localizedCaseInsensitiveContains(args[2]) { continue }
    let b = w[kCGWindowBounds as String] as? [String: Double] ?? [:]
    let name = w[kCGWindowName as String] as? String ?? ""
    print("\(owner)\t\(name)\t\(Int(b["X"] ?? 0)) \(Int(b["Y"] ?? 0)) \(Int(b["Width"] ?? 0)) \(Int(b["Height"] ?? 0))")
  }
case "sharing":
  let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
  for w in list {
    let owner = w[kCGWindowOwnerName as String] as? String ?? ""
    if args.count > 2 && !owner.localizedCaseInsensitiveContains(args[2]) { continue }
    let b = w[kCGWindowBounds as String] as? [String: Double] ?? [:]
    let share = w[kCGWindowSharingState as String] as? Int ?? -1
    let layer = w[kCGWindowLayer as String] as? Int ?? 0
    let id = w[kCGWindowNumber as String] as? Int ?? 0
    print("\(owner)\t\(id)\t\(Int(b["X"] ?? 0)) \(Int(b["Y"] ?? 0)) \(Int(b["Width"] ?? 0)) \(Int(b["Height"] ?? 0))\tsharing=\(share)\tlayer=\(layer)")
  }
case "syshas", "syspress":
  systemWide = true
  let wanted = args[2], secs = args.count > 3 ? Double(args[3])! : 10
  guard let f = find(wanted, buttonsOnly: args[1] == "syspress", seconds: secs) else { print("not found: \(wanted)"); exit(1) }
  if args[1] == "syspress" { click(CGPoint(x: f.rect.midX, y: f.rect.midY)); print("pressed \(f.role) \"\(f.label)\" (system)") }
  else { print("found \(f.role) \"\(f.label)\" (system)") }
case "systree":
  systemWide = true
  let lines = collect().map { "\($0.role)\t\($0.label.replacingOccurrences(of: "\n", with: " ").prefix($0.role == "AXTextArea" ? 4000 : 120))" }
  print(lines.joined(separator: "\n"))
case "click":
  click(CGPoint(x: Double(args[2])!, y: Double(args[3])!))
case "tree":
  let lines = collect().map { "\($0.role)\t\($0.label.replacingOccurrences(of: "\n", with: " ").prefix(120))\t\(Int($0.rect.minX)) \(Int($0.rect.minY)) \(Int($0.rect.width)) \(Int($0.rect.height))\($0.enabled ? "" : "\tdisabled")" }
  let body = lines.joined(separator: "\n") + "\n"
  if args.count > 2 { try? body.write(toFile: args[2], atomically: true, encoding: .utf8) } else { print(body, terminator: "") }
case "has":
  let found = find(args[2], buttonsOnly: false, seconds: args.count > 3 ? Double(args[3])! : 0)
  if let f = found { print("found \(f.role) \"\(f.label)\""); exit(0) }
  print("not found: \(args[2])"); exit(1)
case "press":
  guard var f = find(args[2], buttonsOnly: true, seconds: args.count > 3 ? Double(args[3])! : 10) else {
    print("no button: \(args[2])"); exit(1)
  }
  // a row scrolled out of a list is cut to 1 px at the list's edge, and a click there lands on the row
  // that is showing (Settings > About opened Notes): scroll to it first, as a person would
  if !systemWide, f.rect.height < 8 || f.rect.width < 8, let el = f.el {
    AXUIElementPerformAction(el, "AXScrollToVisible" as CFString)
    usleep(700_000)
    if let r = frame(el) { f = Item(role: f.role, label: f.label, rect: r, enabled: f.enabled, window: f.window, el: el) }
    if f.rect.height < 8 || f.rect.width < 8 {
      print("out of view: \(f.role) \"\(f.label)\" could not be scrolled to"); exit(4)
    }
  }
  // a click into a window that is not in front only brings it forward on macOS (the first click is
  // not delivered: Settings in the Space did nothing while the overlay had focus). Bring the
  // button's window forward first, as a person's first click would.
  if !systemWide, let w = f.window, (attr(w, kAXMainAttribute) as? Bool) != true {
    AXUIElementPerformAction(w, kAXRaiseAction as CFString)
    AXUIElementSetAttributeValue(w, kAXMainAttribute as CFString, kCFBooleanTrue)
    usleep(400_000)
  }
  // a person sees when another window covers the button; check what is on top at that point
  // (the overlay panel covered the Detect meeting calls switch once, and the click went to it)
  let at = CGPoint(x: f.rect.midX, y: f.rect.midY)
  if !systemWide, let w = f.window {
    // the island takes the mouse only once the pointer is over it (clicks go past it before that):
    // move there first and give it a moment, as a hand does, then look
    post(CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: at, mouseButton: .left))
    var top: String? = nil
    for _ in 0..<8 {
      usleep(250_000)
      var hit: AXUIElement?
      top = nil
      if AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(at.x), Float(at.y), &hit) == .success,
         let h = hit, let hw = attr(h, kAXWindowAttribute), !CFEqual(hw, w) {
        top = text(hw as! AXUIElement, kAXTitleAttribute)
      }
      if top == nil { break }
    }
    if let top = top {
      print("covered: \(f.role) \"\(f.label)\" at \(Int(at.x)),\(Int(at.y)) is under the window \"\(top)\"")
      exit(3)
    }
  }
  click(at)
  print("pressed \(f.role) \"\(f.label)\" at \(Int(f.rect.midX)),\(Int(f.rect.midY))")
case "key":
  // desk key <keycode> [cmd,shift,alt]: e.g. 4 = H on a US layout
  var flags: CGEventFlags = []
  if args.count > 3 {
    for m in args[3].split(separator: ",") {
      if m == "cmd" { flags.insert(.maskCommand) }
      if m == "shift" { flags.insert(.maskShift) }
      if m == "alt" { flags.insert(.maskAlternate) }
    }
  }
  let code = CGKeyCode(Int(args[2])!)
  let down = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true); down?.flags = flags; post(down)
  let up = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: false); up?.flags = []; post(up)   // every key is up again
case "value":
  // desk value <label> <seconds>: what a switch says, 1 on or 0 off
  guard let item = find(args[2], buttonsOnly: true, seconds: args.count > 3 ? Double(args[3])! : 5), let el = item.el else {
    print("no \(args[2])"); exit(1)
  }
  if let n = attr(el, kAXValueAttribute) as? NSNumber { print(n.intValue) } else { print(text(el, kAXValueAttribute)) }
case "hold":
  // desk hold <keycode> <cmd,shift,alt> <seconds>: the key goes down, repeats as a held key does, and comes up
  var held: CGEventFlags = []
  for m in args[3].split(separator: ",") {
    if m == "cmd" { held.insert(.maskCommand) }
    if m == "shift" { held.insert(.maskShift) }
    if m == "alt" { held.insert(.maskAlternate) }
  }
  let holdCode = CGKeyCode(Int(args[2])!)
  let until = Date().addingTimeInterval(Double(args[4])!)
  func send(_ down: Bool, _ again: Bool) {
    let e = CGEvent(keyboardEventSource: nil, virtualKey: holdCode, keyDown: down)
    e?.flags = down ? held : []
    if again { e?.setIntegerValueField(.keyboardEventAutorepeat, value: 1) }
    e?.post(tap: .cghidEventTap)
  }
  send(true, false); usleep(400_000)
  while Date() < until { send(true, true); usleep(80_000) }
  send(false, false); usleep(60_000)
case "loop":
  // desk loop <x> <y> <width> <height>: Shift goes down, the mouse draws a loop round that box, Shift comes up
  let box = CGRect(x: Double(args[2])!, y: Double(args[3])!, width: Double(args[4])!, height: Double(args[5])!)
  func on(_ i: Int) -> CGPoint {
    let a = Double(i) / 48 * 2 * Double.pi - Double.pi / 2
    let across: Double = cos(a), down: Double = sin(a)
    return CGPoint(x: Double(box.midX) + Double(box.width) / 2 * across, y: Double(box.midY) + Double(box.height) / 2 * down)
  }
  func mouse(_ type: CGEventType, _ at: CGPoint) {
    let e = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: at, mouseButton: .left)
    e?.flags = .maskShift; e?.post(tap: .cghidEventTap)
  }
  mouse(.mouseMoved, on(0)); usleep(150_000)
  let shiftDown = CGEvent(keyboardEventSource: nil, virtualKey: 56, keyDown: true); shiftDown?.flags = .maskShift; shiftDown?.post(tap: .cghidEventTap)
  usleep(500_000)
  mouse(.leftMouseDown, on(0)); usleep(40_000)
  for i in 1...49 { mouse(.leftMouseDragged, on(i)); usleep(25_000) }
  mouse(.leftMouseUp, on(49)); usleep(200_000)
  let shiftUp = CGEvent(keyboardEventSource: nil, virtualKey: 56, keyDown: false); shiftUp?.flags = []; shiftUp?.post(tap: .cghidEventTap)
  usleep(60_000)
case "taps":
  // desk taps <keycode> <cmd,shift,alt> <times> [ms between]: short presses, 80 ms each
  var tapped: CGEventFlags = []
  for m in args[3].split(separator: ",") {
    if m == "cmd" { tapped.insert(.maskCommand) }
    if m == "shift" { tapped.insert(.maskShift) }
    if m == "alt" { tapped.insert(.maskAlternate) }
  }
  for i in 0..<Int(args[4])! {
    if i > 0 { usleep(UInt32((args.count > 5 ? Int(args[5])! : 150) * 1000)) }
    for down in [true, false] {
      let e = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(Int(args[2])!), keyDown: down)
      e?.flags = down ? tapped : []
      e?.post(tap: .cghidEventTap)
      if down { usleep(80_000) }
    }
  }
  usleep(60_000)
case "diag":
  // what Accessibility shows of Scribe right now: set results, then element counts by role
  _ = collect(); usleep(1_500_000); roles = [:]
  let n = collect().count
  for l in lastSet { print(l) }
  print("labelled: \(n)")
  for (r, c) in roles.sorted(by: { $0.value > $1.value }) { print("\(r)\t\(c)") }
case "trusted":
  print(AXIsProcessTrusted() ? "accessibility: trusted" : "accessibility: NOT trusted")
case "winstate", "minimize", "fullscreen":
  let target = args.count > 2 ? args[2].lowercased() : ""
  guard let app = NSWorkspace.shared.runningApplications.first(where: {
    ($0.localizedName ?? "").lowercased().contains(target) || ($0.bundleIdentifier ?? "").lowercased().contains(target)
  }) else { print("app not found: \(target)"); exit(1) }
  let axApp = AXUIElementCreateApplication(app.processIdentifier)
  // the list has only the windows of the desktop on screen; a full-screen one has its own, and is the main window
  var found = (attr(axApp, kAXWindowsAttribute) as? [AXUIElement])?.first
  if found == nil, let main = attr(axApp, kAXMainWindowAttribute), CFGetTypeID(main) == AXUIElementGetTypeID() { found = (main as! AXUIElement) }
  guard let win = found else { print("window not found: \(target)"); exit(1) }
  if args[1] == "winstate" {
    let min = (attr(win, kAXMinimizedAttribute) as? Bool) ?? false
    let fs = (attr(win, "AXFullScreen") as? Bool) ?? false
    print("minimized=\(min ? 1 : 0) fullscreen=\(fs ? 1 : 0)")
  } else if args[1] == "minimize" {
    let err = AXUIElementSetAttributeValue(win, kAXMinimizedAttribute as CFString, kCFBooleanTrue)
    print("minimize: \(err.rawValue)")
    if err != .success { exit(1) }
  } else {
    let on = (args.count > 3 ? args[3] : "on") == "on"
    let err = AXUIElementSetAttributeValue(win, "AXFullScreen" as CFString, on ? kCFBooleanTrue : kCFBooleanFalse)
    print("fullscreen \(on ? "on" : "off"): \(err.rawValue)")
    if err != .success { exit(1) }
  }
case "pbfiles":
  let urls = NSPasteboard.general.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
  for u in urls { print(u.path) }
default:
  print("usage: desk windows|click|tree|has|press|trusted|winstate|minimize|fullscreen|pbfiles"); exit(2)
}
