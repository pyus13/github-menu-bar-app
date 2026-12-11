// Renders the GitHub PR Menu Bar app icon (macOS Big Sur+ grid) and a social preview.
// Usage: swift scripts/render_icon.swift <out_dir>  (the social preview and README artwork;
// the app icon itself is GitHubPRMenuBar/AppIcon.icon, see scripts/render_icon_layers.swift)
// (social_preview.png is written alongside; move it to docs/assets/.)
import AppKit
import CoreGraphics
import CoreText

let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."

func hex(_ v: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((v >> 16) & 0xff) / 255, green: CGFloat((v >> 8) & 0xff) / 255,
            blue: CGFloat(v & 0xff) / 255, alpha: a)
}

let space = CGColorSpace(name: CGColorSpace.sRGB)!

func makeContext(_ w: Int, _ h: Int) -> CGContext {
    let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    // Top-left origin, y down.
    ctx.translateBy(x: 0, y: CGFloat(h))
    ctx.scaleBy(x: 1, y: -1)
    ctx.setShouldAntialias(true)
    ctx.interpolationQuality = .high
    return ctx
}

func save(_ ctx: CGContext, _ name: String) {
    let img = ctx.makeImage()!
    let rep = NSBitmapImageRep(cgImage: img)
    let data = rep.representation(using: .png, properties: [:])!
    try! data.write(to: URL(fileURLWithPath: outDir).appendingPathComponent(name))
}

// Superellipse (|x|^n + |y|^n = 1), close to the macOS continuous-corner icon shape.
func squircle(_ r: CGRect, _ n: CGFloat) -> CGPath {
    let p = CGMutablePath()
    let a = r.width / 2, b = r.height / 2, cx = r.midX, cy = r.midY
    let steps = 1440
    for i in 0...steps {
        let t = CGFloat(i) / CGFloat(steps) * 2 * .pi
        let ct = cos(t), st = sin(t)
        let x = cx + a * (ct < 0 ? -1 : 1) * pow(abs(ct), 2 / n)
        let y = cy + b * (st < 0 ? -1 : 1) * pow(abs(st), 2 / n)
        if i == 0 { p.move(to: CGPoint(x: x, y: y)) } else { p.addLine(to: CGPoint(x: x, y: y)) }
    }
    p.closeSubpath()
    return p
}

