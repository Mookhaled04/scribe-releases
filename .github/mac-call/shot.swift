// One screen capture the way a screen share takes it: ScreenCaptureKit (SCScreenshotManager), what
// Zoom, Teams, Google Meet in Chrome and QuickTime use on macOS 14 and later. Windows marked as
// kept out of captures (NSWindow.sharingType = .none, Electron's setContentProtection) should be
// missing from it. Test tooling only.
//   shot <out.png>     the main display, in points (one image pixel per screen point)
import AppKit
import ScreenCaptureKit

let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "sck.png"
let done = DispatchSemaphore(value: 0)
var code: Int32 = 0

Task {
  defer { done.signal() }
  do {
    let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
    guard let display = content.displays.first else { print("no display"); code = 2; return }
    let filter = SCContentFilter(display: display, excludingWindows: [])
    let config = SCStreamConfiguration()
    config.width = display.width
    config.height = display.height
    config.showsCursor = false
    let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    let rep = NSBitmapImageRep(cgImage: image)
    guard let png = rep.representation(using: .png, properties: [:]) else { print("no png"); code = 3; return }
    try png.write(to: URL(fileURLWithPath: out))
    print("sck \(image.width)x\(image.height) display \(display.width)x\(display.height)")
  } catch {
    print("sck error: \(error)")
    code = 1
  }
}
done.wait()
exit(code)
