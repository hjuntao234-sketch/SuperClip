import AppKit

enum PopLayout {
    static let width: CGFloat = 462
    static let row: CGFloat = 40
    static func height(_ count: Int) -> CGFloat { 82 + row * CGFloat(min(6, count)) }
    static func place(anchor: NSRect, area: NSRect, rows: Int) -> NSRect {
        let margin: CGFloat = 9
        let w = min(width, area.width - 2 * margin)
        let h = min(height(rows), area.height - 2 * margin)
        let x = min(area.maxX - w - margin, max(area.minX + margin, anchor.minX - 18))
        let below = anchor.minY - h - 8
        let above = anchor.maxY + 8
        let spaceBelow = anchor.minY - area.minY
        let spaceAbove = area.maxY - anchor.maxY
        let y =
            below >= area.minY + margin || (spaceAbove < h + margin && spaceBelow > spaceAbove)
            ? below : above
        return NSRect(
            x: round(x), y: round(max(area.minY + margin, min(y, area.maxY - h - margin))), width: w,
            height: h)
    }
    static func drawRow(_ option: PasteOption, _ selected: Bool, rect r: NSRect, practice: Bool = false) {
        if selected { r.fill(.mist, r: 9) }
        let color: NSColor = selected ? .accent : .quiet
        let x = r.minX
        if option.favorite {
            glyph("star.fill", CGPoint(x: x + 17, y: r.midY), 14, .ochre)
        } else {
            glyph("text.alignleft", CGPoint(x: x + 17, y: r.midY), 15, color)
        }
        let trailing: CGFloat = practice ? 33 : 98
        label(
            option.firstLine, x + 34, r.midY, r.width - trailing - 38, 13.8, selected ? .accent : .ink,
            selected ? .semibold : .regular)
        if !practice { label(option.source, r.maxX - 94, r.midY, 65, 11.8, .quiet, .regular, .right) }
        if selected { glyph("return", CGPoint(x: r.maxX - 15, y: r.midY), 14, .accent, .semibold) }
    }
}

final class ChoiceSurface: FlatView {
    enum Style: Equatable { case normal, web, copyOnly, verifying }
    var style: Style = .normal { didSet { needsDisplay = true } }
    var choices = PasteChoices([]) { didSet { needsDisplay = true } }
    override func draw(_ dirtyRect: NSRect) {
        bounds.fill(.base, r: 16)
        let w = bounds.width
        let h = bounds.height
        ClipLogo.draw(NSRect(x: 15, y: 12, width: 19, height: 19))
        let title = style == .copyOnly ? "从历史复制" : style == .verifying ? "正在核对选中文字" : "换一条粘贴"
        label(title, 42, 21, w - 150, 13.4, .ink, .semibold)
        label("\(choices.index+1) / \(choices.items.count)", w - 105, 21, 86, 12, .quiet, .medium, .right)
        for i in choices.visible {
            let r = NSRect(
                x: 8, y: 42 + PopLayout.row * CGFloat(i - choices.top), width: w - 16,
                height: PopLayout.row - 2)
            PopLayout.drawRow(choices.items[i], i == choices.index, rect: r)
        }
        if choices.items.count > choices.size {
            let height = PopLayout.row * CGFloat(choices.size)
            let block = max(13, height * CGFloat(choices.size) / CGFloat(choices.items.count))
            let offset = (height - block) * CGFloat(choices.top) / CGFloat(choices.items.count - choices.size)
            NSRect(x: w - 5.4, y: 42 + offset, width: 2.5, height: block).fill(
                .muted.withAlphaComponent(0.45), r: 1.25)
        }
        NSRect(x: 13, y: h - 35, width: w - 26, height: 1).fill(.rim)
        let help: String
        switch style {
        case .normal: help = "↑ ↓  选择       ↩  换入整条       Esc  取消"
        case .web: help = "↑ ↓  选择       ↩  核对并替换       Esc  取消"
        case .copyOnly: help = "未识别到粘贴范围。↩ 仅复制，不更改输入框    Esc 取消"
        case .verifying: help = "等待输入框确认选区…"
        }
        label(help, 17, h - 17, w - 33, 11.8, style == .copyOnly ? .ochre : .quiet)
        bounds.line(.rim, r: 16)
    }
}
final class ChoiceBubble {
    let view = ChoiceSurface()
    private(set) var panel: NSPanel?
    func show(_ options: PasteChoices, near cursor: NSRect?, style: ChoiceSurface.Style = .normal) {
        view.style = style
        view.choices = options
        let mouse = NSEvent.mouseLocation
        let area =
            (NSScreen.screens.first(where: { $0.frame.contains(cursor?.center ?? mouse) }) ?? NSScreen.main)?
            .visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        var ref = cursor ?? NSRect(origin: mouse, size: NSSize(width: 1, height: 14))
        if !area.intersects(ref) { ref = NSRect(origin: area.center, size: NSSize(width: 1, height: 18)) }
        let r = PopLayout.place(anchor: ref, area: area, rows: options.items.count)
        if panel == nil {
            let p = NSPanel(
                contentRect: r, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
                defer: false)
            p.title = "粘贴历史候选"
            p.backgroundColor = .clear
            p.isOpaque = false
            p.hasShadow = true
            p.level = .popUpMenu
            p.hidesOnDeactivate = false
            p.ignoresMouseEvents = true
            p.isReleasedWhenClosed = false
            p.isRestorable = false
            p.isExcludedFromWindowsMenu = true
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
            p.contentView = view
            panel = p
        }
        panel?.setFrame(r, display: true)
        view.frame = NSRect(origin: .zero, size: r.size)
        #if !CLIP_TEST
            panel?.orderFrontRegardless()
        #endif
    }
    func refresh(_ options: PasteChoices) { view.choices = options }
    func close() {
        panel?.orderOut(nil)
        view.choices = PasteChoices([])
    }
}

