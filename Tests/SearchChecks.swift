import AppKit
import Carbon.HIToolbox

extension Checks {
    func practiceSearch(_ screen: PracticeSurface) throws {
        let boardBefore = board.changeCount
        screen.switchMode.tap?()
        try expect(
            screen.lesson.searchMode && screen.lesson.sample == "橘子", "search lesson has its own sample")
        screen.window?.appearance = NSAppearance(named: .aqua)
        screen.downKey.tap?()
        try expect(
            screen.lesson.suggestion == 0 && screen.lesson.choices == nil,
            "practice Down keeps search suggestions")
        try screenshot(screen, "search-suggestions")
        screen.enter.tap?()
        try expect(
            screen.lesson.sample == "橘子 怎么挑" && screen.lesson.items.first?.payload == .plain("橘子"),
            "suggestion selection is not a clipboard update")
        screen.paste.tap?()
        screen.upKey.tap?()
        try expect(
            screen.lesson.gesture.upDeadline != nil && screen.lesson.choices == nil, "wait for second key")
        screen.downKey.tap?()
        try expect(
            screen.lesson.choices?.current?.text == "苹果" && !screen.lesson.showSuggestions,
            "practice arrow pair chooses previous history")
        screen.window?.appearance = NSAppearance(named: .darkAqua)
        try screenshot(screen, "search-replace")
        screen.enter.tap?()
        screen.paste.tap?()
        try expect(screen.lesson.sample == "苹果" && screen.lesson.didReplace, "practice next default")
        screen.upKey.tap?()
        try wait("practice lone Up returns to suggestions") { screen.lesson.suggestion == 2 }
        screen.reset.tap?()
        try expect(screen.lesson.searchMode && screen.lesson.sample == "橘子", "reset keeps selected exercise")
        screen.switchMode.tap?()
        try expect(
            !screen.lesson.searchMode && screen.lesson.choices == nil && board.changeCount == boardBefore,
            "search lesson never touches the real or sample clipboard")
    }
    func searchChecks() throws {
        let text = InputSupport(role: "AXTextField")
        let webBox = InputSupport(role: "AXComboBox")
        try expect(
            webBox.pasteField(
                aria: "combobox", placeholder: "", domIdentifier: "random-field",
                classes: ["gLFyf"]) == .search,
            "Google Search combo with an empty placeholder and a changing DOM id")
        try expect(
            InputSupport(role: "AXTextArea").pasteField(classes: ["gLFyf"]) == .search,
            "textarea bridge can omit combo role and name")
        try expect(
            text.pasteField(aria: "combobox", classes: ["other", "gLFyf"]) == .search,
            "web combo bridge may use text field role")
        try expect(
            webBox.pasteField(classes: ["gLFyf-other"]) == .ordinary,
            "no partial class match")
        try expect(
            webBox.pasteField(aria: "combobox", domIdentifier: "q") == .ordinary,
            "a generic id and a combo role alone are not a search box")
        for role in ["AXTextField", "AXComboBox", "AXTextArea", "AXEditableText"] {
            let field = InputSupport(role: role)
            for label in ["Search", "搜索", " Google 搜尋 ", "GOOGLE SEARCH", "Google 搜索", "検索"] {
                try expect(
                    field.pasteField(labels: { [label] }) == .search, "localized exact label on " + role)
            }
            try expect(
                field.pasteField(labels: { ["", "Search"] }) == .search,
                "a missing description must not mask the title")
            for label in [
                "评论搜索结果", "Comment on Google Search", "选择城市", "Research", "搜索结果",
                "输入评论", "Searchable", "Search" + String(repeating: " ", count: 200),
            ] {
                try expect(field.pasteField(labels: { [label] }) == .ordinary, "ordinary label on " + role)
            }
        }
        var requests = 0
        func names() -> [String] {
            requests += 1
            return ["Search"]
        }
        for field in [
            InputSupport(role: "AXWindow"), InputSupport(role: "AXTextView"),
            InputSupport(role: "AXGroup", editable: true), InputSupport(role: "AXWebArea", editable: true),
            InputSupport(role: "AXComboBox", editable: false),
            InputSupport(role: "AXTextField", subrole: "AXSecureTextField"),
            InputSupport(role: "AXComboBox", isProtected: true),
            InputSupport(role: "AXTextArea", inputType: "password"),
        ] {
            try expect(
                field.pasteField(classes: ["gLFyf"], labels: names) != .search && requests == 0,
                "never request labels for documents, protected or ineligible controls")
        }
        try expect(
            webBox.pasteField(classes: ["gLFyf"], labels: names) == .search && requests == 0,
            "known web combo needs no additional AX request")
        try expect(
            webBox.pasteField(labels: names) == .search && requests == 1,
            "only one optional label request")
        try newTabSearchChecks()
        try expect(
            text.pasteField(classes: ["v-input", "nav-search-input"]) == .search,
            "specific web search field class")
        try expect(
            text.pasteField(classes: ["search-result", "comment-text"]) == .ordinary,
            "search page comments are still ordinary")
        for role in ["AXTextField", "AXComboBox", "AXTextArea", "AXTextView", "AXEditableText"] {
            let regular = InputSupport(role: role)
            try expect(regular.pasteField() == .ordinary, role + " alone does not indicate search")
            try expect(
                InputSupport(role: role, subrole: "AXSearchField").pasteField() == .search,
                "native search subrole")
            try expect(
                InputSupport(role: role, inputType: "search").pasteField() == .search, "web search type")
            try expect(regular.pasteField(aria: "searchbox") == .search, "ARIA searchbox")
        }
        try expect(InputSupport(role: "AXSearchField").pasteField() == .search, "direct search field")
        try expect(
            InputSupport(role: "AXTextField", subrole: "AXSecureTextField").pasteField(placeholder: "搜索")
                == .unresolved, "secure fields take precedence")
        try expect(
            InputSupport(role: "AXSearchField", enabled: false).pasteField() == .unresolved,
            "disabled search never arms")
        try expect(
            InputSupport(role: "AXTextField", inputType: "password").pasteField(aria: "searchbox")
                == .unresolved, "protected web input")
        try expect(
            InputSupport(role: "AXGroup").pasteField(placeholder: "搜索") == .unresolved,
            "container cannot masquerade as a field")
        try expect(
            InputSupport(role: "AXTextArea").pasteField(placeholder: "搜索") == .ordinary,
            "ignore multiline hint without semantics")
        try expect(text.pasteField(description: "Search text field") == .search, "role description")
        try expect(
            text.pasteField(identifier: "searchInput") == .search
                && text.pasteField(domIdentifier: "nav-search-input") == .search,
            "specific field identifiers")
        try expect(
            text.pasteField(identifier: "researcher") == .ordinary
                && text.pasteField(domIdentifier: "search-results-comment") == .ordinary,
            "avoid blanket search-page matching")
        for h in ["搜索", "  搜索视频、作者  ", "搜尋", "搜一搜", "Search…", "Search or enter address", "検索"] {
            try expect(text.pasteField(placeholder: h) == .search, "recognizable placeholder")
        }
        for h in [
            "", "发一条友善的评论", "输入弹幕", "评论搜索结果", "Research", "Searchable title", "Reply to search",
            "和助手一起工作",
        ] {
            try expect(text.pasteField(placeholder: h) == .ordinary, "unrelated text field")
        }
        var f = ShortcutFlow()
        func arm(_ t: Double, _ field: PasteField = .search) {
            f.reset()
            _ = f.route(.paste, now: t, field: field)
        }
        arm(0)
        try expect(
            !f.route(.down, now: 0.1).swallow && !f.active, "search Down is immediate and cancels")
        try expect(
            !f.route(.confirm, now: 0.2).swallow && !f.route(.down, now: 0.21).swallow,
            "suggestion navigation and Return stay native")
        arm(1)
        try expect(
            f.route(.up, now: 1.1).up == .hold(until: 1.1 + ShortcutFlow.pairDelay), "hold just one Up")
        let success = f.route(.down, now: 1.29)
        try expect(
            success.swallow && success.up == .consume && success.signals == [.show(f.token)],
            "only the complete gesture opens search history")
        try expect(
            f.route(.up, now: 1.31).signals == [.move(f.token, -1)]
                && f.route(.down, now: 1.37).signals == [.move(f.token, 1)], "arrows navigate after opening"
        )
        try expect(
            f.route(.confirm, now: 1.42).signals == [.use(f.token)], "only the open picker owns Return")
        for stroke in [InlineStroke.other, .cancel, .up, .confirm] {
            arm(2)
            _ = f.route(.up, now: 2.1)
            let miss = f.route(stroke, now: 2.2)
            try expect(
                !miss.swallow && miss.up == .release && !f.active,
                "interrupt returns the pending Up before the host key")
        }
        arm(3)
        _ = f.route(.up, now: 3.1)
        let late = f.route(.down, now: 3.51)
        try expect(!late.swallow && late.up == .release && !f.active, "stale prefix is returned")
        arm(4)
        _ = f.route(.up, now: 8.95)
        try expect(f.upDeadline == 9, "gesture cannot extend the five-second arm window")
        let expired = f.route(.down, now: 9.02)
        try expect(!expired.swallow && expired.up == .release, "expiry cannot open history")
        arm(10)
        try expect(
            !f.route(.up, now: 10.1, held: true).swallow && !f.active,
            "repeated Up never initiates gesture")
        arm(11, .ordinary)
        try expect(
            !f.route(.up, now: 11.1).swallow && !f.route(.down, now: 11.2).swallow,
            "ordinary Up-Down remains native")
        arm(12, .ordinary)
        try expect(f.route(.down, now: 12.2).swallow, "ordinary Down still opens")
        arm(13, .unresolved)
        try expect(
            !f.route(.down, now: 13.1).swallow, "no interception before determining the focused field")
        arm(14, .unresolved)
        try expect(
            !f.resolve(.search, for: f.token - 1) && f.resolve(.search, for: f.token),
            "late field resolution bound to newest paste")
        try expect(
            !f.resolve(.ordinary, for: f.token) && !f.route(.down, now: 14.1).swallow,
            "a resolved search stays a search")
        arm(15, .unresolved)
        try expect(
            f.resolve(.ordinary, for: f.token) && f.route(.down, now: 15.3).swallow,
            "late ordinary field still works")
        try searchEventChecks()
        try searchReplacementChecks()
    }

