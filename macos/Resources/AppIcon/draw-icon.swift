// Draws the app icon of Tetsu (docs/distribution/README.md, DEC-708): a polished steel ingot
// seen from slightly above, with a warm edge light, a darker side face and a soft shadow, on a
// dark rounded-square ground. No text.
//
// Usage (from any folder):
//   swift /path/to/macos/Resources/AppIcon/draw-icon.swift /path/to/macos/Resources/AppIcon/AppIcon-1024.png
//
// The build uses only AppIcon-1024.png (macos/CMakeLists.txt makes the Mac .icns and the iOS
// icon from it). This script is how the committed PNG was made; the owner may replace the PNG.
//
// Layout: the macOS icon grid. The ground is an 824 x 824 rounded square in the middle of the
// 1024 x 1024 canvas (corner radius 185); the margin is transparent. The iOS icon is the middle
// 824 x 824 of this PNG, scaled up.

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let size = 1024
let args = CommandLine.arguments
guard args.count == 2 else {
	FileHandle.standardError.write(Data("usage: swift draw-icon.swift <out.png>\n".utf8))
	exit(2)
}
let outURL = URL(fileURLWithPath: args[1])

let space = CGColorSpace(name: CGColorSpace.sRGB)!
guard let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
	space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
	fatalError("no bitmap context")
}
// Top-left origin, y down: easier to read the coordinates below
ctx.translateBy(x: 0, y: CGFloat(size))
ctx.scaleBy(x: 1, y: -1)

func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
	CGColor(colorSpace: space, components: [
		CGFloat((hex >> 16) & 0xff) / 255, CGFloat((hex >> 8) & 0xff) / 255, CGFloat(hex & 0xff) / 255, alpha,
	])!
}

func gradient(_ stops: [(CGFloat, CGColor)]) -> CGGradient {
	CGGradient(colorsSpace: space, colors: stops.map(\.1) as CFArray, locations: stops.map(\.0))!
}

func polygon(_ points: [CGPoint]) -> CGPath {
	let path = CGMutablePath()
	path.addLines(between: points)
	path.closeSubpath()
	return path
}

func fill(_ path: CGPath, _ g: CGGradient, from a: CGPoint, to b: CGPoint) {
	ctx.saveGState()
	ctx.addPath(path)
	ctx.clip()
	ctx.drawLinearGradient(g, start: a, end: b, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
	ctx.restoreGState()
}

func line(_ a: CGPoint, _ b: CGPoint, _ color: CGColor, width: CGFloat, glow: CGFloat = 0, glowColor: CGColor? = nil) {
	ctx.saveGState()
	if glow > 0 { ctx.setShadow(offset: .zero, blur: glow, color: glowColor ?? color) }
	ctx.setStrokeColor(color)
	ctx.setLineWidth(width)
	ctx.setLineCap(.round)
	ctx.move(to: a)
	ctx.addLine(to: b)
	ctx.strokePath()
	ctx.restoreGState()
}

// MARK: Ground: a dark rounded square

let ground = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824),
	cornerWidth: 185, cornerHeight: 185, transform: nil)
ctx.saveGState()
ctx.addPath(ground)
ctx.clip()
ctx.drawLinearGradient(gradient([(0, rgb(0x262a33)), (1, rgb(0x0a0b0e))]),
	start: CGPoint(x: 512, y: 100), end: CGPoint(x: 512, y: 924), options: [])
// A cool glow behind the ingot, and a faint warm glow where the light comes from
ctx.drawRadialGradient(gradient([(0, rgb(0x5b6777, 0.55)), (1, rgb(0x5b6777, 0))]),
	startCenter: CGPoint(x: 512, y: 470), startRadius: 0, endCenter: CGPoint(x: 512, y: 470), endRadius: 430, options: [])
ctx.drawRadialGradient(gradient([(0, rgb(0xffb35c, 0.16)), (1, rgb(0xffb35c, 0))]),
	startCenter: CGPoint(x: 330, y: 250), startRadius: 0, endCenter: CGPoint(x: 330, y: 250), endRadius: 380, options: [])
ctx.restoreGState()
// A thin light rim on the ground's upper edge
ctx.saveGState()
ctx.addPath(ground)
ctx.setLineWidth(4)
ctx.setStrokeColor(rgb(0xffffff, 0.07))
ctx.strokePath()
ctx.restoreGState()

// MARK: The ingot (3/4 view from the front right, slightly above)

