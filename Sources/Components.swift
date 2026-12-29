import AppKit

class FlatView: NSView {
    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}
class HoverView: FlatView {
    private var track: NSTrackingArea?
    var hot = false { didSet { if hot != oldValue { needsDisplay = true } } }
    var down = false { didSet { needsDisplay = true } }
    var tap: (() -> Void)?
    var menuAction: ((NSEvent) -> Void)?
    var pointer: NSCursor { .pointingHand }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let track { removeTrackingArea(track) }
        let area = NSTrackingArea(
            rect: .zero, options: [.inVisibleRect, .mouseEnteredAndExited, .activeAlways], owner: self,
            userInfo: nil)
        track = area
        addTrackingArea(area)
    }
    override func resetCursorRects() { addCursorRect(bounds, cursor: pointer) }
    override func mouseEntered(with event: NSEvent) { hot = true }
    override func mouseExited(with event: NSEvent) { hot = false }
    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) {
            rightMouseDown(with: event)
            return
        }
        down = true
    }
    override func mouseUp(with event: NSEvent) {
        let act = down && bounds.contains(convert(event.locationInWindow, from: nil))
        down = false
        if act { tap?() }
    }
    override func rightMouseDown(with event: NSEvent) {
        down = false
        menuAction?(event)
    }
    func name(_ title: String, hint: String? = nil) {
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(title)
        toolTip = hint ?? title
    }
    override func accessibilityPerformPress() -> Bool {
        tap?()
        return tap != nil
    }
}

