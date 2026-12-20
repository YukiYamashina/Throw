import AppKit
import CoreGraphics

enum Mode {
    case macIcon(String)
    case tvAssets(String)
}

func drawThrowMark(ctx: CGContext, rect: CGRect, scale: CGFloat) {
    let cx = rect.midX
    let cy = rect.midY
    let unit = min(rect.width, rect.height) * scale

    ctx.saveGState()
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)

    // Back TV frame
    let tvW = unit * 0.64
    let tvH = unit * 0.44
    let tvRect = CGRect(x: cx - tvW * 0.36, y: cy - tvH * 0.32, width: tvW, height: tvH)
    let tvPath = CGPath(roundedRect: tvRect, cornerWidth: unit * 0.06, cornerHeight: unit * 0.06, transform: nil)
    ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.14))
    ctx.addPath(tvPath)
    ctx.fillPath()

    ctx.setStrokeColor(CGColor(red: 0.92, green: 0.96, blue: 1.0, alpha: 0.95))
    ctx.setLineWidth(unit * 0.048)
    ctx.addPath(tvPath)
    ctx.strokePath()

    // Small source window at bottom-left
    let winW = unit * 0.30
    let winH = unit * 0.22
    let winRect = CGRect(x: cx - unit * 0.44, y: cy - unit * 0.40, width: winW, height: winH)
    let winPath = CGPath(roundedRect: winRect, cornerWidth: unit * 0.04, cornerHeight: unit * 0.04, transform: nil)
    ctx.setFillColor(CGColor(red: 0.25, green: 0.78, blue: 1.0, alpha: 1.0))
    ctx.addPath(winPath)
    ctx.fillPath()

    // Curved throw arrow from window into TV
    let start = CGPoint(x: winRect.maxX - unit * 0.02, y: winRect.maxY - unit * 0.02)
    let end = CGPoint(x: tvRect.midX + unit * 0.06, y: tvRect.midY + unit * 0.03)
    let ctrl = CGPoint(x: start.x + unit * 0.06, y: end.y + unit * 0.08)

    ctx.setStrokeColor(CGColor(red: 0.40, green: 0.88, blue: 1.0, alpha: 1.0))
    ctx.setLineWidth(unit * 0.058)
    ctx.move(to: start)
    ctx.addQuadCurve(to: end, control: ctrl)
    ctx.strokePath()

    // Arrowhead
    let headSize = unit * 0.11
    ctx.move(to: CGPoint(x: end.x - headSize, y: end.y + headSize * 0.35))
    ctx.addLine(to: end)
    ctx.addLine(to: CGPoint(x: end.x - headSize * 0.35, y: end.y - headSize * 0.9))
    ctx.strokePath()

    ctx.restoreGState()
}

func savePNG(_ image: CGImage, to path: String) {
    let url = URL(fileURLWithPath: path)
    let rep = NSBitmapImageRep(cgImage: image)
    guard let data = rep.representation(using: .png, properties: [:]) else {
        fputs("Failed to encode PNG: \(path)\n", stderr)
        exit(1)
    }
    try! data.write(to: url)
}

func makeBackground(width: Int, height: Int, rounded: Bool) -> CGContext {
    let cs = CGColorSpaceCreateDeviceRGB()
    let ctx = CGContext(
        data: nil,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: cs,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!

    let bounds = CGRect(x: 0, y: 0, width: width, height: height)
    if rounded {
        let inset = CGFloat(width) * 0.08
        let r = CGFloat(width) * 0.20
        let clipRect = bounds.insetBy(dx: inset, dy: inset)
        let path = CGPath(roundedRect: clipRect, cornerWidth: r, cornerHeight: r, transform: nil)
        ctx.addPath(path)
        ctx.clip()
    }

    let colors = [
        CGColor(red: 0.07, green: 0.11, blue: 0.22, alpha: 1.0),
        CGColor(red: 0.12, green: 0.22, blue: 0.42, alpha: 1.0),
    ] as CFArray
    let grad = CGGradient(colorsSpace: cs, colors: colors, locations: [0.0, 1.0])!
    ctx.drawLinearGradient(
        grad,
        start: CGPoint(x: 0, y: 0),
        end: CGPoint(x: CGFloat(width), y: CGFloat(height)),
        options: []
    )
    return ctx
}

let args = CommandLine.arguments
if args.count == 2 {
    // macOS 1024x1024 icon
    let ctx = makeBackground(width: 1024, height: 1024, rounded: true)
    drawThrowMark(ctx: ctx, rect: CGRect(x: 0, y: 0, width: 1024, height: 1024), scale: 0.72)
    savePNG(ctx.makeImage()!, to: args[1])
} else if args.count == 3 && args[1] == "--tv" {
    let dir = args[2]
    try! FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)

    // TV launcher icon (192x192)
    let iconCtx = makeBackground(width: 192, height: 192, rounded: false)
    drawThrowMark(ctx: iconCtx, rect: CGRect(x: 0, y: 0, width: 192, height: 192), scale: 0.78)
    savePNG(iconCtx.makeImage()!, to: "\(dir)/ic_launcher.png")

    // TV banner (320x180)
    let banCtx = makeBackground(width: 320, height: 180, rounded: false)
    drawThrowMark(ctx: banCtx, rect: CGRect(x: 24, y: 15, width: 150, height: 150), scale: 0.78)

    let nsCtx = NSGraphicsContext(cgContext: banCtx, flipped: false)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = nsCtx
    let attrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 42, weight: .bold),
        .foregroundColor: NSColor.white,
    ]
    let str = NSAttributedString(string: "Throw", attributes: attrs)
    str.draw(at: NSPoint(x: 168, y: 66))
    NSGraphicsContext.restoreGraphicsState()

    savePNG(banCtx.makeImage()!, to: "\(dir)/tv_banner.png")
} else {
    fputs("Usage:\n  make-icon.swift <out_1024.png>\n  make-icon.swift --tv <res_drawable_dir>\n", stderr)
    exit(1)
}
