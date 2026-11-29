// Génère l'icône de BoostMyMac : dégradé violet, anneau d'espace libéré, disque interne du Mac au centre.
// Anneau et disque en blanc.
// Usage : swift tools/make-icon.swift <sortie-1024.png>
import AppKit

let S: CGFloat = 1024
let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon-1024.png"

func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: a)
}
let beige: UInt32 = 0xFFFFFF

let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(S), pixelsHigh: Int(S), bitsPerSample: 8,
                           samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                           bytesPerRow: 0, bitsPerPixel: 0)!
let nsctx = NSGraphicsContext(bitmapImageRep: rep)!
NSGraphicsContext.current = nsctx
let ctx = nsctx.cgContext

// MARK: Fond : carré arrondi macOS (grille 824 pt), dégradé violet.
let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
let tilePath = CGPath(roundedRect: tile, cornerWidth: 185, cornerHeight: 185, transform: nil)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 28, color: rgb(0x000000, 0.3))
ctx.addPath(tilePath); ctx.setFillColor(rgb(0x8A66F0)); ctx.fillPath()
ctx.restoreGState()
ctx.saveGState()
ctx.addPath(tilePath); ctx.clip()
let bg = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                    colors: [rgb(0x7476F2), rgb(0x8C63EE), rgb(0xA95AE6)] as CFArray, locations: [0, 0.55, 1])!
ctx.drawLinearGradient(bg, start: CGPoint(x: 100, y: 924), end: CGPoint(x: 924, y: 100), options: [])
// Halo doux en haut à gauche.
let glow = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                      colors: [rgb(0xFFFFFF, 0.07), rgb(0xFFFFFF, 0)] as CFArray, locations: [0, 1])!
ctx.drawRadialGradient(glow, startCenter: CGPoint(x: 300, y: 820), startRadius: 0,
                       endCenter: CGPoint(x: 300, y: 820), endRadius: 520, options: [])
ctx.restoreGState()

// MARK: Anneau : piste discrète + arc d'espace libéré.
let c = CGPoint(x: 512, y: 512), r: CGFloat = 250, lw: CGFloat = 58
ctx.setLineCap(.round)
ctx.setLineWidth(lw)
ctx.setStrokeColor(rgb(beige, 0.22))
ctx.addArc(center: c, radius: r, startAngle: 0, endAngle: .pi * 2, clockwise: false); ctx.strokePath()
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -6), blur: 18, color: rgb(0x3A1F8A, 0.35))
ctx.setStrokeColor(rgb(beige))
// Du haut, dans le sens horaire, sur les trois quarts.
ctx.addArc(center: c, radius: r, startAngle: .pi / 2, endAngle: .pi / 2 - .pi * 1.5, clockwise: true); ctx.strokePath()
ctx.restoreGState()

// MARK: Disque interne du Mac (symbole système), au centre.
let config = NSImage.SymbolConfiguration(pointSize: 265, weight: .medium)
    .applying(NSImage.SymbolConfiguration(paletteColors: [NSColor(cgColor: rgb(beige))!]))
let symbol = NSImage(systemSymbolName: "internaldrive.fill", accessibilityDescription: nil)!.withSymbolConfiguration(config)!
let sz = symbol.size
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -6), blur: 18, color: rgb(0x3A1F8A, 0.35))
symbol.draw(in: CGRect(x: c.x - sz.width / 2, y: c.y - sz.height / 2, width: sz.width, height: sz.height))
ctx.restoreGState()

NSGraphicsContext.current = nil
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print("ok", out)
