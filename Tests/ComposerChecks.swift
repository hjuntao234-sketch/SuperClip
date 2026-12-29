import AppKit

// A native, private text view with independently controllable web AX replies.
// It never launches or changes Codex and uses only the process's sample board.
private final class WebFixture: ComposerEditor {
    let base: FixtureEditor
    var sameInput: Bool { base.available }
    var before: PastePoint
    var beforeEmptyPlaceholder = false
    var markerAvailable = false
    var wrongSubstring = false
    var numericRead = true
    var numericWrite = true
    var pointFailures = 0
    var noPosition = false
    var hideNumeric = false
    var hiddenSelection = false
    var brokenCaret = false
    var selectedReply: String?
    var delay: Double = 0
    var zeroLength = false
    var markerSpan: NSRange?
    var markerWritten = false
    var writes = 0
    var shouldRefuse = false
    var onSelection: (() -> Void)?
    init(_ board: NSPasteboard, prefix: String = "左🐣", suffix: String = "右", replace: String = "") {
        let selection = NSRange(location: prefix.utf16.count, length: replace.utf16.count)
        base = FixtureEditor(board, prefix + replace + suffix, selection)
        base.nativeAX = true
        before = base.point()!
    }
    func point() -> PastePoint? {
        guard let p = base.point() else { return nil }
        if pointFailures > 0 {
            pointFailures -= 1
            return nil
        }
        if noPosition { return .unlocated() }
        if hideNumeric { return .unlocated(markers: true) }
        let r =
            (hiddenSelection || (brokenCaret && p.selection.length == 0))
            ? NSRange(location: 0, length: 0) : p.selection
        return PastePoint(selection: r, count: zeroLength ? nil : p.count)
    }
    func part(_ range: NSRange) -> String? {
        wrongSubstring ? "错误的 DOM 切片" : numericRead ? base.part(range) : nil
    }
    func select(_ range: NSRange) -> Bool {
        guard sameInput, numericWrite else { return false }
        return selectLater(range)
    }
    func selectLater(_ range: NSRange) -> Bool {
        writes += 1
        if shouldRefuse { return true }
        if delay > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                if let self {
                    self.base.view.setSelectedRange(range)
                    self.onSelection?()
                }
            }
        } else {
            base.view.setSelectedRange(range)
            onSelection?()
        }
        return true
    }
    func insert(_ replacement: String) -> Bool { base.insert(replacement) }
    func anchorRect(_ range: NSRange) -> CGRect? { base.anchorRect(range) }
    func prepareMarkers(before: PastePoint, after: PastePoint, expected: String) -> Bool {
        guard markerAvailable, let actual = base.point() else { return false }
        let n = actual.selection.location - self.before.selection.location
        guard n > 0 else { return false }
        let range = NSRange(location: self.before.selection.location, length: n)
        guard let got = base.part(range), ComposerText.matches(got, expected) else { return false }
        markerSpan = range
        return true
    }
    func markerValid(selected: Bool, expected: String) -> Bool {
        guard sameInput, let span = markerSpan, let text = base.part(span),
            ComposerText.matches(text, expected)
        else { return false }
        let target = selected ? span : NSRange(location: NSMaxRange(span), length: 0)
        return base.view.selectedRange() == target
    }
    func useMarkers() -> Bool {
        guard let span = markerSpan else { return false }
        markerWritten = true
        return selectLater(span)
    }
    func collapseMarkers() {
        guard let span = markerSpan else { return }
        base.view.setSelectedRange(NSRange(location: NSMaxRange(span), length: 0))
    }
    func selectedString() -> String? {
        if let selectedReply { return selectedReply }
        guard base.view.selectedRange().length > 0 else { return "" }
        return base.view.accessibilitySelectedText()
    }
}
extension Checks {
    func verifyInputSupport() throws {
        let atStart = NSRange(location: 0, length: 0)
        for role in [
            "AXTextArea", "AXTextField", "AXSearchField", "AXComboBox", "AXTextView", "AXEditableText",
        ] {
            try expect(
                InputSupport(role: role, selection: atStart).classify()
                    == .editable(PastePoint(selection: atStart, count: nil)),
                "text roles can participate without a bundle allowlist")
            try expect(
                InputSupport(role: role).classify() == .editable(.unlocated()),
                "a text control is still eligible without an initial caret")
            try expect(
                InputSupport(role: role, subrole: "AXSecureTextField", selection: atStart).classify()
                    == .blocked, "password subroles never arm")
            try expect(
                InputSupport(role: role, isProtected: true).classify() == .blocked,
                "protected content never arms")
            try expect(
                InputSupport(role: role, inputType: "password", selection: atStart).classify() == .blocked,
                "HTML password type never arms")
            try expect(
                InputSupport(role: role, editable: false, selection: atStart).classify() == .blocked,
                "explicitly read-only text never arms")
        }
        for role in ["AXGroup", "AXWebArea", "AXScrollArea"] {
            try expect(
                InputSupport(role: role).classify() == .pending, "an unfocused container is insufficient")
            try expect(
                InputSupport(role: role, editable: true, marker: true).classify()
                    == .editable(.unlocated(markers: true)), "explicit editable container may expose markers")
        }
        for role in ["AXButton", "AXMenu", "AXStaticText", "AXSecureTextField", "AXLink"] {
            try expect(
                InputSupport(role: role, editable: true).classify() == .blocked,
                "non-text UI and secure roles cannot arm")
        }
        try expect(
            InputSupport(role: "AXTextField", enabled: false).classify() == .blocked,
            "disabled inputs are ineligible")
        try expect(
            InputSupport(role: "AXTextField", selections: 2).classify() == .blocked,
            "multiple selections never arm")
        try expect(
            InputSupport(role: "AXTextField", selection: NSRange(location: NSNotFound, length: 0)).classify()
                == .blocked, "invalid selection cannot be treated as an empty input")
        try expect(
            InputSupport(role: "AXTextField", selection: NSRange(location: 4, length: 0), count: 0).classify()
                == .editable(PastePoint(selection: NSRange(location: 4, length: 0), count: nil)),
            "stale count does not discard a legitimate caret")
        for id in [
            "com.bilibili.bilibiliPC", "com.openai.codex", "com.google.Chrome", "com.apple.Safari",
            "com.apple.TextEdit", "com.apple.Notes", "org.example.unknown",
        ] {
            try expect(PastePolicy.allow(id, excluded: [], secure: false), "eligible app")
            try expect(
                !PastePolicy.allow(id, excluded: [id.lowercased()], secure: false),
                "user exclusion takes precedence")
            try expect(!PastePolicy.allow(id, excluded: [], secure: true), "secure input takes precedence")
        }
        try expect(
            InputSupport.chromiumBrowser("com.google.Chrome.canary")
                && !InputSupport.chromiumBrowser("com.google.chromedriver"),
            "Chromium hints use exact bundle boundaries")
        let after = PastePoint(selection: NSRange(location: 7, length: 0), count: 8)
        try expect(
            ComposerText.numericCandidate(before: .unlocated(length: 5), after: after, text: "乙🌍")
                == NSRange(location: 4, length: 3), "delayed UTF-16 caret recovered from matching count delta"
        )
        try expect(
            ComposerText.numericCandidate(before: .unlocated(), after: after, text: "乙🌍") == nil,
            "never guess a missing start based on suffix alone")
        try expect(
            ComposerText.numericCandidate(before: .unlocated(length: 6), after: after, text: "乙🌍") == nil,
            "unexpected growth forbids inferred selection")
        try expect(
            ComposerText.numericCandidate(
                before: .unlocated(length: 0), after: .unlocated(length: 3), text: "乙🌍") == nil,
            "length without caret is not a selection")
        try expect(
            ComposerText.numericCandidate(
                before: PastePoint(selection: atStart, count: 0), after: .unlocated(length: 3), text: "乙🌍")
                == nil, "never equate an unavailable cursor with zero")
    }
    func verifyComposer() throws {
        try verifyInputSupport()
        let quick = pc.quick
        if !pc.isRecording { pc.toggleRecord() }
        pc.clearConfirmed(keepFavorites: false)
        quick.keys.configure(allowed: true, excluded: [])
        let original = "乙 🌍"
        let previous = "甲是上一条\n下一行也要保留"
        func begin(
            _ f: WebFixture, content: String? = nil, placeholder: Bool = false, initial: PastePoint? = nil
        ) throws {
            quick.cancel()
            try receive(previous)
            try receive(content ?? original)
            var before = initial ?? f.point()!
            if placeholder {
                before = PastePoint(selection: before.selection, count: (before.count ?? 0) + 1)
            }
            let cap = PasteCapture(editor: f, before: before, revision: board.changeCount)
            guard !quick.keys.example(.paste, cap), f.base.manualPaste(), quick.keys.example(.down) else {
                throw Failure.validation("web fixture bootstrap")
            }
            try wait("present shared picker") { quick.bubble.view.choices.current != nil }
            try expect(
                quick.bubble.view.choices.current?.text == previous,
                "previous item chosen first, whole text retained")
        }
        func confirm() throws {
            try expect(quick.keys.example(.confirm), "Return never reaches target")
            try wait("renderer completes or fails safely") { quick.bubble.view.choices.current == nil }
        }
        do {
            let f = WebFixture(board, prefix: "", suffix: "")
            try begin(f, placeholder: true)
            try expect(
                quick.bubble.view.style == .web,
                "empty web placeholder with different AX length still gets verified")
            quick.bubble.panel?.appearance = NSAppearance(named: .aqua)
            try screenshot(quick.bubble.view, "verify-selection")
            try confirm()
            try expect(
                f.base.view.string == previous && board.string(forType: .string) == previous,
                "empty Codex-style composer replaced and chosen text becomes default")
        }
        do {
            let f = WebFixture(board, replace: "原来的选中段")
            f.numericRead = false
            f.delay = 0.09
            try begin(f)
            try expect(
                quick.bubble.view.style == .web, "missing range-string API defers check until confirmation")
            try expect(
                f.writes == 0 && f.base.view.string == "左🐣" + original + "右",
                "opening chooser does not preselect or rewrite")
            try confirm()
            try expect(
                f.base.view.string == "左🐣" + previous + "右" && f.base.inserted == 1 && f.writes == 1,
                "asynchronous native AX selection rechecked before one paste")
            let other = FixtureEditor(board, "", NSRange(location: 0, length: 0))
            try expect(other.manualPaste() && other.view.string == previous, "next paste uses new default")
        }
        do {
            let f = WebFixture(board)
            f.numericRead = false
            f.numericWrite = false
            f.markerAvailable = true
            f.delay = 0.05
            f.hiddenSelection = true
            try begin(f, content: "原来的第一行\n第二行")
            try expect(
                quick.bubble.view.style == .web,
                "marker-only composer can show candidates without numeric position")
            try confirm()
            try expect(
                f.markerWritten && f.base.view.string == "左🐣" + previous + "右",
                "renderer text marker replacement when range APIs are unavailable")
        }
        do {
            let f = WebFixture(board)
            f.wrongSubstring = true
            try begin(f)
            try confirm()
            try expect(
                f.base.inserted == 1 && f.base.view.string == "左🐣" + previous + "右",
                "honor exact selected text when web range is a different DOM slice")
        }
        do {
            let f = WebFixture(board)
            f.wrongSubstring = true
            f.selectedReply = "非粘贴内容"
            try begin(f)
            try confirm()
            try expect(
                f.base.inserted == 0 && board.string(forType: .string) == original,
                "incorrect selection never replaced despite numeric evidence")
        }
        do {
            let f = WebFixture(board)
            f.numericWrite = false
            f.markerAvailable = true
            try begin(f)
            try confirm()
            try expect(
                f.markerWritten && f.base.view.string == "左🐣" + previous + "右",
                "setter rejects regular range, marker fallback works")
        }
        do {
            let f = WebFixture(board, prefix: "", suffix: "")
            f.brokenCaret = true
            try begin(f)
            try confirm()
            try expect(
                f.base.view.string == previous,
                "empty composer announces new value length before caret catches up")
        }
        do {
            let f = WebFixture(board)
            f.numericRead = false
            f.selectedReply = "新 🌍"
            try begin(f)
            try confirm()
            try expect(
                f.base.inserted == 0 && board.string(forType: .string) == original
                    && f.base.view.string == "左🐣" + original + "右",
                "unverified text never replaced even when length agrees")
            try expect(f.base.view.selectedRange().length == 0, "caret restored after mismatch")
        }
        do {
            let f = WebFixture(board)
            f.delay = 0.065
            try begin(f)
            quick.keys.example(.confirm)
            put("其他程序刚复制的内容")
            try wait("clipboard change cancels verification") { quick.bubble.view.choices.current == nil }
            try expect(
                f.base.inserted == 0 && board.string(forType: .string) == "其他程序刚复制的内容",
                "do not clobber newer copy during deferred selection")
            RunLoop.current.run(until: Date().addingTimeInterval(0.07))
        }
        do {
            let f = WebFixture(board)
            f.numericRead = false
            f.numericWrite = false
            f.hiddenSelection = true
            f.zeroLength = true
            try begin(f)
            try expect(
                quick.bubble.view.style == .copyOnly, "unverifiable selection explicitly labelled copy only")
            quick.bubble.panel?.appearance = NSAppearance(named: .darkAqua)
            try screenshot(quick.bubble.view, "copy-only")
            try confirm()
            try expect(
                f.base.inserted == 0 && f.writes == 0 && board.string(forType: .string) == previous,
                "manual mode never edits or selects text")
        }
        do {
            let f = WebFixture(board)
            f.shouldRefuse = true
            try begin(f)
            try confirm()
            try expect(
                f.base.inserted == 0 && board.string(forType: .string) == original,
                "renderer that silently ignores requests does not produce duplicate paste")
        }
        do {
            let f = WebFixture(board)
            try begin(f)
            f.base.available = false
            try confirm()
            try expect(
                f.base.inserted == 0 && board.string(forType: .string) == original, "no focus no write")
        }
        do {
            let f = WebFixture(board)
            try begin(f)
            f.base.view.setSelectedRange(NSRange(location: 0, length: 0))
            try confirm()
            try expect(
                f.base.inserted == 0 && board.string(forType: .string) == original,
                "caret movement blocks selection")
        }
        do {
            let f = WebFixture(board)
            try begin(f)
            try expect(
                quick.keys.example(.cancel) && f.writes == 0 && f.base.inserted == 0
                    && board.string(forType: .string) == original,
                "Escape preserves default and original in browser")
        }
        do {
            let f = WebFixture(board)
            try begin(f)
            quick.keys.example(.confirm)
            try expect(
                quick.bubble.view.choices.current == nil && f.base.inserted == 1, "verified synchronous case")
        }
        // Exercise the common picker using actual NSTextView text and a private pasteboard.
        do {
            let f = WebFixture(board, prefix: "", suffix: "")
            try begin(f, initial: .unlocated(length: 0))
            try expect(
                quick.bubble.view.style == .web,
                "empty search field with a late caret allows checked replacement")
            try confirm()
            try expect(
                f.base.view.string == previous && f.base.inserted == 1,
                "single replacement in an initially empty field")
            try expect(quick.feedback == .dispatched, "status distinguishes checked dispatch from copy-only")
        }
        do {
            let f = WebFixture(board)
            f.numericRead = false
            f.delay = 0.1
            try begin(f, initial: .unlocated(length: f.before.count))
            try confirm()
            try expect(
                f.base.view.string == "左🐣" + previous + "右" && f.base.inserted == 1,
                "late caret, delayed AX selection, surrounding text intact")
        }
        do {
            let f = WebFixture(board)
            f.markerAvailable = true
            try begin(f, initial: .unlocated())
            try expect(
                quick.bubble.view.style == .copyOnly,
                "missing pre-paste input never auto-replaces a matching suffix")
            try confirm()
            try expect(
                f.base.view.string == "左🐣" + original + "右" && f.writes == 0
                    && board.string(forType: .string) == previous,
                "manual choice sets next paste and never changes the field")
        }
        do {
            let f = WebFixture(board)
            f.noPosition = true
            try begin(f)
            try expect(
                quick.bubble.view.style == .copyOnly,
                "confirmed editable field without range or markers still opens the chooser")
            try expect(quick.feedback == .manual, "manual status does not imply replacement")
            try confirm()
            try expect(
                f.base.inserted == 0 && f.writes == 0 && board.string(forType: .string) == previous,
                "copy only never edits")
        }
        do {
            let f = WebFixture(board)
            f.markerAvailable = true
            f.hideNumeric = true
            try begin(f, initial: .unlocated(markers: true))
            try confirm()
            try expect(
                f.markerWritten && f.base.inserted == 1, "non-numeric editor uses verified text markers")
        }
        do {
            let f = WebFixture(board)
            try begin(f, initial: .unlocated())
            f.base.available = false
            try confirm()
            try expect(
                f.base.inserted == 0 && f.writes == 0 && board.string(forType: .string) == original,
                "no clipboard write on lost focus in copy-only mode")
        }
        do {
            let f = WebFixture(board)
            try begin(f, initial: .unlocated(length: 1))
            try expect(
                quick.bubble.view.style == .copyOnly,
                "incorrect before count cannot select an arbitrary range")
            try expect(
                quick.keys.example(.cancel) && f.writes == 0 && board.string(forType: .string) == original,
                "cancel in late capture leaves clipboard unchanged")
        }
        do {
            let f = WebFixture(board)
            f.pointFailures = 2
            try begin(f, initial: f.before)
            try confirm()
            try expect(f.base.inserted == 1, "temporary renderer unavailability can recover")
        }
        try expect(
            ComposerText.matches("题干\u{2028}解析", "题干\n解析") && !ComposerText.matches("甲乙", "甲\n乙"),
            "line endings normalize without weakening text comparison")
        pc.pauseRecord()
    }
}
