import AppKit

extension NSColor {
    convenience init(rgb: Int, alpha: CGFloat = 1) {
        self.init(
            srgbRed: CGFloat(rgb >> 16 & 255) / 255, green: CGFloat(rgb >> 8 & 255) / 255,
            blue: CGFloat(rgb & 255) / 255, alpha: alpha)
    }
    static func pair(_ light: Int, _ dark: Int) -> NSColor {
        NSColor(name: nil) { a in
            NSColor(rgb: a.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light)
        }
    }
    static let base = pair(0xFDFDFC, 0x202125)
    static let rim = pair(0xE9E6E2, 0x3B3D42)
    static let ink = pair(0x22232C, 0xF7F8FC)
    static let quiet = pair(0x666974, 0xABB1C4)
    static let muted = pair(0x777C85, 0xA0A7BD)
    static let accent = pair(0xBF4433, 0xFFA799)
    static let primaryFill = pair(0xDA5542, 0xE46755)
    static let mist = pair(0xFEF0EA, 0x452E2D)
    static let sky = pair(0xF7F7F6, 0x26282D)
    static let trace = pair(0xF2C7B9, 0x684440)
    static let hover = pair(0xECEFF5, 0x363943)
    static let alert = pair(0xC44750, 0xFF9894)
    static let paper = pair(0xFFFFFF, 0x2C2D32)
    static let lavender = pair(0x5F61AC, 0xB1AEFF)
    static let ochre = pair(0xB36E12, 0xEAC16F)
    static let sea = pair(0x227B9D, 0x79C8E5)
    static let good = pair(0x097558, 0x7FE2BD)
}
extension CGRect {
    func fill(_ color: NSColor, r: CGFloat = 0) {
        color.setFill()
        NSBezierPath(roundedRect: self, xRadius: r, yRadius: r).fill()
    }
    func line(_ color: NSColor, r: CGFloat = 0, w: CGFloat = 1, dashed: Bool = false) {
        color.setStroke()
        let p = NSBezierPath(roundedRect: insetBy(dx: w / 2, dy: w / 2), xRadius: r, yRadius: r)
        if dashed {
            p.setLineDash([4.3, 4.3], count: 2, phase: 0)
            p.lineCapStyle = .round
        }
        p.lineWidth = w
        p.stroke()
    }
    func gradient(_ colors: [NSColor], r: CGFloat, angle: CGFloat = 60) {
        let b = NSBezierPath(roundedRect: self, xRadius: r, yRadius: r)
        NSGradient(colors: colors)?.draw(in: b, angle: angle)
    }
    var center: CGPoint { CGPoint(x: midX, y: midY) }
}
func dot(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ c: NSColor) {
    c.setFill()
    NSBezierPath(ovalIn: NSRect(x: x - r, y: y - r, width: r * 2, height: r * 2)).fill()
}
func withGraphics(_ f: () -> Void) {
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    f()
}
func measure(_ s: String, _ size: CGFloat, _ weight: NSFont.Weight = .regular) -> CGFloat {
    ceil((s as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: size, weight: weight)]).width)
}
func label(
    _ text: String, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ size: CGFloat, _ color: NSColor = .ink,
    _ weight: NSFont.Weight = .regular, _ align: NSTextAlignment = .left,
    _ cut: NSLineBreakMode = .byTruncatingTail
) {
    guard width > 0 else { return }
    let p = NSMutableParagraphStyle()
    p.alignment = align
    p.lineBreakMode = cut
    let attrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color, .paragraphStyle: p,
    ]
    let h = ceil((text as NSString).size(withAttributes: attrs).height)
    (text as NSString).draw(
        in: CGRect(x: round(x), y: round(y - h / 2), width: floor(width), height: h + 1),
        withAttributes: attrs)
}
func drawImage(_ image: NSImage, _ rect: CGRect) {
    let scale = min(rect.width / max(1, image.size.width), rect.height / max(1, image.size.height))
    let w = round(image.size.width * scale)
    let h = round(image.size.height * scale)
    image.draw(
        in: CGRect(x: round(rect.midX - w / 2), y: round(rect.midY - h / 2), width: w, height: h),
        from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true,
        hints: [.interpolation: NSImageInterpolation.high])
}
func glyph(
    _ name: String, _ point: CGPoint, _ extent: CGFloat, _ color: NSColor, _ weight: NSFont.Weight = .medium
) {
    guard let icon = NSImage(systemSymbolName: name, accessibilityDescription: nil) else { return }
    let config = NSImage.SymbolConfiguration(pointSize: extent, weight: weight).applying(
        .init(paletteColors: [color]))
    drawImage(
        icon.withSymbolConfiguration(config) ?? icon,
        NSRect(x: point.x - extent / 2, y: point.y - extent / 2, width: extent, height: extent))
}

