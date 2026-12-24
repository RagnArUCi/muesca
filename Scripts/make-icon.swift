// Dibuja el icono de Muesca (un Mac con notch "vivo") y lo guarda en PNG.
// Uso: swift Scripts/make-icon.swift <salida.png> <lado>
import AppKit
let out = CommandLine.arguments[1]
let s = CGFloat(Double(CommandLine.arguments[2])!)
let img = NSImage(size: NSSize(width: s, height: s))
img.lockFocus()
let r = NSRect(x: s*0.1, y: s*0.1, width: s*0.8, height: s*0.8)
let bg = NSBezierPath(roundedRect: r, xRadius: s*0.18, yRadius: s*0.18)
NSGradient(colors: [NSColor(calibratedRed: 0.98, green: 0.36, blue: 0.55, alpha: 1),
                    NSColor(calibratedRed: 0.45, green: 0.25, blue: 0.95, alpha: 1)])!.draw(in: bg, angle: -60)
// notch
let nw = s*0.44, nh = s*0.16
let notch = NSBezierPath(roundedRect: NSRect(x: s/2 - nw/2, y: r.maxY - nh, width: nw, height: nh + s*0.05), xRadius: s*0.06, yRadius: s*0.06)
NSColor.black.setFill(); notch.fill()
// onda
NSColor.white.setFill()
let heights: [CGFloat] = [0.35, 0.7, 1, 0.6, 0.4]
for (i, h) in heights.enumerated() {
    let w = s*0.018, x = s/2 + s*0.08 + CGFloat(i) * w * 1.9, hh = nh*0.55*h
    NSBezierPath(roundedRect: NSRect(x: x, y: r.maxY - nh/2 - hh/2, width: w, height: hh), xRadius: w/2, yRadius: w/2).fill()
}
NSColor(calibratedRed: 0.98, green: 0.5, blue: 0.6, alpha: 1).setFill()
NSBezierPath(roundedRect: NSRect(x: s/2 - nw/2 + s*0.04, y: r.maxY - nh*0.8, width: nh*0.6, height: nh*0.6), xRadius: s*0.015, yRadius: s*0.015).fill()
img.unlockFocus()
let rep = NSBitmapImageRep(data: img.tiffRepresentation!)!
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