    func newTabSearchChecks() throws {
        let chrome = InputSupport.chromiumBrowser("com.google.Chrome")
        let area = InputSupport(role: "AXTextArea", selection: NSRange(location: 0, length: 0))
        try expect(
            chrome && area.pasteField(chromium: chrome, labels: { ["问问 Google"] }) == .search,
            "Chinese Chrome New Tab center field, empty placeholder")
        try expect(
            area.pasteField(chromium: chrome, labels: { ["", "Search"] }) == .search,
            "Google web homepage continues to work without a class")
        try expect(
            area.pasteField(chromium: chrome, labels: { ["搜索"] }) == .search,
            "localized Google web label")
        for role in ["AXTextField", "AXComboBox", "AXTextArea", "AXEditableText"] {
            let candidate = InputSupport(role: role)
            for hint in [
                "问问 Google", "问问Google", " 问问\u{a0}Google ", "問問 Google", "詢問 Google",
                "Ask Google", "Ask Google or type a URL", "问问 Google 或输入网址",
            ] {
                try expect(
                    candidate.pasteField(chromium: chrome, labels: { [hint] }) == .search,
                    "New Tab accessible label on " + role)
                try expect(
                    candidate.pasteField(placeholder: hint, chromium: chrome) == .search,
                    "New Tab placeholder on " + role)
            }
            for other in [
                "Google", "Google 文档", "Ask Google about this tab", "问问 Google 的用法",
                "Ask Gemini", "评论", "Ask anything", "输入弹幕",
            ] {
                try expect(
                    candidate.pasteField(placeholder: other, chromium: chrome, labels: { [other] })
                        == .ordinary,
                    "unrelated browser field keeps Down, " + role)
            }
            try expect(
                candidate.pasteField(labels: { ["问问 Google"] }) == .ordinary,
                "New Tab labels are scoped to Chromium browsers")
        }
        try expect(
            InputSupport(role: "AXTextArea", isProtected: true)
                .pasteField(placeholder: "问问 Google", chromium: chrome, labels: { ["Ask Google"] })
                == .unresolved,
            "New Tab label does not override protected status")
        try expect(
            InputSupport(role: "AXGroup", editable: true)
                .pasteField(placeholder: "问问 Google", chromium: chrome) == .ordinary,
            "an editable page container is not a New Tab search box")
        try expect(
            PickerFeedback.waiting.rawValue.contains("普通输入框")
                && PickerFeedback.search.rawValue.contains("搜索栏"), "feedback identifies the chosen shortcut")
    }
    func searchReplacementChecks() throws {
        let quick = pc.quick
        try receive("苹果")
        try receive("橘子")
        func begin() throws -> FixtureEditor {
            let edit = FixtureEditor(board, "前后", NSRange(location: 1, length: 0))
            edit.nativeAX = true
            let cap = PasteCapture(
                editor: edit, before: edit.point()!, revision: board.changeCount, field: .search)
            try expect(!quick.keys.example(.paste, cap) && edit.manualPaste(), "system paste in search")
            return edit
        }
        let first = try begin()
        try expect(quick.feedback == .search, "search status contains gesture hint")
        try expect(
            !quick.keys.example(.down) && !quick.keys.example(.confirm), "search handles Down, Return")
        try expect(
            first.view.string == "前橘子后" && first.inserted == 0 && first.accessLog.isEmpty
                && quick.bubble.view.choices.items.isEmpty, "suggestions leave text alone")
        let second = try begin()
        try expect(
            quick.keys.example(.up, now: 1.1) && quick.bubble.view.choices.items.isEmpty,
            "Up alone never opens")
        try expect(
            quick.keys.example(.down, now: 1.28) && quick.bubble.view.choices.current?.text == "苹果",
            "Up-Down opens history")
        try expect(
            quick.keys.example(.cancel) && second.view.string == "前橘子后"
                && board.string(forType: .string) == "橘子", "Esc retains original paste")
        let third = try begin()
        try expect(
            quick.keys.example(.up, now: 1.12) && quick.keys.example(.down, now: 1.32)
                && quick.keys.example(.confirm, now: 1.55), "search selection confirmed")
        try expect(
            third.view.string == "前苹果后" && third.inserted == 1 && board.string(forType: .string) == "苹果",
            "only pasted range replaced and default promoted")
        let next = FixtureEditor(board, "", NSRange(location: 0, length: 0))
        try expect(next.manualPaste() && next.view.string == "苹果", "next paste uses the chosen text")
    }

