import AppKit
// Icono de Nimbo: la nubecita sobre un fondo violeta
func dibujar(_ px: Int) -> Data {
    let r = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                             hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: r)
    let t = NSAffineTransform(); t.scale(by: CGFloat(px) / 1024); t.concat()
    let fondo = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185)
    NSGradient(colors: [NSColor(red: 0.53, green: 0.42, blue: 0.98, alpha: 1), NSColor(red: 0.17, green: 0.13, blue: 0.40, alpha: 1)])!
        .draw(in: fondo, angle: -90)
    let nube = NSBezierPath()
    nube.windingRule = .nonZero
    nube.appendRoundedRect(NSRect(x: 230, y: 330, width: 564, height: 230), xRadius: 115, yRadius: 115)
    nube.appendOval(in: NSRect(x: 290, y: 410, width: 250, height: 250))
    nube.appendOval(in: NSRect(x: 420, y: 430, width: 310, height: 290))
    NSGraphicsContext.saveGraphicsState()
    let s = NSShadow(); s.shadowColor = NSColor.black.withAlphaComponent(0.35); s.shadowBlurRadius = 40 * CGFloat(px) / 1024
    s.shadowOffset = NSSize(width: 0, height: -18 * CGFloat(px) / 1024); s.set()
    NSColor.white.setFill(); nube.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSColor(red: 0.13, green: 0.11, blue: 0.28, alpha: 1).setFill()
    for x in [420.0, 570.0] { NSBezierPath(ovalIn: NSRect(x: x, y: 452, width: 36, height: 54)).fill() }
    NSColor(red: 1, green: 0.55, blue: 0.68, alpha: 0.75).setFill()
    for x in [338.0, 628.0] { NSBezierPath(ovalIn: NSRect(x: x, y: 420, width: 62, height: 38)).fill() }
    let boca = NSBezierPath(); boca.move(to: NSPoint(x: 484, y: 440))
    boca.curve(to: NSPoint(x: 540, y: 440), controlPoint1: NSPoint(x: 494, y: 408), controlPoint2: NSPoint(x: 530, y: 408))
    boca.lineWidth = 14; boca.lineCapStyle = .round
    NSColor(red: 0.13, green: 0.11, blue: 0.28, alpha: 1).setStroke(); boca.stroke()
    NSGraphicsContext.restoreGraphicsState()
    return r.representation(using: .png, properties: [:])!
}
for b in [16, 32, 128, 256, 512] {
    for e in [1, 2] {
        let n = "icon_\(b)x\(b)\(e == 2 ? "@2x" : "").png"
        try! dibujar(b * e).write(to: URL(fileURLWithPath: "icono/Nimbo.iconset/" + n))
    }
}