// Base corners on the ground, and the corners of the smaller top face
let fl = CGPoint(x: 205, y: 650)   // base, front left
let fr = CGPoint(x: 700, y: 650)   // base, front right
let br = CGPoint(x: 798, y: 566)   // base, back right
let tfl = CGPoint(x: 285, y: 492)  // top, front left
let tfr = CGPoint(x: 640, y: 492)  // top, front right
let tbr = CGPoint(x: 738, y: 412)  // top, back right
let tbl = CGPoint(x: 380, y: 412)  // top, back left

let silhouette = polygon([fl, fr, br, tbr, tbl, tfl])
let front = polygon([fl, fr, tfr, tfl])
let side = polygon([fr, br, tbr, tfr])
let top = polygon([tfl, tfr, tbr, tbl])

// Soft shadow on the ground: a blurred ellipse under the ingot, then the silhouette's own shadow
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: 0), blur: 90, color: rgb(0x000000, 0.9))
ctx.setFillColor(rgb(0x000000, 0.3))
ctx.fillEllipse(in: CGRect(x: 200, y: 618, width: 630, height: 70))
ctx.restoreGState()
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: 22), blur: 36, color: rgb(0x000000, 0.7))
ctx.addPath(silhouette)
ctx.setFillColor(rgb(0x30353d))
ctx.fillPath()
ctx.restoreGState()

// Front face: polished steel, light at the top edge, darker toward the ground
fill(front, gradient([(0, rgb(0xaab3be)), (0.45, rgb(0x6d7681)), (1, rgb(0x3d434c))]),
	from: CGPoint(x: 0, y: tfl.y), to: CGPoint(x: 0, y: fl.y))
// A horizontal sheen on the front face
fill(front, gradient([(0, rgb(0xffffff, 0)), (0.35, rgb(0xffffff, 0.12)), (0.5, rgb(0xffffff, 0.22)),
	(0.65, rgb(0xffffff, 0.08)), (1, rgb(0xffffff, 0))]),
	from: CGPoint(x: fl.x, y: 0), to: CGPoint(x: fr.x, y: 0))

// Side face: darker, in the shade
fill(side, gradient([(0, rgb(0x4a5059)), (1, rgb(0x1e2126))]),
	from: tfr, to: CGPoint(x: br.x, y: br.y + 40))

// Top face: the brightest, polished, with a warm reflection on the left
fill(top, gradient([(0, rgb(0xf1f3f6)), (0.5, rgb(0xc3cad3)), (1, rgb(0x8e97a2))]),
	from: tbl, to: CGPoint(x: tfr.x, y: tfr.y + 20))
fill(top, gradient([(0, rgb(0xffd9a3, 0.35)), (1, rgb(0xffd9a3, 0))]),
	from: CGPoint(x: tfl.x, y: 0), to: CGPoint(x: 520, y: 0))
// Brushed metal: faint lines along the bar
ctx.saveGState()
ctx.addPath(top)
ctx.clip()
for i in 0..<14 {
	let y = tbl.y + CGFloat(i) * 6 + 3
	ctx.setStrokeColor(rgb(i % 2 == 0 ? 0xffffff : 0x5a6370, 0.04))
	ctx.setLineWidth(2)
	ctx.move(to: CGPoint(x: 200, y: y))
	ctx.addLine(to: CGPoint(x: 820, y: y))
	ctx.strokePath()
}
ctx.restoreGState()

// Edges: a warm, bright light on the front top edge, softer light on the others
line(tfl, tfr, rgb(0xfff3dc), width: 5, glow: 18, glowColor: rgb(0xffc77a, 0.9))
line(tfr, tbr, rgb(0xffe7c2, 0.75), width: 3, glow: 8, glowColor: rgb(0xffc77a, 0.5))
line(tbl, tfl, rgb(0xffffff, 0.55), width: 3)
line(tbl, tbr, rgb(0xffffff, 0.35), width: 2)
line(tfr, fr, rgb(0xd7dde5, 0.45), width: 3)
line(fl, fr, rgb(0x000000, 0.35), width: 3)
// A small specular glint at the front right top corner
ctx.saveGState()
ctx.drawRadialGradient(gradient([(0, rgb(0xffffff, 0.95)), (0.3, rgb(0xfff0d0, 0.5)), (1, rgb(0xfff0d0, 0))]),
	startCenter: tfr, startRadius: 0, endCenter: tfr, endRadius: 46, options: [])
ctx.restoreGState()

// MARK: Write the PNG

guard let image = ctx.makeImage(),
	let dest = CGImageDestinationCreateWithURL(outURL as CFURL, UTType.png.identifier as CFString, 1, nil) else {
	fatalError("cannot write \(outURL.path)")
}
CGImageDestinationAddImage(dest, image, nil)
guard CGImageDestinationFinalize(dest) else { fatalError("cannot write \(outURL.path)") }
print("wrote \(outURL.path) (\(size) x \(size))")