enum ClipLogo {
    static func draw(_ box: NSRect, tile: Bool = true) {
        withGraphics {
            let tr = NSAffineTransform()
            tr.translateX(by: box.minX, yBy: box.minY)
            tr.scale(by: box.width / 100)
            tr.concat()
            if tile {
                CGRect(x: 0, y: 0, width: 100, height: 100).gradient(
                    [NSColor(rgb: 0xFF9B66), NSColor(rgb: 0xEA5842), NSColor(rgb: 0xC63643)], r: 23, angle: 60
                )
            }
            func page(x: CGFloat, y: CGFloat, angle: CGFloat, c: NSColor) {
                withGraphics {
                    let r = NSAffineTransform()
                    r.translateX(by: x, yBy: y)
                    r.rotate(byDegrees: angle)
                    r.concat()
                    let sh = NSShadow()
                    sh.shadowColor = NSColor(rgb: 0x692117, alpha: 0.28)
                    sh.shadowBlurRadius = 5
                    sh.shadowOffset = NSSize(width: 0, height: -2)
                    sh.set()
                    CGRect(x: -25, y: -30, width: 50, height: 60).fill(c, r: 7)
                }
            }
            page(x: 42, y: 53, angle: -13, c: NSColor(rgb: 0xFFE39D))
            page(x: 58, y: 53, angle: 11, c: NSColor(rgb: 0xACDDDF))
            page(x: 50, y: 54, angle: -1, c: .white)
            CGRect(x: 37, y: 18, width: 26, height: 12).fill(NSColor(rgb: 0xE9523E), r: 4)
            CGRect(x: 36, y: 14, width: 28, height: 12).gradient(
                [NSColor(rgb: 0x524154), NSColor(rgb: 0x28253A)], r: 5, angle: 80)
            for i in 0...2 {
                let top = CGFloat(38 + i * 13)
                let color = NSColor(rgb: [0xF37554, 0xF7B542, 0x4BABA9][i])
                CGRect(x: 32, y: top, width: 7.5, height: 7.5).fill(color, r: 2.3)
                CGRect(x: 44, y: top + 1.55, width: i == 2 ? 16 : 23, height: 4.4).fill(
                    NSColor(rgb: 0xA8A7B5), r: 2.2)
            }
        }
    }
    static func image(_ size: CGFloat) -> NSImage {
        NSImage(size: NSSize(width: size, height: size), flipped: true) { r in
            draw(r)
            return true
        }
    }
    static func status(paused: Bool) -> NSImage {
        let b = NSImage(size: NSSize(width: 21, height: 20), flipped: true) { _ in
            CGRect(x: 3.1, y: 3, width: 14.8, height: 15.2).line(.black, r: 3.3, w: 1.5)
            CGRect(x: 7.2, y: 1.4, width: 6.6, height: 3.7).fill(.black, r: 1.2)
            if paused {
                for x in [7.5, 11.8] { CGRect(x: x, y: 7.5, width: 1.9, height: 6.1).fill(.black, r: 0.7) }
            } else {
                for i in 0...2 {
                    CGRect(x: 6.5, y: 7.1 + CGFloat(i) * 3.15, width: i == 2 ? 5.4 : 8, height: 1.4).fill(
                        .black, r: 0.7)
                }
            }
            return true
        }
        b.isTemplate = true
        return b
    }
    static func makeIcon(_ root: URL) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        for size in [16, 32, 128, 256, 512] {
            for scale in 1...2 {
                let n = size * scale
                let bm = NSBitmapImageRep(
                    bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n, bitsPerSample: 8, samplesPerPixel: 4,
                    hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0,
                    bitsPerPixel: 0)!
                withGraphics {
                    let ctx = NSGraphicsContext(bitmapImageRep: bm)!
                    NSGraphicsContext.current = ctx
                    ctx.cgContext.translateBy(x: 0, y: CGFloat(n))
                    ctx.cgContext.scaleBy(x: 1, y: -1)
                    let pad = CGFloat(n) * 0.094
                    let rect = NSRect(
                        x: pad, y: pad, width: CGFloat(n) - 2 * pad, height: CGFloat(n) - 2 * pad)
                    withGraphics {
                        let sh = NSShadow()
                        sh.shadowColor = NSColor.black.withAlphaComponent(0.22)
                        sh.shadowBlurRadius = CGFloat(n) * 0.025
                        sh.shadowOffset = NSSize(width: 0, height: -CGFloat(n) * 0.013)
                        sh.set()
                        rect.fill(NSColor(rgb: 0xDB513C), r: rect.width * 0.23)
                    }
                    draw(rect)
                }
                let file = "icon_\(size)x\(size)" + (scale == 2 ? "@2x" : "") + ".png"
                try bm.representation(using: .png, properties: [:])!.write(
                    to: root.appendingPathComponent(file))
            }
        }
    }
    static func landscape(_ box: NSRect) {
        withGraphics {
            let ctx = NSGraphicsContext.current!.cgContext
            ctx.clip(to: box)
            let tr = NSAffineTransform()
            tr.translateX(by: box.minX, yBy: box.minY)
            tr.scaleX(by: box.width / 400, yBy: box.height / 240)
            tr.concat()
            CGRect(x: 0, y: 0, width: 400, height: 240).gradient(
                [NSColor(rgb: 0x728BCC), NSColor(rgb: 0xFBD2B2), NSColor(rgb: 0xFCB586)], r: 0, angle: 90)
            dot(287, 89, 35, NSColor(rgb: 0xFFF0BD))
            let layers: [(Int, [CGPoint])] = [
                (
                    0xA07E96,
                    [
                        CGPoint(x: 0, y: 128), CGPoint(x: 65, y: 83), CGPoint(x: 120, y: 123),
                        CGPoint(x: 170, y: 94), CGPoint(x: 240, y: 135), CGPoint(x: 340, y: 112),
                        CGPoint(x: 400, y: 142),
                    ]
                ),
                (
                    0x686493,
                    [
                        CGPoint(x: 0, y: 130), CGPoint(x: 85, y: 90), CGPoint(x: 183, y: 151),
                        CGPoint(x: 252, y: 132), CGPoint(x: 329, y: 167), CGPoint(x: 400, y: 102),
                    ]
                ),
                (
                    0x384765,
                    [
                        CGPoint(x: 0, y: 160), CGPoint(x: 72, y: 136), CGPoint(x: 200, y: 204),
                        CGPoint(x: 265, y: 179), CGPoint(x: 310, y: 185), CGPoint(x: 400, y: 128),
                    ]
                ),
                (
                    0x1E3646,
                    [
                        CGPoint(x: 0, y: 191), CGPoint(x: 90, y: 212), CGPoint(x: 158, y: 205),
                        CGPoint(x: 258, y: 231), CGPoint(x: 400, y: 181),
                    ]
                ),
            ]
            for (rgb, points) in layers {
                let p = NSBezierPath()
                p.move(to: CGPoint(x: 0, y: 240))
                for v in points { p.line(to: v) }
                p.line(to: CGPoint(x: 400, y: 240))
                p.close()
                NSColor(rgb: rgb).setFill()
                p.fill()
            }
            for i in 0..<42 {
                let x = CGFloat((i * 43) % 400)
                let y = CGFloat(200 + Int(22 * sin(Double(x) / 125.0)))
                let size = CGFloat(12 + (i * 31) % 38)
                let tree = NSBezierPath()
                tree.move(to: CGPoint(x: x, y: y - size))
                tree.line(to: CGPoint(x: x - 0.18 * size, y: y + 2))
                tree.line(to: CGPoint(x: x + 0.18 * size, y: y + 2))
                tree.close()
                NSColor(rgb: 0x1E3646).setFill()
                tree.fill()
            }
        }
    }
    static func demoPNG() -> Data {
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 800, pixelsHigh: 480, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        withGraphics {
            let ctx = NSGraphicsContext(bitmapImageRep: rep)!
            NSGraphicsContext.current = ctx
            ctx.cgContext.translateBy(x: 0, y: 480)
            ctx.cgContext.scaleBy(x: 2, y: -2)
            landscape(NSRect(x: 0, y: 0, width: 400, height: 240))
        }
        return rep.representation(using: .png, properties: [:])!
    }
    static func fan(center: CGPoint, scale: CGFloat = 1) {
        withGraphics {
            let origin = NSAffineTransform()
            origin.translateX(by: center.x, yBy: center.y)
            origin.scale(by: scale)
            origin.concat()
            let bg = NSColor(rgb: 0x6A2922, alpha: 0.16)
            for (i, x, angle, y) in [(0, -59.0, -16.0, 4.0), (1, 59.0, 16.0, 4.0), (2, 0.0, -1.0, -7.0)] {
                withGraphics {
                    let rot = NSAffineTransform()
                    rot.translateX(by: x, yBy: y)
                    rot.rotate(byDegrees: angle)
                    rot.concat()
                    let sh = NSShadow()
                    sh.shadowColor = bg
                    sh.shadowBlurRadius = 12
                    sh.shadowOffset = NSSize(width: 0, height: -6)
                    withGraphics {
                        sh.set()
                        CGRect(x: -51, y: -60, width: 102, height: 120).fill(.white, r: 13)
                    }
                    if i == 0 {
                        glyph("folder.fill", CGPoint(x: -9, y: -13), 55, NSColor(rgb: 0x4BA7DE))
                        for j in 0...1 {
                            CGRect(x: -37, y: 19 + CGFloat(j) * 10, width: j == 0 ? 68 : 54, height: 5.6)
                                .fill(NSColor(rgb: 0xD3E2EE), r: 2.8)
                        }
                    } else if i == 1 {
                        withGraphics {
                            let rect = NSRect(x: -43, y: -50, width: 86, height: 77)
                            NSBezierPath(roundedRect: rect, xRadius: 8, yRadius: 8).addClip()
                            landscape(CGRect(x: -68, y: -50, width: 118, height: 77))
                        }
                        CGRect(x: -38, y: 36, width: 66, height: 5.5).fill(NSColor(rgb: 0xDED7DB), r: 2.5)
                    } else {
                        label("Aa", -34, -24, 72, 29, NSColor(rgb: 0xCB503B), .bold)
                        for (j, width) in [65, 53, 69, 36].enumerated() {
                            CGRect(x: -34, y: 6 + CGFloat(j) * 10, width: CGFloat(width), height: 5).fill(
                                NSColor(rgb: 0xDAD7D3), r: 2.5)
                        }
                        CGRect(x: -14, y: -64, width: 28, height: 12).fill(NSColor(rgb: 0xF69263), r: 6)
                    }
                }
            }
        }
    }
}
