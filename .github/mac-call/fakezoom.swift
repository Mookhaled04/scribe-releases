// A stand-in Zoom call for the meeting detection test: built as /Applications/zoom.us.app with the
// executable named zoom.us, it shows a window titled "Zoom Meeting" and keeps the default
// microphone open, the three things Scribe's Mac detector looks for
// (scribe_core/meeting_detect/macos.py: a zoom.us process using the microphone, a Zoom Meeting
// window). Quit it to end the "call". Test tooling only.
import AppKit
import AVFoundation

final class Delegate: NSObject, NSApplicationDelegate {
  var window: NSWindow!
  let engine = AVAudioEngine()

  func applicationDidFinishLaunching(_ note: Notification) {
    window = NSWindow(contentRect: NSRect(x: 200, y: 200, width: 640, height: 400),
                      styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
    window.collectionBehavior = [.fullScreenPrimary]
    window.title = "Zoom Meeting"
    let label = NSTextField(labelWithString: "Test call (stand-in for Zoom)")
    label.font = .systemFont(ofSize: 22)
    label.frame = NSRect(x: 40, y: 180, width: 560, height: 40)
    window.contentView?.addSubview(label)
    window.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
    AVCaptureDevice.requestAccess(for: .audio) { granted in
      print("microphone access: \(granted)")
      DispatchQueue.main.async { self.openMic() }
    }
  }

  func openMic() {
    let input = engine.inputNode
    let format = input.outputFormat(forBus: 0)
    input.installTap(onBus: 0, bufferSize: 4096, format: format) { _, _ in }
    do { try engine.start(); print("microphone open: \(format)") } catch { print("microphone failed: \(error)") }
  }
}

let app = NSApplication.shared
let delegate = Delegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