final class ClipPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    var dismiss: (() -> Void)?
    override func cancelOperation(_ sender: Any?) { dismiss?() }
}
final class ClipButton: HoverView {
    enum Mode { case icon, plain, main, soft, active, quiet, tab, tabSelected, positive, danger }
    var text = "", icon = ""
    var mode: Mode = .plain
    var size: CGFloat = 13
    var symbolSize: CGFloat = 15
    var tail = false
    var isDisabled = false {
        didSet {
            alphaValue = isDisabled ? 0.44 : 1
            setAccessibilityEnabled(!isDisabled)
        }
    }
    func update(_ t: String, _ g: String, _ type: Mode, _ hint: String? = nil) {
        mode = type
        text = t
        icon = g
        name(t.isEmpty ? (hint ?? "") : t, hint: hint)
        needsDisplay = true
    }
    override func mouseDown(with event: NSEvent) { if !isDisabled { super.mouseDown(with: event) } }
    override func accessibilityPerformPress() -> Bool { !isDisabled && super.accessibilityPerformPress() }
    override func draw(_ dirtyRect: NSRect) {
        var color: NSColor = .quiet
        var weight: NSFont.Weight = .medium
        let h = hot && !isDisabled
        switch mode {
        case .main:
            bounds.fill(
                down ? NSColor(rgb: 0xAE3C2A) : h ? NSColor(rgb: 0xC94431) : NSColor(rgb: 0xD44F3C), r: 10)
            color = .white
            weight = .semibold
        case .soft:
            bounds.fill(h ? .hover : .paper, r: 9)
            bounds.line(.rim, r: 9)
            color = .ink
        case .active, .tabSelected:
            bounds.fill(h ? .trace : .mist, r: 9)
            color = .accent
            weight = .semibold
        case .positive:
            bounds.fill(NSColor.good.withAlphaComponent(h ? 0.14 : 0.085), r: 9)
            color = .good
        case .danger:
            color = .alert
            if h { bounds.fill(NSColor.alert.withAlphaComponent(0.1), r: 9) }
        case .quiet:
            bounds.fill(h ? .rim : .hover, r: 9)
            color = .ink
        default:
            if h {
                bounds.fill(.hover, r: 8)
                color = .ink
            }
        }
        if text.isEmpty {
            glyph(icon, bounds.center, symbolSize, color)
            return
        }
        let im = icon.isEmpty ? 0 : symbolSize + 5
        let tw = measure(text, size, weight)
        let x = max(3, floor((bounds.width - im - tw) / 2))
        if im > 0 {
            glyph(
                icon,
                CGPoint(x: tail ? bounds.width - x - symbolSize / 2 : x + symbolSize / 2, y: bounds.midY),
                symbolSize, color)
        }
        label(text, x + (tail ? 0 : im), bounds.midY, bounds.width - im - x, size, color, weight)
    }
}
final class Choice: HoverView {
    var chosen = false {
        didSet {
            needsDisplay = true
            setAccessibilityValue(chosen ? 1 : 0)
        }
    }
    var title = "", desc = ""
    override func draw(_ dirtyRect: NSRect) {
        bounds.fill(chosen ? .mist : hot ? .hover : .paper, r: 12)
        bounds.line(chosen ? .accent : .rim, r: 12, w: chosen ? 1.4 : 1)
        let mid = bounds.midY
        let c: NSColor = chosen ? .primaryFill : .muted
        dot(22, mid, 8, c)
        dot(22, mid, chosen ? 3.2 : 6.5, chosen ? .white : .paper)
        label(title, 41, mid - 10, bounds.width - 50, 14, chosen ? .accent : .ink, .semibold)
        label(desc, 41, mid + 11, bounds.width - 52, 12, .quiet)
    }
}
class MovableCanvas: FlatView {
    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if pt.y <= 54 { window?.performDrag(with: event) } else { super.mouseDown(with: event) }
    }
}
final class WelcomeView: MovableCanvas {
    var shortcut = "⌃⌥V"
    var returning = false
    override func draw(_ dirtyRect: NSRect) {
        let w = bounds.width
        let h = bounds.height
        bounds.fill(.base, r: 23)
        withGraphics {
            NSBezierPath(roundedRect: bounds, xRadius: 23, yRadius: 23).addClip()
            NSRect(x: 0, y: 0, width: 311, height: h).gradient(
                [.pair(0xFFF2E8, 0x3A2A2E), .pair(0xFAD9C8, 0x4C3030)], r: 0, angle: 72)
            NSBezierPath(rect: NSRect(x: 0, y: 0, width: 311, height: h)).addClip()
            let wash = NSColor.pair(0xF3B798, 0x734744)
            for r in [109.0, 139.0, 170.0] {
                let circle = NSBezierPath(
                    ovalIn: NSRect(x: 155.5 - r, y: 183 - r, width: r * 2, height: r * 2))
                wash.withAlphaComponent(0.38).setStroke()
                circle.lineWidth = 0.8
                circle.stroke()
            }
            ClipLogo.draw(NSRect(x: 26, y: 26, width: 33, height: 33))
            label("超级剪贴板", 69, 42, 212, 17, .ink, .semibold)
            ClipLogo.fan(center: CGPoint(x: 155, y: 186), scale: 0.99)
            glyph("sparkle", CGPoint(x: 58, y: 110), 15, .accent)
            glyph("sparkle", CGPoint(x: 265, y: 250), 11, .ochre)
            label("文字、图片和文件", 9, 310, 293, 18, .ink, .semibold, .center)
            label(
                shortcut == "仅菜单栏" ? "点菜单栏的剪贴板图标找回来" : "随时按 " + shortcut + " 找回来", 7, 342, 297, 13, .quiet,
                .regular, .center)
            let keyboard = Array(shortcut).map { String($0) }
            for i in 0..<min(keyboard.count, 3) where shortcut != "仅菜单栏" {
                let r = NSRect(x: 100 + CGFloat(i) * 39, y: 368, width: 33, height: 30)
                r.fill(NSColor.base.withAlphaComponent(0.75), r: 8)
                label(keyboard[i], r.minX, r.midY, r.width, 15, .ink, .medium, .center)
            }
        }
        let x: CGFloat = 342
        let d = w - x - 29
        label(returning ? "继续使用剪贴板" : "从下一次复制开始", x, 57, d, 24, .ink, .semibold)
        label("你可以随时暂停记录，或指定忽略的应用。", x, 95, d, 13.3, .quiet)
        glyph("lock.shield", CGPoint(x: x + 8, y: 305), 16, .good)
        label("只在本机处理，跳过有保密标记的内容。", x + 24, 305, d - 23, 12.5, .quiet)
        label("敏感信息可能漏判，复制前可先暂停。", x + 24, 326, d - 23, 12.5, .quiet)
        bounds.line(.rim, r: 23)
    }
}
final class MainCanvas: MovableCanvas {
    var title = "最近复制"
    var leftNote = ""
    var message = ""
    var footer = ""
    var prompt = ""
    var divider: CGFloat = 339
    var demo = false
    var keyhint = "⌃⌥V"
    var alert = false
    override func draw(_ dirtyRect: NSRect) {
        let w = bounds.width
        let h = bounds.height
        bounds.fill(.base, r: 21)
        withGraphics {
            NSBezierPath(roundedRect: bounds, xRadius: 21, yRadius: 21).addClip()
            NSRect(x: divider, y: 109, width: w - divider, height: h - 163).fill(.sky)
            NSRect(x: 0, y: 108, width: w, height: 1).fill(.rim)
            NSRect(x: divider, y: 109, width: 1, height: h - 163).fill(.rim)
            NSRect(x: 0, y: h - 54, width: w, height: 1).fill(.rim)
            ClipLogo.draw(NSRect(x: 20, y: 15, width: 26, height: 26))
            label("超级剪贴板", 55, 28, 106, 16, .ink, .semibold)
            label(
                demo ? "仅显示示例，不读取剪贴板" : (keyhint == "仅菜单栏" ? "从菜单栏打开" : keyhint + "  唤起"), 337, 28, w - 467,
                12, .quiet, .regular, .right)
            NSRect(x: 16, y: 58, width: 300, height: 36).fill(.sky, r: 10)
            NSRect(x: 16, y: 58, width: 300, height: 36).line(.rim, r: 10)
            glyph("magnifyingglass", CGPoint(x: 35, y: 76), 16, .muted)
            label(title, 20, 132, 195, 12.4, .quiet, .medium)
            if !leftNote.isEmpty {
                label(leftNote, 16, 267, divider - 32, 15, .ink, .semibold, .center)
                label(prompt, 16, 295, divider - 32, 12.4, .quiet, .regular, .center)
            }
            if !message.isEmpty {
                glyph(
                    alert ? "exclamationmark.circle" : "checkmark.circle", CGPoint(x: 27, y: h - 27), 16,
                    alert ? .alert : .good)
                label(message, 42, h - 27, 430, 12.4, alert ? .alert : .good, .medium)
            } else {
                label(footer, 20, h - 27, 432, 12.4, .quiet)
            }
        }
        bounds.line(.rim, r: 21)
    }
}
final class ClipLine: HoverView {
    var entry: HistoryItem!
    var chosen = false {
        didSet {
            needsDisplay = true
            setAccessibilitySelected(chosen)
        }
    }
    var slot: Int?
    var isNext = false
    var isDone = false
    var thumb: NSImage?
    var shortcut = ""
    var pick: ((Int) -> Void)?
    var star: (() -> Void)?
    var index: Int = 0
    override func mouseUp(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        guard down && bounds.contains(p) else {
            down = false
            return
        }
        down = false
        if p.x >= bounds.width - 34 && slot == nil {
            star?()
            return
        }
        pick?(event.clickCount)
    }
    override func draw(_ dirtyRect: NSRect) {
        guard let c = entry else { return }
        let w = bounds.width
        let y = bounds.midY
        if chosen || hot { bounds.insetBy(dx: 0, dy: 1).fill(chosen ? .mist : .hover, r: 11) }
        let area = NSRect(x: 10, y: y - 18, width: 36, height: 36)
        if let slot {
            let color: NSColor = isNext ? .accent : isDone ? .good : .quiet
            area.fill(color.withAlphaComponent(0.09), r: 10)
            if isDone {
                glyph("checkmark", area.center, 15, color, .semibold)
            } else {
                label(String(slot + 1), area.minX, y, area.width, 15, color, .semibold, .center)
            }
        } else if let thumb {
            if c.payload.kind == .image {
                area.fill(.rim, r: 8)
                withGraphics {
                    NSBezierPath(roundedRect: area, xRadius: 8, yRadius: 8).addClip()
                    let scale = max(area.width / thumb.size.width, area.height / thumb.size.height)
                    let sw = thumb.size.width * scale
                    let sh = thumb.size.height * scale
                    drawImage(
                        thumb, NSRect(x: area.midX - sw / 2, y: area.midY - sh / 2, width: sw, height: sh))
                }
            } else {
                drawImage(thumb, area)
            }
        } else {
            let looksURL = c.payload.title.lowercased().hasPrefix("http")
            let color: NSColor = c.payload.kind == .text ? (looksURL ? .sea : .lavender) : .sea
            area.fill(color.withAlphaComponent(0.11), r: 10)
            glyph(looksURL ? "link" : c.payload.kind.symbol, area.center, 18, color)
        }
        let suffix = isNext ? "下一条" : isDone ? "已取出" : shortcut
        label(
            c.title, 56, y - 9, w - 115, 13.7, isDone ? .quiet : .ink, .medium, .left,
            c.payload.kind == .files ? .byTruncatingMiddle : .byTruncatingTail)
        let detail =
            c.source.name + "  ·  " + c.when() + (c.label.isEmpty ? "" : "  ·  " + c.payload.kind.rawValue)
        label(detail, 56, y + 10, w - 105, 11.8, .quiet)
        if slot == nil && (c.favorite || hot) {
            glyph(
                c.favorite ? "star.fill" : "star", CGPoint(x: w - 19, y: y), 15, c.favorite ? .ochre : .muted)
        } else {
            label(suffix, w - 58, y, 48, 11.3, isNext ? .accent : .muted, .regular, .right)
        }
    }
}
final class ListHost: FlatView {
    static let rowH: CGFloat = 59
    var cache = [Int: ClipLine]()
    var count = 0
    var configure: ((Int, ClipLine) -> Void)?
    func update(count: Int, width: CGFloat) {
        self.count = count
        frame = NSRect(x: 0, y: 0, width: width, height: max(1, Self.rowH * CGFloat(count)))
        fill(force: true)
    }
    func fill(force: Bool = false) {
        let r = visibleRect
        let valid = count > 0 && r.minY.isFinite && r.maxY.isFinite && !r.isNull
        let first = valid ? max(0, Int(floor(r.minY / Self.rowH)) - 1) : 0
        let end = valid ? min(count, Int(ceil(r.maxY / Self.rowH)) + 2) : 0
        for key in Array(cache.keys) where key < first || key >= end {
            cache.removeValue(forKey: key)?.removeFromSuperview()
        }
        guard first < end else { return }
        for i in first..<end where force || cache[i] == nil {
            let line = cache[i] ?? ClipLine()
            line.frame = NSRect(x: 0, y: CGFloat(i) * Self.rowH, width: bounds.width, height: Self.rowH)
            if line.superview == nil { addSubview(line) }
            cache[i] = line
            configure?(i, line)
            line.needsDisplay = true
        }
    }
    func scrollRow(_ i: Int) {
        guard i >= 0 && i < count else { return }
        scrollToVisible(NSRect(x: 0, y: CGFloat(i) * Self.rowH, width: bounds.width, height: Self.rowH))
        fill(force: true)
    }
}
