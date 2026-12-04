// Draws the app icon. Run: bash scripts/make-icon.sh
import AppKit
let size: CGFloat = 1024
let img = NSImage(size: NSSize(width: size, height: size))
img.lockFocus()
// macOS icon grid: 824pt body centered in 1024 canvas
let body = NSRect(x: 100, y: 100, width: 824, height: 824)
let path = NSBezierPath(roundedRect: body, xRadius: 185, yRadius: 185)
NSGraphicsContext.current?.saveGraphicsState()
let shadow = NSShadow(); shadow.shadowBlurRadius = 24; shadow.shadowOffset = NSSize(width: 0, height: -10)
shadow.shadowColor = NSColor.black.withAlphaComponent(0.3); shadow.set()
NSColor.white.setFill(); path.fill()
NSGraphicsContext.current?.restoreGraphicsState()
NSGradient(colors: [NSColor(srgbRed: 0.20, green: 0.55, blue: 1.0, alpha: 1), NSColor(srgbRed: 0.05, green: 0.30, blue: 0.85, alpha: 1)])!
    .draw(in: path, angle: -90)
func symbol(_ name: String, _ pt: CGFloat, _ weight: NSFont.Weight, _ rect: NSRect) {
    let cfg = NSImage.SymbolConfiguration(pointSize: pt, weight: weight)
        .applying(.init(paletteColors: [.white]))
    let s = NSImage(systemSymbolName: name, accessibilityDescription: nil)!.withSymbolConfiguration(cfg)!
    let r = NSRect(x: rect.midX - s.size.width/2, y: rect.midY - s.size.height/2, width: s.size.width, height: s.size.height)
    s.draw(in: r)
}
symbol("internaldrive.fill", 400, .regular, NSRect(x: 100, y: 180, width: 824, height: 560))
symbol("sparkles", 230, .semibold, NSRect(x: 560, y: 560, width: 300, height: 300))
img.unlockFocus()
let rep = NSBitmapImageRep(data: img.tiffRepresentation!)!
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
