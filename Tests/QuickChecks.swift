import AppKit
import Carbon.HIToolbox

final class FixtureEditor: InlineEditor {
    let view = NSTextView(frame: NSRect(x: 0, y: 0, width: 560, height: 500))
    let board: NSPasteboard
    var available = true, selectable = true
    var nativeAX = false
    var inserted = 0
    var accessLog = [NSRange]()
    var afterSelection: (() -> Void)?
    init(_ board: NSPasteboard, _ text: String, _ selection: NSRange) {
        self.board = board
        view.isRichText = false
        view.isEditable = true
        view.isSelectable = true
        view.string = text
        view.setSelectedRange(selection)
    }
    func point() -> PastePoint? {
        guard available else { return nil }
        if nativeAX {
            return PastePoint(
                selection: view.accessibilitySelectedTextRange(),
                count: view.accessibilityNumberOfCharacters())
        }
        return PastePoint(selection: view.selectedRange(), count: view.string.utf16.count)
    }
    func part(_ range: NSRange) -> String? {
        accessLog.append(range)
        guard available, range.location >= 0, range.length >= 0, NSMaxRange(range) <= view.string.utf16.count
        else { return nil }
        if nativeAX {
            return view.accessibilityString(for: range)
                ?? view.accessibilityAttributedString(for: range)?.string
        }
        return (view.string as NSString).substring(with: range)
    }
    func select(_ range: NSRange) -> Bool {
        guard selectable, available, NSMaxRange(range) <= view.string.utf16.count else { return false }
        if nativeAX { view.setAccessibilitySelectedTextRange(range) } else { view.setSelectedRange(range) }
        afterSelection?()
        return true
    }
    func insert(_ replacement: String) -> Bool {
        guard available, board.string(forType: .string) == replacement else { return false }
        inserted += 1
        return view.readSelection(from: board, type: .string)
    }
    func anchorRect(_ range: NSRange) -> CGRect? { NSRect(x: 320, y: 560, width: 1, height: 20) }
    func manualPaste() -> Bool { view.readSelection(from: board, type: .string) }
}