struct PastePractice {
    let seed: [HistoryItem]
    var items: [HistoryItem]
    var choices: PasteChoices?
    var sample: String
    var message: String
    var didReplace = false
    init() {
        let app = SourceApp(id: "demo", name: "示例")
        let forms = ["判断函数的单调性。", "画出函数的图像。\n标出它与 x 轴的交点。", "求函数的定义域。", "写出图像的对称轴。"]
        seed = forms.map { HistoryItem(.plain($0), source: app) }
        items = seed
        sample = forms[0]
        message = "已模拟 ⌘V，现在按 ↓ 看历史"
    }
    mutating func paste() {
        choices = nil
        if case .text(let s, _, _) = items.first?.payload { sample = s }
        message = didReplace ? "再次 ⌘V，默认就是刚才选的内容" : "已模拟 ⌘V，现在按 ↓ 看历史"
    }
    mutating func move(_ delta: Int) {
        if choices == nil {
            if delta < 0 { return }
            choices = PasteChoices(PasteOption.options(history: items, except: sample), size: 3)
        } else {
            choices?.move(delta)
        }
        message = "只显示首行，回车会换入整条内容"
    }
    mutating func confirm() {
        guard let current = choices?.current, let i = items.firstIndex(where: { $0.id == current.id }) else {
            return
        }
        let picked = items.remove(at: i)
        items.insert(picked, at: 0)
        sample = current.text
        choices = nil
        didReplace = true
        message = "已换好。再按 ⌘V 试试新的默认项"
    }
    mutating func cancel() {
        choices = nil
        message = "已取消，保留刚才的粘贴内容"
    }
}

enum InlineStatus: Equatable {
    case off, ready, untrusted, waiting, paused, unavailable
    var button: String {
        switch self {
        case .off: return "启用换贴"
        case .ready: return "开始使用"
        case .untrusted: return "允许辅助功能…"
        case .waiting: return "打开系统设置…"
        case .paused: return "恢复记录"
        case .unavailable: return "检查权限…"
        }
    }
    var badge: String {
        switch self {
        case .ready: return "⌘V 后按 ↓ 换一条"
        case .off: return "粘贴后换一条"
        case .paused: return "换贴已暂停"
        default: return "⌘V  ↓  启用换贴"
        }
    }
    var note: String {
        switch self {
        case .off: return "跨应用换贴已关闭"
        case .ready: return "跨应用换贴已就绪"
        case .untrusted: return "跨应用换贴需要「辅助功能」权限"
        case .waiting: return "请在「辅助功能」中打开超级剪贴板"
        case .paused: return "记录暂停时，跨应用换贴也会暂停"
        case .unavailable: return "快捷键没有接通，请检查系统权限"
        }
    }
}