    func searchEventChecks() throws {
        // Feed CGEvents into the same handler as the live tap. Neither the
        // events nor any forwarded arrow can leave this test process.
        let keys = InlineKeys()
        keys.configure(allowed: true, excluded: [])
        let target = FixtureEditor(board, "", NSRange(location: 0, length: 0))
        let pid = ProcessInfo.processInfo.processIdentifier
        var focused = true
        var forwarded = [KeyReleases.Forward]()
        var signals = [InlineSignal]()
        keys.testForward = { forwarded.append($0) }
        keys.received = { [weak keys] signal, capture in
            signals.append(signal)
            if case .prepare(let token) = signal, capture?.field == .search {
                keys?.resolve(
                    token, field: .search, receiver: SearchTarget(pid: pid, isCurrent: { focused }))
            }
        }
        defer { keys.stop() }
        func fire(
            _ key: Int, _ down: Bool = true, _ flags: CGEventFlags = [], _ repeatKey: Bool = false
        ) -> Bool {
            let e = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(key), keyDown: down)!
            e.flags = flags
            e.setIntegerValueField(.eventTargetUnixProcessID, value: Int64(pid))
            e.setIntegerValueField(.keyboardEventAutorepeat, value: repeatKey ? 1 : 0)
            return keys.testEvent(e)
        }
        func arm(_ field: PasteField = .search) throws {
            // Deliver the previous session's queued dismiss before starting a new trace.
            var drained = false
            DispatchQueue.main.async { drained = true }
            try wait("previous signals drained") { drained }
            keys.forget()
            keys.testCapture = PasteCapture(
                editor: target, before: target.point()!, revision: board.changeCount, field: field)
            signals.removeAll()
            forwarded.removeAll()
            focused = true
            try expect(
                !fire(kVK_ANSI_V, true, .maskCommand) && !fire(kVK_ANSI_V, false), "pass paste key pair")
            try wait("paste handler resolved") { !signals.isEmpty }
        }
        func arrows(_ key: Int) -> Bool {
            let down = fire(key)
            let up = fire(key, false)
            return down && up
        }
        try arm(InputSupport(role: "AXComboBox").pasteField(aria: "combobox", labels: { ["Search"] }))
        try expect(
            !fire(kVK_DownArrow) && !fire(kVK_DownArrow, false) && !fire(kVK_Return),
            "normal down and Return both delivered")
        try arm(InputSupport(role: "AXTextArea").pasteField(aria: "combobox", classes: ["gLFyf"]))
        try expect(arrows(kVK_UpArrow) && fire(kVK_DownArrow), "initial search chord consumed")
        try expect(
            fire(kVK_DownArrow, true, [], true) && fire(kVK_DownArrow, false),
            "holding trigger Down does not skip first result")
        try expect(
            arrows(kVK_DownArrow) && arrows(kVK_UpArrow) && arrows(kVK_Escape),
            "subsequent navigation and cancellation")
        RunLoop.current.run(until: Date().addingTimeInterval(0.47))
        try expect(forwarded.isEmpty, "successful pair never replays a stray Up")
        try expect(
            signals == [.prepare(2), .show(2), .move(2, 1), .move(2, -1), .dismiss(2)],
            "consecutive keys affect only the second session")
        try expect(!fire(kVK_DownArrow) && !fire(kVK_DownArrow, false), "native navigation restored")
        try arm()
        try expect(arrows(kVK_UpArrow) && forwarded.isEmpty, "lone Up initially held")
        try wait("timer returned the single Up") { !forwarded.isEmpty }
        try expect(
            forwarded == [.tap] && !fire(kVK_DownArrow) && !fire(kVK_Return),
            "timed out Up followed by normal host navigation")
        try arm()
        try expect(
            fire(kVK_UpArrow) && !fire(kVK_UpArrow, true, [], true), "held Up resumes native repeat")
        try expect(
            forwarded == [.downOnly] && !fire(kVK_UpArrow, false), "real keyUp delivered after long press"
        )
        try arm()
        try expect(
            arrows(kVK_UpArrow) && !fire(kVK_RightArrow) && forwarded == [.tap],
            "Up then Right is ordinary navigation")
        try arm()
        try expect(
            arrows(kVK_UpArrow) && !fire(kVK_Return) && forwarded == [.tap],
            "lone Up is sent before host Return")
        try arm()
        try expect(arrows(kVK_UpArrow), "prefix before focus change")
        focused = false
        try expect(
            !fire(kVK_DownArrow) && !fire(kVK_DownArrow, false) && forwarded.isEmpty,
            "new focus never receives a stray Up")
        try arm()
        try expect(arrows(kVK_UpArrow), "prefix before timeout following blur")
        focused = false
        RunLoop.current.run(until: Date().addingTimeInterval(0.47))
        try expect(forwarded.isEmpty, "no timer replay after losing focus")
        try arm()
        keys.testCanPost = false
        try expect(
            !fire(kVK_UpArrow) && !fire(kVK_UpArrow, false) && !fire(kVK_DownArrow),
            "no replay permission means all native")
        keys.testCanPost = true
        try arm()
        try expect(
            !fire(kVK_UpArrow, true, .maskShift) && !fire(kVK_DownArrow), "modified arrows stay native")
        try arm()
        try expect(!fire(kVK_DownArrow, true, .maskCommand), "Cmd-Down remains native")
        try arm(.ordinary)
        try expect(arrows(kVK_DownArrow) && arrows(kVK_Return), "ordinary field retains first Down")
        let newTab = InputSupport(role: "AXTextArea").pasteField(
            chromium: InputSupport.chromiumBrowser("com.google.Chrome"), labels: { ["问问 Google"] })
        try arm(newTab)
        try expect(
            !fire(kVK_DownArrow) && !fire(kVK_DownArrow, false) && !fire(kVK_Return),
            "New Tab plain Down, release and Return all stay with Chrome")
        try arm(newTab)
        try expect(
            arrows(kVK_UpArrow) && arrows(kVK_DownArrow) && forwarded.isEmpty,
            "New Tab pair consumes both keys without changing suggestions")
        try wait("New Tab picker requested") {
            signals.contains {
                if case .show = $0 { return true }
                return false
            }
        }
        try expect(arrows(kVK_Escape) && !fire(kVK_DownArrow), "Esc restores native suggestions")
        try expect(!keys.running, "test never installed an event tap")
    }
}
