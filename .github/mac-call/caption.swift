// caption <seconds> <text>: a line of words over the screen for the film, saying what the hand and the voice do
// (a held key and a spoken line do not show). It never takes the focus or a click.
import AppKit

let args = CommandLine.arguments
guard args.count > 2, let seconds = Double(args[1]) else { exit(2) }
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let label = NSTextField(wrappingLabelWithString: args[2])
label.font = .systemFont(ofSize: 17, weight: .semibold)
label.textColor = .white
label.alignment = .center
let width: CGFloat = 620, pad: CGFloat = 14
let size = label.sizeThatFits(NSSize(width: width - pad * 2, height: 200))
let screen = NSScreen.main!.frame
let panel = NSPanel(contentRect: NSRect(x: (screen.width - width) / 2, y: screen.height - 128 - (size.height + pad * 2), width: width, height: size.height + pad * 2),
                    styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
panel.level = .statusBar
panel.isOpaque = false
panel.backgroundColor = .clear
panel.ignoresMouseEvents = true
panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
let box = NSView(frame: NSRect(origin: .zero, size: panel.frame.size))
box.wantsLayer = true
box.layer?.backgroundColor = NSColor(white: 0.08, alpha: 0.92).cgColor
box.layer?.cornerRadius = 12
label.frame = NSRect(x: pad, y: pad, width: width - pad * 2, height: size.height)
box.addSubview(label)
panel.contentView = box
panel.orderFrontRegardless()
DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { exit(0) }
app.run()
