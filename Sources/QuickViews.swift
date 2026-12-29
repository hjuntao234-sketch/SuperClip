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
    // This local exercise shares the actual shortcut state machine. Its
    // "suggestions" are fixed strings; it never queries a search service.
    var searchMode = false
    var gesture = ShortcutFlow()
    var suggestion: Int?
    var showSuggestions = false
    var suggestions: [String] { [sample + " 怎么挑", sample + " 成熟的季节", sample + " 的产地"] }
    mutating func stepInSearch(_ stroke: InlineStroke, at time: Double, held: Bool = false) {
        let decision = gesture.route(stroke, now: time, held: held, field: .search)
        if decision.up == .release { navigateSuggestion(-1) }
        if case .hold = decision.up {
            message = "现在按 ↓ 打开剪贴板"
            return
        }
        if stroke == .paste {
            paste()
            suggestion = nil
            showSuggestions = true
            message = didReplace ? "下一次粘贴已用上你选的内容" : "单按 ↓ 选搜索建议，先按 ↑ 再按 ↓ 换贴"
            return
        }
        if decision.swallow {
            for signal in decision.signals {
                switch signal {
                case .show:
                    showSuggestions = false
                    suggestion = nil
                    move(1)
                    message = "这是剪贴板历史，按回车换入选中的文字"
                case .move(_, let delta): move(delta)
                case .use:
                    confirm()
                    gesture.reset()
                case .dismiss: cancel()
                case .prepare: break
                }
            }
            return
        }
        switch stroke {
        case .up: navigateSuggestion(-1)
        case .down: navigateSuggestion(1)
        case .confirm:
            if let suggestion { sample = suggestions[suggestion] }
            suggestion = nil
            showSuggestions = false
            message = "只模拟选中建议，没有发起搜索。按 ⌘V 重新练习"
        case .cancel:
            suggestion = nil
            showSuggestions = false
            message = "搜索建议已收起。按 ⌘V 重新练习"
        default: break
        }
    }
    private mutating func navigateSuggestion(_ delta: Int) {
        showSuggestions = true
        let n = suggestions.count
        suggestion = ((suggestion ?? (delta < 0 ? 0 : n - 1)) + delta + n) % n
        message = "这是搜索建议。按 ⌘V 重新粘贴，再试 ↑ ↓"
    }
    init(search: Bool = false) {
        searchMode = search
        let app = SourceApp(id: "demo", name: "示例")
        let forms =
            search
            ? ["橘子", "苹果", "蓝莓", "芒果"] : ["判断函数的单调性。", "画出函数的图像。\n标出它与 x 轴的交点。", "求函数的定义域。", "写出图像的对称轴。"]
        seed = forms.map { HistoryItem(.plain($0), source: app) }
        items = seed
        sample = forms[0]
        message = "已模拟 ⌘V，现在按 ↓ 看历史"
        if search { stepInSearch(.paste, at: ProcessInfo.processInfo.systemUptime) }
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
    let reset = ClipButton(), switchMode = ClipButton()
    private var pendingUp: Timer?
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
        button(switchMode, "试试搜索栏", "magnifyingglass", .soft, 340, 131, 136, 26)
        switchMode.size = 12
        switchMode.symbolSize = 12
        switchMode.tap = { [weak self] in
            guard let self else { return }
            self.startLesson(search: !self.lesson.searchMode)
        }
        reset.tap = { [weak self] in
            guard let self else { return }
            self.startLesson(search: self.lesson.searchMode)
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
    func startLesson(search: Bool) {
        pendingUp?.invalidate()
        pendingUp = nil
        lesson = PastePractice(search: search)
        refresh()
    }
    func performStroke(_ stroke: InlineStroke, held: Bool = false) {
        if lesson.searchMode {
            pendingUp?.invalidate()
            pendingUp = nil
            let now = ProcessInfo.processInfo.systemUptime
            lesson.stepInSearch(stroke, at: now, held: held)
            if let limit = lesson.gesture.upDeadline {
                let timer = Timer(timeInterval: max(0, limit - now), repeats: false) { [weak self] _ in
                    guard let self, self.lesson.gesture.upDeadline == limit else { return }
                    self.lesson.stepInSearch(.other, at: limit.nextUp)
                    self.refresh()
                }
                pendingUp = timer
                RunLoop.main.add(timer, forMode: .common)
            }
            refresh()
            return
        }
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
        let search = lesson.searchMode
        let prefix = lesson.gesture.upDeadline != nil
        let hasSuggestion = lesson.suggestion != nil
        switchMode.update(search ? "试试普通输入框" : "试试搜索栏", search ? "text.cursor" : "magnifyingglass", .soft)
        paste.update("⌘V   粘贴", "", !open && (lesson.didReplace || hasSuggestion) ? .active : .soft)
        upKey.update("↑", "", search && !open && !hasSuggestion && !prefix ? .active : .soft, "向上")
        let downLabel =
            open ? "↓    下一条" : !search || prefix ? "↓    看历史" : hasSuggestion ? "↓    下一条" : "↓    看建议"
        downKey.update(downLabel, "", (!search && !open && !lesson.didReplace) || prefix ? .active : .soft)
        enter.update(search && !open ? "↩    确认建议" : "↩    换这条", "", open ? .active : .soft)
        upKey.isDisabled = !open && !search
        enter.isDisabled = !open && !hasSuggestion
        action.update(mode.button, "", .main)
        later.update(mode == .ready ? "关闭换贴" : mode == .off ? "返回" : "稍后再说", "", .plain)
        needsDisplay = true
        setAccessibilityLabel("普通输入框按向下键换一条，搜索栏先按向上键，再按向下键。" + lesson.message + "。" + mode.note)
    }
    override func draw(_ dirtyRect: NSRect) {
        bounds.fill(.base, r: 22)
        bounds.line(.rim, r: 22)
        ClipLogo.draw(NSRect(x: 26, y: 19, width: 26, height: 26))
        label("超级剪贴板", 61, 32, 144, 15, .ink, .semibold)
        label("1.4.1   ·   跨应用换贴", 156, 32, 218, 12.2, .quiet, .medium)
        let search = lesson.searchMode
        label(search ? "搜索栏里，先按 ↑ 再按 ↓" : "粘贴后，按 ↓ 换一条", 29, 74, 485, 24, .ink, .semibold)
        label(
            search ? "单按 ↓ 选搜索建议。想换贴，松开 ⌘，在 0.4 秒内连按 ↑ 和 ↓。" : "用 ↑ ↓ 挑选，按回车替换。搜索栏请先按 ↑ 再按 ↓。", 30, 105, 504,
            13.2, .quiet)
        NSRect(x: 28, y: 124, width: 496, height: 286).fill(.sky, r: 15)
        label(search ? "搜索栏练习   ·   不联网" : "内置练习   ·   不改动剪贴板", 44, 144, 286, 12, .quiet, .medium)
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
        } else if lesson.showSuggestions {
            let card = NSRect(x: 43, y: 270, width: 466, height: 104)
            card.fill(.paper, r: 10)
            card.line(.rim, r: 10)
            for (i, text) in lesson.suggestions.enumerated() {
                let row = NSRect(x: 48, y: 274 + CGFloat(i) * 32, width: 456, height: 31)
                let selected = lesson.suggestion == i
                if selected { row.fill(.hover, r: 7) }
                glyph("magnifyingglass", CGPoint(x: 65, y: row.midY), 13, .quiet)
                label(text, 84, row.midY, 295, 13.8, .ink, selected ? .semibold : .regular)
                label("搜索建议", 399, row.midY, 90, 11.8, .quiet, .regular, .right)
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
            : mode == .ready ? "粘贴后 5 秒内换贴，Esc 取消。回车确认后，下次 ⌘V 仍用这一条。" : "只识别换贴按键，核对刚粘贴的文字。密码框和终端跳过。"
        label(detail, 31, 464, 495, 12.7, .quiet)
    }
}
