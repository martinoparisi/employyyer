// Icona 1024×1024: valigetta bianca su fondo indaco sfumato, più le varianti scura e colorata della Home
// (iOS 18+: lo sfondo lo mette il sistema). `swift tools/make-icon.swift` dalla radice del progetto.
import AppKit

let size = 1024
let dir = "App/Assets.xcassets/AppIcon.appiconset/"

/// `background` nil = trasparente (varianti scura e colorata), altrimenti opaca come vuole iOS.
func icon(_ name: String, glyph: NSColor, background: NSGradient?) {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    background?.draw(in: NSRect(x: 0, y: 0, width: size, height: size), angle: -90)
    let config = NSImage.SymbolConfiguration(pointSize: 480, weight: .semibold).applying(.init(paletteColors: [glyph]))
    let symbol = NSImage(systemSymbolName: "briefcase.fill", accessibilityDescription: nil)!.withSymbolConfiguration(config)!
    let s = symbol.size
    symbol.draw(in: NSRect(x: (Double(size) - s.width) / 2, y: (Double(size) - s.height) / 2, width: s.width, height: s.height))
    NSGraphicsContext.restoreGraphicsState()
    var image = rep.cgImage!
    if background != nil { // niente canale alfa: l'icona normale deve essere opaca
        let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))
        image = ctx.makeImage()!
    }
    try! NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!
        .write(to: URL(fileURLWithPath: dir + name))
}

icon("icon.png", glyph: .white, background: NSGradient(colors: [NSColor(red: 0.36, green: 0.32, blue: 0.95, alpha: 1),
                                                               NSColor(red: 0.20, green: 0.16, blue: 0.62, alpha: 1)])!)
// scura: valigetta indaco chiaro sul fondo scuro del sistema
icon("icon-dark.png", glyph: NSColor(red: 0.62, green: 0.58, blue: 1, alpha: 1), background: nil)
// colorata: in scala di grigi, il colore lo mette iOS
icon("icon-tinted.png", glyph: NSColor(white: 0.95, alpha: 1), background: nil)