extension Checks {
    func verifyInline() throws {
        let quick = pc.quick
        let before = board.changeCount
        quick.showPractice()
        quick.practicePanel?.appearance = NSAppearance(named: .aqua)
        try screenshot(quick.lesson, "quick-intro")
        quick.lesson.downKey.tap?()
        try screenshot(quick.lesson, "quick-history")
        try expect(quick.lesson.lesson.choices?.index == 0, "first Down selects the previous record")
        quick.lesson.enter.tap?()
        try expect(
            quick.lesson.lesson.sample == "画出函数的图像。\n标出它与 x 轴的交点。", "interactive practice uses full body")
        quick.lesson.paste.tap?()
        try expect(quick.lesson.lesson.sample == "画出函数的图像。\n标出它与 x 轴的交点。", "practice repeats the new default")
        quick.practicePanel?.appearance = NSAppearance(named: .darkAqua)
        quick.status(.ready)
        try screenshot(quick.lesson, "quick-ready")
        quick.lesson.performStroke(.down)
        quick.lesson.performStroke(.cancel)
        try expect(
            quick.lesson.lesson.sample.hasPrefix("画出") && board.changeCount == before,
            "practice never touches the clipboard")
        try practiceSearch(quick.lesson)
        quick.closePractice()
        try expect(!quick.keys.running, "isolated check does not install a system hook")
        pc.toggleRecord()
        pc.clearConfirmed(keepFavorites: false)
        pc.sourceOverride = { self.source }
        quick.keys.configure(allowed: true, excluded: [])
        try receive("课堂小结")
        try receive("写出定义域。\n注意端点。")
        try receive("画出函数的图像。")
        try receive("这一步为什么成立？")
        try receive("设 x 是任意实数。")
        try receive("计算截距")
        try receive("比较 α 和 β")
        let full = "甲 👩🏻‍🏫\n第二行保留 🏔️"
        try receive(full)
        try receive("乙 🌧️")
        pc.switchShelf(.all)
        try shot("history-ready")
        let target = FixtureEditor(board, "左边🐣原句‧右边", ("左边🐣原句‧右边" as NSString).range(of: "原句"))
        let start = target.point()!
        try expect(
            !quick.keys.example(
                .paste, PasteCapture(editor: target, before: start, revision: board.changeCount)),
            "do not intercept initial Cmd-V")
        try expect(target.manualPaste(), "native AppKit input pastes latest into existing selection")
        try expect(target.view.string == "左边🐣乙 🌧️‧右边", "preserve prefix and suffix on initial paste")
        try expect(quick.keys.example(.down), "popup opens on first Down")
        guard let panel = quick.bubble.panel else {
            throw Failure.validation("no popup, point " + String(describing: target.point()))
        }
        panel.appearance = NSAppearance(named: .aqua)
        let options = quick.bubble.view.choices
        try expect(
            options.current?.firstLine == "甲 👩🏻‍🏫" && options.current?.text == full,
            "multi-line choice row only shows first line")
        try screenshot(quick.bubble.view, "quick-popup")
        for _ in 0..<12 { quick.keys.example(.down) }
        try expect(
            quick.bubble.view.choices.index == options.items.count - 1 && quick.bubble.view.choices.top > 0,
            "move to last choice without wrapping")
        panel.appearance = NSAppearance(named: .darkAqua)
        try screenshot(quick.bubble.view, "quick-popup-dark")
        for _ in 0..<12 { quick.keys.example(.up) }
        try expect(
            quick.bubble.view.choices.index == 0 && quick.bubble.view.choices.top == 0,
            "arrow navigation back to latest alternative")
        try expect(quick.keys.example(.confirm), "Enter consumed")
        try expect(
            target.view.string == "左边🐣" + full + "‧右边" && target.inserted == 1,
            "only the pasted UTF-16 span was replaced by complete text")
        try expect(
            board.string(forType: .string) == full && pc.library.history[0].payload == .plain(full),
            "chosen content becomes active clipboard")
        try expect(
            target.accessLog.allSatisfy {
                $0 == NSRange(location: "左边🐣".utf16.count, length: "乙 🌧️".utf16.count)
            }, "inspected only original paste range")
        let second = FixtureEditor(board, "", NSRange(location: 0, length: 0))
        try expect(
            second.manualPaste() && second.view.string == full,
            "next native paste uses chosen text in another field")
        try expect(
            quick.bubble.view.choices.items.isEmpty && !quick.keys.example(.down),
            "after confirmation restores normal arrow")
        let beforeNext = second.point()!
        quick.keys.example(
            .paste, PasteCapture(editor: second, before: beforeNext, revision: board.changeCount))
        try expect(second.manualPaste(), "paste while previous text is the default")
        quick.keys.example(.down)
        try expect(
            quick.bubble.view.choices.current?.text == "乙 🌧️", "last default returns as first alternative")
        quick.keys.example(.cancel)
        try expect(
            board.string(forType: .string) == full && second.view.string == full + full
                && second.inserted == 0, "Escape leaves pasted content and default alone")
        try receive("丙")
        let third = FixtureEditor(board, "", NSRange(location: 0, length: 0))
        try expect(
            third.manualPaste() && third.view.string == "丙", "later ordinary copy supersedes chosen default")
        try searchChecks()
        try testNativeSemantics()
        try testRules()
        try testInterruptions()
        pc.pauseRecord()
        try expect(!quick.keys.running, "test workflow never opened input monitoring")
    }
    func testNativeSemantics() throws {
        let target = FixtureEditor(board, "😀左侧〔原段〕末尾", ("😀左侧〔原段〕末尾" as NSString).range(of: "〔原段〕"))
        target.nativeAX = true
        try expect(
            target.point()?.selection == target.view.selectedRange()
                && target.point()?.count == target.view.string.utf16.count,
            "native accessibility selection and length match UTF-16")
        let value = "甲🇨🇳\n多个字"
        put(value)
        let before = target.point()!
        try expect(target.manualPaste(), "native first paste")
        guard
            let mark = PasteMark.locate(
                before: before, after: target.point()!, paste: value, segment: target.part)
        else { throw Failure.validation("native accessibility mark") }
        try expect(mark.span.length == value.utf16.count, "native accessible mark length")
        let choice = "更换为乙 👨‍👩‍👧‍👦\n完整第二行"
        let changed = TextSwap.perform(
            mark: mark, using: target, choice: choice, stillCurrent: { true },
            makeDefault: { s in
                self.put(s)
                return true
            }, newDefaultIsIntact: { self.board.string(forType: .string) == choice })
        try expect(
            changed == .complete && target.inserted == 1 && target.view.string == "😀左侧" + choice + "末尾",
            "native AX selection and Cocoa readSelection replaced just the anchored range")
        try expect(
            mark.hasReplacement(choice, at: target.point(), segment: target.part), "verify final AX result")
        let other = FixtureEditor(board, "", NSRange(location: 0, length: 0))
        try expect(
            other.manualPaste() && other.view.string == choice, "native subsequent paste repeats replacement")
    }
    func testRules() throws {
        let latest = HistoryItem(.plain("当前"))
        let repeated = HistoryItem(.text("当前", rtf: Data([0, 1, 2]), html: nil))
        let other = HistoryItem(.plain("第一行\n还有下文"), label: "不应该显示备注")
        let formatted = HistoryItem(.text("第一行\r\n还有下文", rtf: Data([1, 2, 3]), html: nil))
        let alternatives = PasteOption.options(
            history: [
                latest, repeated, other, formatted, HistoryItem(.png(Data(), width: 10, height: 10)),
                HistoryItem(.files(["/sample.test"])),
            ], except: "当前")
        try expect(
            alternatives.count == 1 && alternatives[0].firstLine == "第一行",
            "first line only, ignore labels, files, images and duplicates")
        try expect(
            PasteOption.headline("\n \t\n 首行\t内容 \r\n下一行") == "首行 内容", "first non-empty line, trim and tab")
        try expect(
            PasteOption.headline(String(repeating: "备", count: 50000)).count == 160,
            "long headline remains bounded")
        var f = ShortcutFlow()
        try expect(
            !f.route(.down, now: 0).swallow && !f.route(.confirm, now: 0).swallow, "unrelated keys pass")
        let start = f.route(.paste, now: 1)
        try expect(!start.swallow && start.signals == [.prepare(1)], "arm without consuming Cmd-V")
        try expect(!f.route(.down, now: 6.01).swallow && !f.active, "first Down times out")
        _ = f.route(.paste, now: 10)
        try expect(f.route(.down, now: 10.1).signals == [.show(2)], "show previous entry on first Down")
        try expect(
            f.route(.down, now: 200).signals == [.move(2, 1)]
                && f.route(.up, now: 202).signals == [.move(2, -1)], "browsing has no time limit")
        try expect(
            f.route(.confirm, now: 205).signals == [.use(2)]
                && f.route(.confirm, now: 205.1, held: true).signals.isEmpty,
            "Enter repeat never applies twice")
        f.reset()
        _ = f.route(.paste, now: 210)
        _ = f.route(.down, now: 210.5)
        let cancel = f.route(.cancel, now: 211)
        try expect(
            cancel.swallow && cancel.signals == [.dismiss(3)] && !f.active, "consume escape only when picking"
        )
        _ = f.route(.paste, now: 212)
        try expect(
            !f.route(.confirm, now: 212.1).swallow && !f.active, "normal Enter without Down is preserved")
        _ = f.route(.paste, now: 213)
        try expect(!f.route(.other, now: 213.1).swallow && !f.active, "normal text typing cancels")
        _ = f.route(.paste, now: 214)
        try expect(!f.route(.up, now: 214.1).swallow && !f.active, "Up alone never opens")
        _ = f.route(.paste, now: 215)
        try expect(
            f.route(.paste, now: 215.2).signals == [.dismiss(7), .prepare(8)], "double paste reanchors")
        try expect(
            InlineKey.classify(kVK_ANSI_V, command: true, modified: false) == .paste, "plain Cmd-V recognized"
        )
        try expect(
            InlineKey.classify(kVK_ANSI_V, command: true, modified: true) == .other,
            "modified paste untouched")
        try expect(
            InlineKey.classify(kVK_DownArrow, command: true, modified: false) == .other,
            "command-down untouched")
        try expect(
            InlineKey.classify(kVK_ANSI_KeypadEnter, command: false, modified: false) == .confirm,
            "numeric keypad Enter supported")
        for item in [
            NSRect(x: 0, y: 0, width: 1200, height: 700), NSRect(x: -1280, y: -50, width: 1280, height: 800),
            NSRect(x: 300, y: -1000, width: 950, height: 900),
        ] {
            for anchor in [
                CGPoint(x: item.minX + 1, y: item.minY), CGPoint(x: item.maxX - 3, y: item.maxY - 24),
                item.center,
            ] {
                let ref = NSRect(origin: anchor, size: NSSize(width: 1, height: 18))
                let placed = PopLayout.place(anchor: ref, area: item, rows: 60)
                try expect(
                    item.contains(placed) && !placed.intersects(ref),
                    "popup stays inside screen without covering caret")
            }
        }
        let head = PastePoint(selection: NSRange(location: 2, length: 2), count: 6)
        let end = PastePoint(selection: NSRange(location: 5, length: 0), count: 7)
        let valid = PasteMark.locate(before: head, after: end, paste: "甲\r\n乙") { _ in "甲\n乙" }
        try expect(valid != nil, "line ending conversion")
        try expect(
            PasteMark.locate(before: head, after: end, paste: "甲\n乙") { _ in "甲\n丙" } == nil,
            "same length, changed string")
        try expect(
            PasteMark.locate(before: head, after: head, paste: "甲\n乙") { _ in "甲\n乙" } == nil,
            "nothing actually pasted")
        try expect(
            PasteMark.locate(before: head, after: .init(selection: end.selection, count: 8), paste: "甲\n乙") {
                _ in "甲\n乙"
            } == nil, "whole character count mismatched")
        try expect(
            PasteMark.locate(before: head, after: end, paste: "甲\n乙") { _ in nil } == nil,
            "unsupported range API")
        try expect(
            !PastePoint(selection: NSRange(location: NSNotFound, length: 0), count: nil).sane,
            "no invalid range")
        try expect(
            !PastePoint(selection: NSRange(location: 20, length: 2), count: 12).sane, "range outside document"
        )
    }
    func testInterruptions() throws {
        let quick = pc.quick
        func setup() throws -> FixtureEditor {
            quick.cancel()
            try receive("原句")
            let v = FixtureEditor(board, "前后", NSRange(location: 1, length: 0))
            let cap = PasteCapture(editor: v, before: v.point()!, revision: board.changeCount)
            quick.keys.example(.paste, cap)
            guard v.manualPaste(), quick.keys.example(.down), !quick.bubble.view.choices.items.isEmpty else {
                throw Failure.validation("failed to set up an interruption fixture")
            }
            return v
        }
        do {
            let f = try setup()
            f.available = false
            try expect(
                quick.keys.example(.confirm) && f.inserted == 0 && f.view.string == "前原句后"
                    && board.string(forType: .string) == "原句", "focus lost before Enter")
        }
        do {
            let f = try setup()
            f.view.setSelectedRange(NSRange(location: 4, length: 0))
            try expect(
                quick.keys.example(.confirm) && f.inserted == 0 && board.string(forType: .string) == "原句",
                "caret moved without an input event")
        }
        do {
            let f = try setup()
            f.view.string = "前新句后"
            f.view.setSelectedRange(NSRange(location: 3, length: 0))
            try expect(
                quick.keys.example(.confirm) && f.inserted == 0 && board.string(forType: .string) == "原句",
                "content changes, length and caret unchanged")
        }
        do {
            let f = try setup()
            put("完全不同的新复制")
            try expect(
                quick.keys.example(.confirm) && f.inserted == 0
                    && board.string(forType: .string) == "完全不同的新复制", "external clipboard change wins")
        }
        do {
            let f = try setup()
            f.selectable = false
            try expect(
                quick.keys.example(.confirm) && f.view.string == "前原句后"
                    && board.string(forType: .string) == "原句", "read-only selection prevented")
        }
        do {
            let f = try setup()
            f.afterSelection = { [weak f] in f?.available = false }
            try expect(
                quick.keys.example(.confirm) && f.inserted == 0 && board.string(forType: .string) == "原句",
                "focus lost during selection")
        }
        do {
            let f = try setup()
            let original = f.point()
            f.afterSelection = { [weak self] in self?.put("新内容") }
            try expect(
                quick.keys.example(.confirm) && f.inserted == 0 && board.string(forType: .string) == "新内容"
                    && f.point() == original, "clipboard change during selection restores caret")
        }
        do {
            let f = try setup()
            try expect(
                !quick.keys.example(.other) && !quick.keys.example(.confirm) && f.inserted == 0
                    && quick.bubble.view.choices.items.isEmpty, "click/typing exits without replacing")
        }
        do {
            let f = try setup()
            _ = quick.keys.example(.down)
            let chosen = quick.bubble.view.choices.current!.text
            try expect(
                quick.keys.example(.confirm) && f.view.string == "前" + chosen + "后",
                "second Down selects another complete entry")
            try expect(
                board.string(forType: .string) == chosen
                    && pc.recorder.acceptedText(revision: board.changeCount) == chosen,
                "clipboard and active history follow selection")
        }
        quick.cancel()
        pc.clearConfirmed(keepFavorites: false)
        try receive("只此一条")
        let a = FixtureEditor(board, "", NSRange(location: 0, length: 0))
        quick.keys.example(.paste, PasteCapture(editor: a, before: a.point()!, revision: board.changeCount))
        try expect(a.manualPaste() && !quick.keys.example(.down), "no candidates leaves arrow alone")
        try receive("验证码 123456")
        let b = FixtureEditor(board, "", NSRange(location: 0, length: 0))
        quick.keys.example(.paste, PasteCapture(editor: b, before: b.point()!, revision: board.changeCount))
        try expect(
            !quick.keys.example(.down) && b.accessLog.isEmpty
                && pc.recorder.acceptedText(revision: board.changeCount) == nil, "sensitive copy never arms")
        try receive("测试暂停")
        pc.pauseRecord()
        try expect(
            pc.recorder.acceptedText(revision: board.changeCount) == nil, "pause clears verification record")
        pc.toggleRecord()
        try expect(
            pc.recorder.acceptedText(revision: board.changeCount) == nil,
            "resume never adopts prior clipboard")
    }
}
