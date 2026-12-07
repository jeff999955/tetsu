import AppKit

let width: CGFloat = 660
let height: CGFloat = 400
// The blue of the DualSense light bar: the background glows like it
let glowBlue = NSColor(srgbRed: 0.0, green: 0.56, blue: 1.0, alpha: 1)
let ink = NSColor(srgbRed: 0.11, green: 0.12, blue: 0.15, alpha: 1)
let label = CommandLine.arguments.count > 2
    ? "\(CommandLine.arguments[2].uppercased()) BUILD"
    : ""

func render(scale: CGFloat, to url: URL) throws {
    guard let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: Int(width * scale),
        pixelsHigh: Int(height * scale),
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else {
        throw CocoaError(.fileWriteUnknown)
    }
    bitmap.size = NSSize(width: width, height: height)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)

    let bounds = NSRect(x: 0, y: 0, width: width, height: height)
    // White, with a faint cool tint at the bottom. Finder draws the icon labels black, so they
    // must sit on a light background to be readable.
    NSGradient(
        starting: NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 1),
        ending: NSColor(srgbRed: 0.94, green: 0.96, blue: 0.99, alpha: 1)
    )?.draw(in: bounds, angle: -90)

    // The glow: light-bar blue light spilling into the white, strongest from the bottom
    // edge, fainter from the top corners. Each is a circle squashed to an ellipse that fades
    // to nothing, so no edge shows.
    func glow(x: CGFloat, y: CGFloat, radius: CGFloat, squash: CGFloat, alpha: CGFloat) {
        guard let g = NSGradient(colors: [
            glowBlue.withAlphaComponent(alpha),
            glowBlue.withAlphaComponent(alpha * 0.35),
            glowBlue.withAlphaComponent(0.0),
        ], atLocations: [0, 0.45, 1], colorSpace: .sRGB) else { return }
        NSGraphicsContext.saveGraphicsState()
        let t = NSAffineTransform()
        t.translateX(by: x, yBy: y)
        t.scaleX(by: 1, yBy: squash)
        t.concat()
        g.draw(fromCenter: .zero, radius: 0, toCenter: .zero, radius: radius, options: [])
        NSGraphicsContext.restoreGraphicsState()
    }
    glow(x: width / 2, y: -40, radius: 420, squash: 0.45, alpha: 0.30)
    glow(x: -20, y: height + 20, radius: 260, squash: 0.7, alpha: 0.16)
    glow(x: width + 20, y: height + 20, radius: 260, squash: 0.7, alpha: 0.16)

    // The arrow: plain and solid
    let arrow = NSBezierPath()
    arrow.move(to: NSPoint(x: 262, y: 210))
    arrow.line(to: NSPoint(x: 388, y: 210))
    arrow.lineWidth = 4
    arrow.lineCapStyle = .round
    glowBlue.setStroke()
    arrow.stroke()
    let head = NSBezierPath()
    head.move(to: NSPoint(x: 404, y: 210))
    head.line(to: NSPoint(x: 384, y: 224))
    head.line(to: NSPoint(x: 384, y: 196))
    head.close()
    glowBlue.setFill()
    head.fill()

    let paragraph = NSMutableParagraphStyle()
    paragraph.alignment = .center
    let title = NSAttributedString(
        string: "Drag Tetsu to Applications",
        attributes: [
            .font: NSFont.systemFont(ofSize: 17, weight: .semibold),
            .foregroundColor: ink,
            .paragraphStyle: paragraph,
        ]
    )
    title.draw(in: NSRect(x: 0, y: 64, width: width, height: 26))

    if !label.isEmpty {
        let badge = NSAttributedString(
            string: label,
            attributes: [
                .font: NSFont.systemFont(ofSize: 13, weight: .heavy),
                .foregroundColor: NSColor.white,
                .kern: 1.2,
            ]
        )
        let badgeSize = badge.size()
        let pill = NSRect(
            x: (width - badgeSize.width - 28) / 2,
            y: 336,
            width: badgeSize.width + 28,
            height: 26
        )
        glowBlue.setFill()
        NSBezierPath(roundedRect: pill, xRadius: 13, yRadius: 13).fill()
        badge.draw(at: NSPoint(x: pill.midX - badgeSize.width / 2, y: pill.midY - badgeSize.height / 2))
    }

    NSGraphicsContext.restoreGraphicsState()
    guard let data = bitmap.representation(using: .png, properties: [:]) else {
        throw CocoaError(.fileWriteUnknown)
    }
    try data.write(to: url)
}

let output = URL(fileURLWithPath: CommandLine.arguments[1])
try render(scale: 1, to: output.appendingPathComponent("dmg-background.png"))
try render(scale: 2, to: output.appendingPathComponent("dmg-background@2x.png"))
