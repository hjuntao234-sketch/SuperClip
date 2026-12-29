import AppKit

func cleanScroll(_ view: NSScrollView) {
    view.drawsBackground = false
    view.borderType = .noBorder
    view.hasVerticalScroller = true
    view.hasHorizontalScroller = false
    view.scrollerStyle = .overlay
    view.verticalScrollElasticity = .allowed
    view.horizontalScrollElasticity = .none
    view.autohidesScrollers = true
    view.automaticallyAdjustsContentInsets = false
}
final class TextPreview: NSTextView {
    override func menu(for event: NSEvent) -> NSMenu? {
        guard isSelectable else { return nil }
        let m = NSMenu()
        m.addItem(withTitle: "复制所选文字", action: #selector(copy(_:)), keyEquivalent: "c")
        m.addItem(withTitle: "全选", action: #selector(selectAll(_:)), keyEquivalent: "a")
        return m
    }
}
final class Preview: FlatView {
    let scroll = NSScrollView()
    let body = TextPreview(frame: .zero)
    let pin = ClipButton(), more = ClipButton()
    var entry: HistoryItem?
    var title = "", hint = "", caption = "", metadata = ""
    var picture: NSImage?
    var large = false
    var sequence = false
    var demo = false
    var shown: UUID?
    var lastQuery = ""
    var card: NSRect { NSRect(x: 19, y: 59, width: bounds.width - 39, height: bounds.height - 110) }
    override init(frame: NSRect) {
        super.init(frame: frame)
        cleanScroll(scroll)
        scroll.frame = card.insetBy(dx: 11, dy: 13)
        body.frame = NSRect(origin: .zero, size: scroll.contentSize)
        body.drawsBackground = false
        body.isRichText = true
        body.isEditable = false
        body.isSelectable = true
        body.allowsUndo = false
        body.isHorizontallyResizable = false
        body.isVerticallyResizable = true
        body.textContainerInset = NSSize(width: 4, height: 3)
        body.autoresizingMask = [.width]
        body.textContainer?.containerSize = NSSize(
            width: scroll.contentSize.width - 8, height: CGFloat.greatestFiniteMagnitude)
        body.textContainer?.widthTracksTextView = true
        body.minSize = scroll.contentSize
        body.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        body.setAccessibilityLabel("记录预览")
        scroll.documentView = body
        addSubview(scroll)
        pin.frame = NSRect(x: bounds.width - 85, y: 12, width: 31, height: 32)
        more.frame = NSRect(x: bounds.width - 50, y: 12, width: 31, height: 32)
        more.update("", "ellipsis", .icon, "更多操作")
        more.symbolSize = 18
        addSubview(pin)
        addSubview(more)
        scroll.isHidden = true
    }
    required init?(coder: NSCoder) { fatalError() }
    func present(
        _ item: HistoryItem?, query: String, shelf: Shelf, slot: String = "", emptyTitle: String = "",
        emptyHint: String = "", demo: Bool = false
    ) {
        self.entry = item
        self.demo = demo
        sequence = shelf == .queue
        pin.isHidden = item == nil
        more.isHidden = item == nil
        title = emptyTitle
        hint = emptyHint
        caption = slot
        needsDisplay = true
        guard let item else {
            scroll.isHidden = true
            picture = nil
            shown = nil
            body.string = ""
            metadata = ""
            return
        }
        pin.update(
            "", item.favorite ? "star.fill" : "star", item.favorite ? .active : .icon,
            item.favorite ? "取消收藏  ⌘D" : "收藏  ⌘D")
        pin.symbolSize = 16
        if shown == item.id && lastQuery == query && body.isSelectable == !demo { return }
        shown = item.id
        lastQuery = query
        picture = nil
        large = false
        metadata = item.payload.details
        body.isSelectable = !demo
        switch item.payload {
        case .png(let data, _, _):
            scroll.isHidden = true
            body.string = ""
            picture = ImageTools.thumb(data, side: 1100)
        case .text(let s, _, _):
            scroll.isHidden = false
            let segment = Self.excerpt(s, query: query)
            large = segment.partial
            let content = segment.text.count < 55 && !segment.text.contains("\n")
            showText(segment.text, query: query, pt: content ? 20 : 15.5)
            if large { metadata += "   ·   局部预览，复制时保留全文" }
        case .files(let paths):
            scroll.isHidden = false
            let terms = query.folded.split(whereSeparator: \.isWhitespace)
            let start =
                paths.count <= 80 || terms.isEmpty
                ? 0 : paths.firstIndex { path in terms.contains { path.folded.contains($0) } } ?? 0
            let base = min(start, max(0, paths.count - 80))
            let text = paths.dropFirst(base).prefix(80).enumerated().map { i, p in
                let f = p as NSString
                return "\(i+base+1).  " + f.lastPathComponent + "\n"
                    + (f.deletingLastPathComponent as NSString).abbreviatingWithTildeInPath
            }.joined(separator: "\n\n")
            if paths.count > 80 { metadata += "   ·   第 \(base+1) 至 \(base+80) 项" }
            showText(text, query: query, pt: 14.4, files: true)
        }
    }
    // Preview a bounded window around the match without altering the stored original.
    static func excerpt(_ text: String, query: String) -> (text: String, partial: Bool) {
        if text.utf8.count <= 16000 { return (text, false) }
        let count = text.count
        if count <= 16000 { return (text, false) }
        var from = text.startIndex
        var prefix = ""
        var suffix = "…"
        for term in query.split(whereSeparator: \.isWhitespace).prefix(10) {
            guard
                let hit = text.range(
                    of: String(term), options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive])
            else { continue }
            let room = text.distance(from: text.startIndex, to: hit.lowerBound)
            if room > 12000 {
                let skip = min(room - 4200, count - 15998)
                from = text.index(text.startIndex, offsetBy: skip)
                prefix = "…"
            }
            break
        }
        if text.distance(from: from, to: text.endIndex) <= 15998 { suffix = "" }
        return (prefix + String(text[from...].prefix(15998)) + suffix, true)
    }
    func showText(_ text: String, query: String, pt: CGFloat, files: Bool = false) {
        let p = NSMutableParagraphStyle()
        p.lineSpacing = 5
        p.paragraphSpacing = 3
        p.lineBreakMode = .byWordWrapping
        let value = NSMutableAttributedString(
            string: text,
            attributes: [
                .font: NSFont.systemFont(ofSize: pt), .foregroundColor: NSColor.ink, .paragraphStyle: p,
            ])
        if files {
            let str = text as NSString
            var start = 0
            var i = 0
            while start < str.length {
                let r = str.lineRange(for: NSRange(location: start, length: 0))
                if i % 3 == 1 {
                    value.addAttributes(
                        [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.quiet], range: r)
                } else {
                    value.addAttribute(.font, value: NSFont.systemFont(ofSize: pt, weight: .medium), range: r)
                }
                start = NSMaxRange(r)
                i += 1
            }
        }
        let ns = text as NSString
        var first: NSRange?
        var budget = 200
        for term in query.split(whereSeparator: \.isWhitespace).prefix(10) {
            let key = String(term)
            var cursor = 0
            while budget > 0 && cursor < ns.length {
                let r = ns.range(
                    of: key, options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                    range: NSRange(location: cursor, length: ns.length - cursor))
                if r.location == NSNotFound || r.length == 0 { break }
                value.addAttributes(
                    [
                        .backgroundColor: NSColor.pair(0xFFEBAD, 0x72491F),
                        .foregroundColor: NSColor.pair(0x582D06, 0xFFF3B3),
                        .underlineStyle: NSUnderlineStyle.single.rawValue,
                    ], range: r)
                if first == nil { first = r }
                cursor = NSMaxRange(r)
                budget -= 1
            }
        }
        body.textStorage?.setAttributedString(value)
        body.setSelectedRange(NSRange(location: 0, length: 0))
        body.sizeToFit()
        body.scrollRangeToVisible(first ?? NSRange(location: 0, length: 0))
    }
    override func draw(_ dirtyRect: NSRect) {
        let w = bounds.width
        let h = bounds.height
        guard let c = entry else {
            if sequence {
                let lines = [
                    ("1", "开始连拷", "点左侧按钮，回到原应用逐条复制。"),
                    ("2", "取下一条", "切到要粘贴的地方，按 ⌃⌥N。"),
                    ("3", "粘贴", "按 ⌘V 放入这一条，再取下一条。"),
                ]
                label("把几次复制排成一队", 35, 56, w - 70, 20, .ink, .semibold)
                for (i, v) in lines.enumerated() {
                    let y = 111 + CGFloat(i) * 75
                    let box = NSRect(x: 34, y: y - 11, width: 32, height: 32)
                    box.fill(.mist, r: 10)
                    label(v.0, box.minX, box.midY, box.width, 15, .accent, .semibold, .center)
                    label(v.1, 81, y - 4, w - 110, 14.2, .ink, .semibold)
                    label(v.2, 81, y + 19, w - 110, 13, .quiet)
                }
                label("也可以在历史里选一条，按 ⌘J 加入队列。", 35, 355, w - 65, 13, .quiet)
            } else {
                ClipLogo.fan(center: CGPoint(x: w * 0.5, y: 148), scale: 0.76)
                label(title, 12, 247, w - 24, 18, .ink, .semibold, .center)
                label(hint, 12, 279, w - 24, 13.3, .quiet, .regular, .center)
            }
            return
        }
        let color: NSColor = c.payload.kind == .text ? .lavender : c.payload.kind == .image ? .ochre : .sea
        glyph(c.payload.kind.symbol, CGPoint(x: 29, y: 29), 17, color)
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = Calendar.current.isDateInToday(c.time) ? "今天 HH:mm:ss" : "M 月 d 日  HH:mm"
        let top = c.source.name + "   ·   " + f.string(from: c.time)
        label(top, 46, 29, w - 137, 12.6, .quiet, .medium)
        let r = card
        r.fill(.paper, r: 14)
        r.line(.rim, r: 14)
        if let picture {
            withGraphics {
                NSBezierPath(roundedRect: r.insetBy(dx: 6, dy: 6), xRadius: 10, yRadius: 10).addClip()
                drawImage(picture, r.insetBy(dx: 7, dy: 7))
            }
        } else if c.payload.kind == .image {
            label("无法预览这张图片", r.minX, r.midY, r.width, 14, .quiet, .medium, .center)
        }
        let limit = caption.isEmpty ? 0 : min(185, measure(caption, 12.3, .medium) + 10)
        label(metadata, 22, h - 25, w - 46 - limit, 12.4, .quiet)
        if limit > 0 { label(caption, w - 22 - limit, h - 25, limit, 12.3, .accent, .medium, .right) }
    }
}

enum Examples {
    static func make() -> ClipLibrary {
        let library = ClipLibrary()
        let notes = SourceApp(id: "sample.notebook", name: "备忘录")
        let slides = SourceApp(id: "sample.slide", name: "课件")
        let now = Date()
        let items: [(Payload, SourceApp)] = [
            (.plain("课堂小结\n\n用一句话说说，今天我们用对数解决了什么问题？"), notes),
            (.plain("2³ = 8，所以 log₂ 8 = 3。"), slides),
            (.files(["/示例资料/对数函数 · 学习单.pdf", "/示例资料/课堂练习.docx"]), .init(id: "sample.files", name: "访达")),
            (.plain("请把这两个式子写在一起，圈出位置变化的三个数。"), notes),
            (.png(ClipLogo.demoPNG(), width: 800, height: 480), .init(id: "sample.photo", name: "预览")),
            (
                .plain(
                    "从 1 开始，每次翻一倍。\n\n翻 3 次得到 8，翻 10 次得到 1024。\n现在倒过来问，得到 64 需要翻几次？\n\n先说说你是怎么算的，再试着写成一个对数式。"),
                notes
            ),
        ]
        for (i, pair) in items.enumerated() {
            library.record(pair.0, from: pair.1, at: now.addingTimeInterval(-Double(5 - i) * 117))
        }
        let rows = library.history
        library.rename(rows[1].id, "山间日落")
        library.togglePin(rows[4].id)
        for index in [0, 4, 5] { library.append(rows[index].id) }
        return library
    }
}
