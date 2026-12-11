import AppKit
// Renders the Liquid Glass layers in GitHubPRMenuBar/AppIcon.icon/Assets (1024 full-bleed canvas;
// macOS 26+ masks it to the icon shape and generates the macOS 13-15 fallback from it).
// Usage: swift scripts/render_icon_layers.swift GitHubPRMenuBar/AppIcon.icon/Assets
let out = CommandLine.arguments[1]
let space = CGColorSpace(name: CGColorSpace.sRGB)!
func ctx() -> CGContext {
    let c = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.translateBy(x: 0, y: 1024); c.scaleBy(x: 1, y: -1); return c
}
func save(_ c: CGContext, _ n: String) {
    let rep = NSBitmapImageRep(cgImage: c.makeImage()!)
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out + "/" + n))
}
let white = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
// Glyph
let g = ctx()
g.setStrokeColor(white); g.setLineWidth(67); g.setLineCap(.round); g.setLineJoin(.round)
for (x, y) in [(333.0, 313.0), (333.0, 733.0), (681.0, 733.0)] { g.strokeEllipse(in: CGRect(x: x - 72, y: y - 72, width: 144, height: 144)) }
g.move(to: CGPoint(x: 333, y: 418.5)); g.addLine(to: CGPoint(x: 333, y: 627.5)); g.strokePath()
g.move(to: CGPoint(x: 681, y: 627.5)); g.addLine(to: CGPoint(x: 681, y: 402.5))
g.addArc(tangent1End: CGPoint(x: 681, y: 313), tangent2End: CGPoint(x: 591.5, y: 313), radius: 89.5)
g.addLine(to: CGPoint(x: 490, y: 313)); g.strokePath()
g.move(to: CGPoint(x: 569.5, y: 233.5)); g.addLine(to: CGPoint(x: 490, y: 313)); g.addLine(to: CGPoint(x: 569.5, y: 392.5)); g.strokePath()
save(g, "glyph.png")
// Badge
let b = ctx()
b.setFillColor(CGColor(srgbRed: 0.984, green: 0.541, blue: 0.180, alpha: 1))
b.fillEllipse(in: CGRect(x: 805 - 77, y: 219 - 77, width: 154, height: 154))
save(b, "badge.png")
