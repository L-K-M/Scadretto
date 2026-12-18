// The editable app icon master, from PR #178: a brass part with a bored hole on a slate
// engineering grid.
//
// Scripts/render-app-icon compiles this and draws it twice at 1024 px. The detailed render,
// with the mint ring around the bore and a glow behind the part, fills the 256 px slots and
// up. The compact render leaves both out so the part still reads at 16 to 128 px.
//
//   AppIcon [--compact] OUTPUT.png

import AppKit
import Foundation

let size = 1024
let cs = CGColorSpaceCreateDeviceRGB()
guard let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                          bytesPerRow: 0, space: cs,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
    fatalError("no context")
}

func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    CGColor(red: r, green: g, blue: b, alpha: a)
}

let brassLight = rgb(0.99, 0.78, 0.40)
let mint = rgb(0.55, 1.00, 0.86)
let ink = rgb(0.04, 0.06, 0.08)

// Background: dark slate gradient, full bleed for the macOS mask.
let bg = CGGradient(colorsSpace: cs,
                    colors: [rgb(0.16, 0.21, 0.28), rgb(0.05, 0.07, 0.10)] as CFArray,
                    locations: [0, 1])!
ctx.drawLinearGradient(bg, start: .zero, end: CGPoint(x: 0, y: size), options: [])

// Faint engineering grid.
ctx.setLineWidth(1)
ctx.setStrokeColor(rgb(1, 1, 1, 0.035))
let grid = CGMutablePath()
for i in stride(from: 128, to: size, by: 128) {
    grid.move(to: CGPoint(x: i, y: 0)); grid.addLine(to: CGPoint(x: i, y: size))
    grid.move(to: CGPoint(x: 0, y: i)); grid.addLine(to: CGPoint(x: size, y: i))
}
ctx.addPath(grid)
ctx.strokePath()

let compact = CommandLine.arguments.contains("--compact")

if !compact {
    // Soft radial glow behind the part.
    let glow = CGGradient(colorsSpace: cs,
                          colors: [rgb(0.32, 0.42, 0.55, 0.55), rgb(0.32, 0.42, 0.55, 0)] as CFArray,
                          locations: [0, 1])!
    ctx.drawRadialGradient(glow, startCenter: CGPoint(x: 512, y: 470), startRadius: 40,
                           endCenter: CGPoint(x: 512, y: 470), endRadius: 470, options: [])
}

// Isometric brass cube with a boolean bore.
let top = CGPoint(x: 512, y: 240)
let right = CGPoint(x: 832, y: 430)
let bottom = CGPoint(x: 512, y: 620)
let left = CGPoint(x: 192, y: 430)
let depth: CGFloat = 170

func face(_ points: [CGPoint], _ color: CGColor) {
    let path = CGMutablePath()
    path.move(to: points[0])
    for point in points.dropFirst() { path.addLine(to: point) }
    path.closeSubpath()
    ctx.addPath(path)
    ctx.setFillColor(color)
    ctx.fillPath()
}

let leftColor = compact ? rgb(0.68, 0.44, 0.14) : rgb(0.52, 0.32, 0.10)
let rightColor = compact ? rgb(0.88, 0.60, 0.22) : rgb(0.82, 0.54, 0.18)
let topColor = compact ? rgb(1.00, 0.85, 0.50) : rgb(1.00, 0.83, 0.46)
ctx.setShadow(offset: CGSize(width: 0, height: 16), blur: 30, color: rgb(0, 0, 0, 0.5))
face([left, bottom, CGPoint(x: bottom.x, y: bottom.y + depth), CGPoint(x: left.x, y: left.y + depth)], leftColor)
face([right, bottom, CGPoint(x: bottom.x, y: bottom.y + depth), CGPoint(x: right.x, y: right.y + depth)], rightColor)
ctx.setShadow(offset: .zero, blur: 0, color: nil)
face([top, right, bottom, left], topColor)

// Top-face highlight.
let topPath = CGMutablePath()
topPath.move(to: top); topPath.addLine(to: right); topPath.addLine(to: bottom); topPath.addLine(to: left); topPath.closeSubpath()
ctx.addPath(topPath)
ctx.setLineWidth(4)
ctx.setStrokeColor(rgb(1, 1, 1, 0.22))
ctx.strokePath()

if !compact {
    // The bore: a dark ellipse with a mint rim on the top face.
    let boreCenter = CGPoint(x: 512, y: 445)
    let boreRect = CGRect(x: boreCenter.x - 112, y: boreCenter.y - 62, width: 224, height: 124)
    ctx.addEllipse(in: boreRect)
    ctx.setFillColor(ink)
    ctx.fillPath()
    ctx.addEllipse(in: boreRect)
    ctx.setLineWidth(20)
    ctx.setStrokeColor(mint)
    ctx.strokePath()
    ctx.addEllipse(in: boreRect.insetBy(dx: 18, dy: 18))
    ctx.setLineWidth(5)
    ctx.setStrokeColor(rgb(1, 1, 1, 0.30))
    ctx.strokePath()
}

guard let image = ctx.makeImage() else { fatalError("no image") }
let rep = NSBitmapImageRep(cgImage: image)
let data = rep.representation(using: .png, properties: [:])!
guard let output = CommandLine.arguments.dropFirst().first(where: { !$0.hasPrefix("-") }) else {
    fatalError("usage: AppIcon [--compact] OUTPUT.png")
}
try data.write(to: URL(fileURLWithPath: output))
