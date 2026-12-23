import AppKit
// Draws the DMG background. Args: output path, scale (1 or 2). Top-left origin layout.
let out = CommandLine.arguments[1]
let scale = CGFloat(Double(CommandLine.arguments[2]) ?? 1)
let W: CGFloat = 640, H: CGFloat = 400
guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(W*scale), pixelsHigh: Int(H*scale), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { exit(1) }
rep.size = NSSize(width: W, height: H)
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let g = NSGraphicsContext.current!.cgContext
// background gradient (dark, matching the app icon)
let cs = CGColorSpaceCreateDeviceRGB()
let grad = CGGradient(colorsSpace: cs, colors: [CGColor(red: 0.16, green: 0.16, blue: 0.18, alpha: 1), CGColor(red: 0.09, green: 0.09, blue: 0.10, alpha: 1)] as CFArray, locations: [0, 1])!
g.drawLinearGradient(grad, start: CGPoint(x: 0, y: H), end: CGPoint(x: 0, y: 0), options: [])
// coordinates from top
func Y(_ top: CGFloat) -> CGFloat { H - top }
// arrow from app (left, center ~160) to Applications (right, center ~480), at icon vertical center (~185 from top)
let y = Y(180)
let x0: CGFloat = 262, x1: CGFloat = 372
let red = CGColor(red: 0.89, green: 0.24, blue: 0.19, alpha: 1)
g.setStrokeColor(red); g.setFillColor(red)
g.setLineWidth(7); g.setLineCap(.round)
g.move(to: CGPoint(x: x0, y: y)); g.addLine(to: CGPoint(x: x1 - 14, y: y)); g.strokePath()
g.move(to: CGPoint(x: x1, y: y)); g.addLine(to: CGPoint(x: x1 - 24, y: y + 17)); g.addLine(to: CGPoint(x: x1 - 24, y: y - 17)); g.closePath(); g.fillPath()
// title
let title = "Drag MemoScribe to Applications" as NSString
let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 24, weight: .semibold), .foregroundColor: NSColor.white]
let ts = title.size(withAttributes: attrs)
title.draw(at: NSPoint(x: (W - ts.width)/2, y: Y(322)), withAttributes: attrs)
let sub = "Then open it from your Applications folder" as NSString
let sattrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 14, weight: .regular), .foregroundColor: NSColor(white: 0.7, alpha: 1)]
let ss = sub.size(withAttributes: sattrs)
sub.draw(at: NSPoint(x: (W - ss.width)/2, y: Y(352)), withAttributes: sattrs)
NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