final class PracticeSurface: MovableCanvas {
    let close = ClipButton(), action = ClipButton(), later = ClipButton()
    let paste = ClipButton(), downKey = ClipButton(), upKey = ClipButton(), enter = ClipButton()
    let reset = ClipButton()
    var lesson = PastePractice()
    var mode: InlineStatus = .untrusted
    override init(frame: NSRect) {
        super.init(frame: frame)
        func button(
            _ b: ClipButton, _ title: String, _ icon: String, _ style: ClipButton.Mode, _ x: CGFloat,
            _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ tip: String? = nil
        ) {
            b.frame = NSRect(x: x, y: y, width: w, height: h)
            b.update(title, icon, style, tip)
            addSubview(b)
        }
        button(close, "", "xmark", .icon, 508, 11, 33, 33, "收起")
        close.symbolSize = 13
        button(reset, "", "arrow.counterclockwise", .icon, 484, 131, 30, 26, "重置练习")
        reset.tap = { [weak self] in
            self?.lesson = PastePractice()
            self?.refresh()
        }
        button(paste, "⌘V   粘贴", "", .soft, 44, 226, 121, 34)
        button(upKey, "↑", "", .soft, 174, 226, 44, 34, "上一条")
        button(downKey, "↓    看历史", "", .active, 227, 226, 126, 34)
        button(enter, "↩    换这条", "", .soft, 362, 226, 146, 34)
        button(action, "允许辅助功能…", "", .main, 330, 492, 192, 39)
        button(later, "稍后再说", "", .plain, 201, 492, 116, 39)
        paste.tap = { [weak self] in self?.performStroke(.paste) }
        upKey.tap = { [weak self] in self?.performStroke(.up) }
        downKey.tap = { [weak self] in self?.performStroke(.down) }
        enter.tap = { [weak self] in self?.performStroke(.confirm) }
        refresh()
    }
    required init?(coder: NSCoder) { fatalError() }
    func performStroke(_ stroke: InlineStroke) {
        switch stroke {
        case .paste: lesson.paste()
        case .up: lesson.move(-1)
        case .down: lesson.move(1)
        case .confirm: lesson.confirm()
        case .cancel: lesson.cancel()
        case .other: return
        }
        refresh()
    }
    func refresh() {
        let open = lesson.choices != nil
        paste.update("⌘V   粘贴", "", !open && lesson.didReplace ? .active : .soft)
        downKey.update(open ? "↓    下一条" : "↓    看历史", "", !open && !lesson.didReplace ? .active : .soft)
        enter.update("↩    换这条", "", open ? .active : .soft)
        upKey.isDisabled = !open
        enter.isDisabled = !open
        action.update(mode.button, "", .main)
        later.update(mode == .ready ? "关闭换贴" : mode == .off ? "返回" : "稍后再说", "", .plain)
        needsDisplay = true
        setAccessibilityLabel("粘贴后按向下键换一条。" + lesson.message + "。" + mode.note)
    }
    override func draw(_ dirtyRect: NSRect) {
        bounds.fill(.base, r: 22)
        bounds.line(.rim, r: 22)
        ClipLogo.draw(NSRect(x: 26, y: 19, width: 26, height: 26))
        label("超级剪贴板", 61, 32, 144, 15, .ink, .semibold)
        label("1.3   ·   跨应用换贴", 156, 32, 218, 12.2, .quiet, .medium)
        label("粘贴后，按 ↓ 换一条", 29, 74, 485, 24, .ink, .semibold)
        label("用 ↑ ↓ 挑选，按回车替换。下次 ⌘V 会直接粘贴你选的那条。", 30, 105, 504, 13.2, .quiet)
        NSRect(x: 28, y: 124, width: 496, height: 286).fill(.sky, r: 15)
        label("内置练习   ·   不改动剪贴板", 44, 144, 410, 12, .quiet, .medium)
        let field = NSRect(x: 43, y: 161, width: 466, height: 54)
        field.fill(.paper, r: 9)
        field.line(.rim, r: 9)
        let lines = lesson.sample.components(separatedBy: "\n")
        for (i, s) in lines.prefix(2).enumerated() {
            let y = field.midY + (lines.count == 1 ? 0 : i == 0 ? -10 : 10)
            let x: CGFloat = 58
            label(s, x, y, 426, 14.5, .ink, .medium)
            if i == lines.count - 1 {
                NSRect(x: x + measure(s, 14.5, .medium) + 1.5, y: y - 8, width: 1.5, height: 17).fill(
                    .accent, r: 0.7)
            }
        }
        if let list = lesson.choices {
            let card = NSRect(x: 43, y: 270, width: 466, height: 104)
            card.fill(.paper, r: 10)
            card.line(.rim, r: 10)
            for index in list.visible {
                let r = NSRect(x: 48, y: 274 + CGFloat(index) * 32, width: 456, height: 31)
                PopLayout.drawRow(list.items[index], index == list.index, rect: r, practice: true)
            }
        } else {
            let x: CGFloat = 276
            for (i, off) in [-8.0, 0.0, 8.0].enumerated() {
                let box = NSRect(x: x - 52 + off, y: 293 + 10 * CGFloat(i), width: 104, height: 33)
                box.fill(i == 0 ? .trace : i == 1 ? .mist : .paper, r: 8)
                box.line(i == 2 ? .rim : .trace, r: 8)
                if i == 2 {
                    glyph("text.alignleft", CGPoint(x: box.minX + 18, y: box.midY), 15, .accent)
                    for j in 0..<2 {
                        NSRect(
                            x: box.minX + 33, y: box.minY + 11 + CGFloat(7 * j), width: j == 0 ? 56 : 39,
                            height: 3.5
                        ).fill(.muted.withAlphaComponent(0.55), r: 1.8)
                    }
                }
            }
        }
        label(
            lesson.message, 44, 390, 464, 12.7, lesson.didReplace && lesson.choices == nil ? .good : .quiet,
            .medium, .center)
        glyph(
            mode == .ready ? "checkmark.circle" : "lock.shield", CGPoint(x: 38, y: 437), 17,
            mode == .ready ? .good : .accent)
        label(mode.note, 55, 437, 467, 13.6, .ink, .semibold)
        let detail =
            mode == .unavailable
            ? "请允许辅助功能。如果系统另有提示，再检查「输入监控」。"
            : mode == .ready ? "粘贴后 5 秒内按 ↓。按 Esc 取消，换窗口或继续打字也会收起。" : "只识别换贴按键，核对刚粘贴的文字。密码框和终端跳过。"
        label(detail, 31, 464, 495, 12.7, .quiet)
    }
}