/// Draws the icon artwork into a 1024-unit square at the context's current transform.
func drawIcon(_ ctx: CGContext) {
    let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
    let shape = squircle(tile, 5)

    // Drop shadow, per the macOS icon template.
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 28, color: hex(0x000000, 0.30))
    ctx.addPath(shape); ctx.setFillColor(hex(0x2A2873)); ctx.fillPath()
    ctx.restoreGState()

    // Background: indigo, lighter at the top-left.
    ctx.saveGState()
    ctx.addPath(shape); ctx.clip()
    let bg = CGGradient(colorsSpace: space, colors: [hex(0x6366F1), hex(0x4338CA), hex(0x1E1B4B)] as CFArray,
                        locations: [0, 0.45, 1])!
    ctx.drawLinearGradient(bg, start: CGPoint(x: 230, y: 100), end: CGPoint(x: 794, y: 924), options: [])
    // Soft top glow.
    let glow = CGGradient(colorsSpace: space, colors: [hex(0xFFFFFF, 0.22), hex(0xFFFFFF, 0)] as CFArray, locations: [0, 1])!
    ctx.drawRadialGradient(glow, startCenter: CGPoint(x: 512, y: 60), startRadius: 0,
                           endCenter: CGPoint(x: 512, y: 60), endRadius: 620, options: [])
    // Inner hairline highlight.
    ctx.addPath(squircle(tile.insetBy(dx: 2, dy: 2), 5))
    ctx.setStrokeColor(hex(0xFFFFFF, 0.14)); ctx.setLineWidth(4); ctx.strokePath()
    ctx.restoreGState()

    // Pull-request glyph on its own layer so the badge can cut into it.
    let stroke: CGFloat = 54
    let r: CGFloat = 58
    let lx: CGFloat = 368, rx: CGFloat = 648
    let topY: CGFloat = 352, botY: CGFloat = 690
    let bend: CGFloat = 72

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -6), blur: 18, color: hex(0x0B0A2E, 0.35))
    ctx.beginTransparencyLayer(auxiliaryInfo: nil)
    ctx.setStrokeColor(hex(0xFFFFFF)); ctx.setLineWidth(stroke); ctx.setLineCap(.round); ctx.setLineJoin(.round)

    // Left branch: two nodes joined by a line.
    ctx.strokeEllipse(in: CGRect(x: lx - r, y: topY - r, width: r * 2, height: r * 2))
    ctx.strokeEllipse(in: CGRect(x: lx - r, y: botY - r, width: r * 2, height: r * 2))
    ctx.move(to: CGPoint(x: lx, y: topY + r + stroke / 2)); ctx.addLine(to: CGPoint(x: lx, y: botY - r - stroke / 2)); ctx.strokePath()

    // Right branch: node, rising line that bends toward the left branch, arrow head.
    ctx.strokeEllipse(in: CGRect(x: rx - r, y: botY - r, width: r * 2, height: r * 2))
    let tipX: CGFloat = 494
    let arm: CGFloat = 64
    ctx.move(to: CGPoint(x: rx, y: botY - r - stroke / 2))
    ctx.addLine(to: CGPoint(x: rx, y: topY + bend))
    ctx.addArc(tangent1End: CGPoint(x: rx, y: topY), tangent2End: CGPoint(x: rx - bend, y: topY), radius: bend)
    ctx.addLine(to: CGPoint(x: tipX, y: topY))
    ctx.strokePath()
    ctx.move(to: CGPoint(x: tipX + arm, y: topY - arm)); ctx.addLine(to: CGPoint(x: tipX, y: topY))
    ctx.addLine(to: CGPoint(x: tipX + arm, y: topY + arm)); ctx.strokePath()

    // Knock out room for the badge.
    let badge = CGPoint(x: 752, y: 272)
    let badgeR: CGFloat = 62
    ctx.setBlendMode(.clear)
    ctx.fillEllipse(in: CGRect(x: badge.x - badgeR - 24, y: badge.y - badgeR - 24, width: (badgeR + 24) * 2, height: (badgeR + 24) * 2))
    ctx.setBlendMode(.normal)
    ctx.endTransparencyLayer()
    ctx.restoreGState()

    // Unread badge: the "a human replied" dot.
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -4), blur: 14, color: hex(0x7C2D12, 0.45))
    let b = CGRect(x: badge.x - badgeR, y: badge.y - badgeR, width: badgeR * 2, height: badgeR * 2)
    ctx.addEllipse(in: b); ctx.clip()
    let warm = CGGradient(colorsSpace: space, colors: [hex(0xFDBA74), hex(0xF97316)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(warm, start: CGPoint(x: b.minX, y: b.minY), end: CGPoint(x: b.maxX, y: b.maxY), options: [])
    ctx.restoreGState()
}

// Each size in AppIcon.appiconset/Contents.json, rendered from vectors (crisper than downscaling).
let sizes: [(String, Int)] = [
    ("icon_16x16.png", 16), ("icon_16x16@2x.png", 32), ("icon_32x32.png", 32), ("icon_32x32@2x.png", 64), ("icon_128x128.png", 128), ("icon_128x128@2x.png", 256), ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512), ("icon_512x512.png", 512), ("icon_512x512@2x.png", 1024),
]
for (name, px) in sizes {
    let ctx = makeContext(px, px)
    let s = CGFloat(px) / 1024
    ctx.scaleBy(x: s, y: s)
    drawIcon(ctx)
    save(ctx, name)
}

// Social preview (1280x640) for the GitHub repository card.
do {
    let w = 1280, h = 640
    let ctx = makeContext(w, h)
    let bg = CGGradient(colorsSpace: space, colors: [hex(0x14123A), hex(0x0B0B1A)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(bg, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 1280, y: 640), options: [])
    let glow = CGGradient(colorsSpace: space, colors: [hex(0x6366F1, 0.35), hex(0x6366F1, 0)] as CFArray, locations: [0, 1])!
    ctx.drawRadialGradient(glow, startCenter: CGPoint(x: 300, y: 320), startRadius: 0, endCenter: CGPoint(x: 300, y: 320), endRadius: 460, options: [])

    ctx.saveGState()
    ctx.translateBy(x: 110, y: 130); ctx.scaleBy(x: 380.0 / 1024, y: 380.0 / 1024)
    drawIcon(ctx)
    ctx.restoreGState()

    func text(_ s: String, size: CGFloat, weight: NSFont.Weight, color: CGColor, x: CGFloat, baseline: CGFloat) {
        let font = NSFont.systemFont(ofSize: size, weight: weight)
        let attr = NSAttributedString(string: s, attributes: [.font: font, NSAttributedString.Key(kCTForegroundColorAttributeName as String): color])
        let line = CTLineCreateWithAttributedString(attr)
        ctx.saveGState()
        ctx.textMatrix = .identity
        ctx.translateBy(x: x, y: baseline); ctx.scaleBy(x: 1, y: -1)
        ctx.textPosition = .zero
        CTLineDraw(line, ctx)
        ctx.restoreGState()
    }
    text("GitHub PR Menu Bar", size: 64, weight: .bold, color: hex(0xFFFFFF), x: 560, baseline: 290)
    text("Human-first pull requests in your menu bar.", size: 30, weight: .regular, color: hex(0xC7C9F5), x: 560, baseline: 348)
    text("Bots filtered · Reviews summarized · Native notifications", size: 24, weight: .medium, color: hex(0x8B8FD8), x: 560, baseline: 400)
    save(ctx, "social_preview.png")
}
print("done")
