import AppKit
import Carbon.HIToolbox

private final class InlineSession {
    let id: Int
    let capture: PasteCapture
    let value: String
    let started = ProcessInfo.processInfo.systemUptime
    var mark: PasteMark?
    var composer: ComposerMatch?
    var requestedAt: TimeInterval?
    var list = PasteChoices([])
    var nextSteps = 0
    var shown = false
    var timer: Timer?
    init(_ id: Int, capture: PasteCapture, value: String) {
        self.id = id
        self.capture = capture
        self.value = value
    }
    deinit { timer?.invalidate() }
}

final class QuickController {
    unowned let app: ClipApp
    let keys = InlineKeys()
    let bubble = ChoiceBubble()
    let chip = ClipButton()
    var mode: InlineStatus = .untrusted
    private var live: InlineSession?
    private var poll: Timer?
    private var blocked = false
    private(set) var feedback: PickerFeedback = .idle
    func showFeedback() {
        if mode != .ready {
            showPractice()
            return
        }
        let detail = app.library.history.contains { $0.payload.kind == .text } ? feedback : .noOtherText
        app.inform(
            "换贴状态",
            detail.rawValue + "\n\n也可以按 " + app.hotkeys.displayPanel
                + " 取用历史。状态只保留本次运行中最近的一条提示，不保存按键、内容或应用名称。")
    }
    var requested: Bool { !app.prefs.bool(forKey: "disableAfterPaste") }
    var introSeen: Bool { app.prefs.bool(forKey: "quickPasteIntro11") }
    func resumeInterface() {
        if !introSeen {
            showPractice()
            return
        }
        if app.prefs.bool(forKey: "editorUpdate141") {
            app.showPanel()
            return
        }
        app.prefs.set(true, forKey: "editorUpdate141")
        if mode == .ready {
            app.toast.show("普通输入框按 ↓ 换贴，搜索栏先按 ↑ 再按 ↓")
        } else if requested && app.isRecording {
            showPractice()
        } else {
            app.showPanel()
        }
    }
    let lesson = PracticeSurface(frame: NSRect(x: 0, y: 0, width: 552, height: 551))
    private(set) var practicePanel: ClipPanel?
    var onPractice: Bool { practicePanel?.isKeyWindow == true }
    init(_ owner: ClipApp) {
        app = owner
        keys.received = { [weak self] op, cap in self?.receive(op, capture: cap) }
        keys.unavailable = { [weak self] in self?.feedback = .unavailable }
        keys.interrupted = { [weak self] in
            guard let self else { return }
            self.end()
            if !self.keys.enabledNow {
                self.blocked = true
                self.keys.stop()
                self.status(self.requested ? .unavailable : .off)
            }
        }
        chip.frame = NSRect(x: 278, y: 13, width: 170, height: 30)
        chip.size = 12.2
        chip.symbolSize = 14
        chip.tap = { [weak self] in self?.showPractice() }
        lesson.close.tap = { [weak self] in self?.closePractice() }
        lesson.later.tap = { [weak self] in
            guard let self else { return }
            if self.mode == .ready { self.disable() }
            self.closePractice()
        }
        lesson.action.tap = { [weak self] in self?.act() }
    }
    func status(_ value: InlineStatus) {
        if mode != value { feedback = .idle }
        mode = value
        lesson.mode = value
        lesson.refresh()
        if !app.testing && app.started {
            // Keep only the permission state so a failed update can be diagnosed
            // without exposing clipboard contents, targets, lengths or key events.
            let state: String
            switch value {
            case .ready: state = "ready"
            case .paused: state = "paused"
            case .off: state = "off"
            case .untrusted, .waiting: state = "needsAccessibility"
            case .unavailable: state = "tapUnavailable"
            }
            if app.prefs.string(forKey: "quickPermission141") != state {
                app.prefs.set(state, forKey: "quickPermission141")
            }
        }
        chip.update(value.badge, "arrow.up.arrow.down", value == .ready ? .quiet : .active, "粘贴后换一条 · 练习与设置")
        chip.isHidden = !app.started || app.demo
    }
    func start() {
        guard !app.testing else { return }
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(switched), name: NSWorkspace.didActivateApplicationNotification,
            object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(active), name: NSApplication.didBecomeActiveNotification, object: nil)
        refresh()
    }
    func stop() {
        cancel()
        keys.stop()
        poll?.invalidate()
        poll = nil
        if !app.testing {
            NSWorkspace.shared.notificationCenter.removeObserver(self)
            NotificationCenter.default.removeObserver(self)
        }
    }
    func cancel() {
        end()
        keys.forget()
    }
    @objc private func switched(_ notification: Notification) {
        #if !CLIP_TEST
            guard
                let front = notification.userInfo?[NSWorkspace.applicationUserInfoKey]
                    as? NSRunningApplication
            else { return }
            if let item = live, let field = item.capture.editor as? InlineAXEditor,
                field.app.processIdentifier != front.processIdentifier
            {
                end(item.id)
            }
            if mode == .ready && requested && app.isRecording {
                InlineAXEditor.prepare(front, excluded: app.recorder.excluded)
            }
        #endif
    }
    @objc private func active(_ note: Notification) {
        if requested && mode != .ready && app.started { refresh() }
    }
    func refresh() {
        guard !app.testing else { return }
        guard app.started, requested, app.isRecording else {
            cancel()
            keys.stop()
            poll?.invalidate()
            poll = nil
            status(requested ? .paused : .off)
            return
        }
        #if !CLIP_TEST
            guard AXIsProcessTrusted() else {
                if keys.running {
                    cancel()
                    keys.stop()
                }
                status(app.prefs.bool(forKey: "quickAccessAsked12") ? .waiting : .untrusted)
                if mode == .waiting { startPolling() }
                return
            }
            if blocked {
                poll?.invalidate()
                poll = nil
                status(.unavailable)
                return
            }
            if keys.start() {
                poll?.invalidate()
                poll = nil
                status(.ready)
                updateGate()
                if let foreground = NSWorkspace.shared.frontmostApplication {
                    InlineAXEditor.prepare(foreground, excluded: app.recorder.excluded)
                }
            } else {
                poll?.invalidate()
                poll = nil
                blocked = true
                status(.unavailable)
            }
        #endif
    }
    func updateGate() {
        chip.isHidden = !app.started || app.demo
        if app.testing { return }
        guard keys.running else { return }
        let ready = app.isRecording && requested && app.library.history.contains { $0.payload.kind == .text }
        keys.configure(allowed: ready, excluded: app.recorder.excluded)
        if !ready { end() }
    }
    func disable() {
        app.prefs.set(true, forKey: "disableAfterPaste")
        blocked = false
        refresh()
    }
    private func startPolling() {
        guard poll == nil && !app.testing else { return }
        let until = ProcessInfo.processInfo.systemUptime + 180
        let t = Timer(timeInterval: 1.3, repeats: true) { [weak self] _ in
            guard let self else { return }
            if !self.requested || !self.app.isRecording || self.mode == .ready
                || ProcessInfo.processInfo.systemUptime > until
            {
                self.poll?.invalidate()
                self.poll = nil
                return
            }
            if AXIsProcessTrusted() {
                self.blocked = false
                self.refresh()
                if self.mode == .ready { self.app.toast.show("换贴已就绪，搜索栏先按 ↑ 再按 ↓") }
            }
        }
        t.tolerance = 0.3
        RunLoop.main.add(t, forMode: .common)
        poll = t
    }
    func act() {
        guard !app.testing else { return }
        if mode == .ready {
            closePractice()
            return
        }
        if mode == .paused {
            app.toggleRecord()
            refresh()
            return
        }
        if !requested {
            app.prefs.set(false, forKey: "disableAfterPaste")
            blocked = false
            refresh()
        }
        #if !CLIP_TEST
            if mode == .ready || mode == .paused { return }
            if !AXIsProcessTrusted() {
                // Never grant or change a system permission ourselves.
                if !app.prefs.bool(forKey: "quickAccessAsked12") {
                    app.prefs.set(true, forKey: "quickAccessAsked12")
                    let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
                    _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
                } else if let url = URL(
                    string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
                {
                    NSWorkspace.shared.open(url)
                }
                status(.waiting)
                startPolling()
                return
            }
            blocked = false
            refresh()
            if mode == .unavailable {
                if !CGPreflightListenEventAccess() {
                    _ = CGRequestListenEventAccess()
                    if let url = URL(
                        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")
                    {
                        NSWorkspace.shared.open(url)
                    }
                } else {
                    app.inform("快捷键暂时不可用", "请确认「系统设置」的「隐私与安全性」中已允许当前版本的超级剪贴板使用辅助功能。授权后可退出再打开本应用。")
                }
            }
        #endif
    }
    func showPractice() {
        if app.panel.isVisible { app.hide(returnFocus: false) }
        if practicePanel == nil {
            let p = ClipPanel(
                contentRect: lesson.bounds, styleMask: [.borderless], backing: .buffered, defer: false)
            p.title = "超级剪贴板 · 粘贴后换一条"
            p.isReleasedWhenClosed = false
            p.hidesOnDeactivate = false
            p.backgroundColor = .clear
            p.isOpaque = false
            p.hasShadow = true
            p.isRestorable = false
            p.contentView = lesson
            p.isExcludedFromWindowsMenu = true
            p.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .transient, .ignoresCycle]
            p.dismiss = { [weak self] in self?.closePractice() }
            practicePanel = p
        }
        lesson.startLesson(search: false)
        app.prefs.set(true, forKey: "quickPasteIntro11")
        app.prefs.set(true, forKey: "editorUpdate141")
        status(mode)
        if !app.testing {
            refresh()
            cancel()
            practicePanel?.center()
            NSApp.activate(ignoringOtherApps: true)
            practicePanel?.makeKeyAndOrderFront(nil)
        }
    }
    func closePractice() {
        practicePanel?.orderOut(nil)
        if !app.started && !app.testing { app.showPanel() }
    }
    func handlePractice(_ e: NSEvent) -> Bool {
        guard onPractice, NSApp.modalWindow == nil else { return false }
        let flags = e.modifierFlags.intersection([.control, .command, .option, .shift])
        if flags == [.command] && e.keyCode == kVK_ANSI_W {
            closePractice()
            return true
        }
        let stroke = InlineKey.classify(
            Int(e.keyCode), command: flags.contains(.command),
            modified: !flags.intersection([.control, .option, .shift]).isEmpty)
        if stroke == .other { return false }
        if stroke == .cancel && lesson.lesson.choices == nil && !lesson.lesson.showSuggestions {
            closePractice()
            return true
        }
        if !e.isARepeat || stroke == .up || stroke == .down {
            lesson.performStroke(stroke, held: e.isARepeat)
        }
        return true
    }

    private func end(_ id: Int? = nil) {
        if id == nil || live?.id == id {
            live?.timer?.invalidate()
            live = nil
            bubble.close()
        }
        if let id { keys.forget(id) }
    }
    private func valid(_ session: InlineSession) -> Bool {
        live === session && keys.matches(session.id) && app.isRecording && app.blocking == 0 && !onPractice
            && !app.panel.isKeyWindow && app.recorder.boardChange == session.capture.revision
            && NSApp.modalWindow == nil
    }
    private func receive(_ op: InlineSignal, capture: PasteCapture?) {
        switch op {
        case .prepare(let token):
            end()
            guard keys.matches(token), app.isRecording, app.blocking == 0, !onPractice,
                !app.panel.isKeyWindow, !app.pasteGate.busy, NSApp.modalWindow == nil,
                let capture
            else {
                keys.forget(token)
                return
            }
            // Finish a copy that arrived between recorder ticks. Use only data already
            // accepted by the privacy filter, never the clipboard baseline.
            app.recorder.observe()
            guard let s = app.recorder.acceptedText(revision: capture.revision) else {
                feedback = .notRecorded
                keys.forget(token)
                return
            }
            guard
                app.library.history.contains(where: { item in
                    if case .text(let t, _, _) = item.payload { return !PasteMark.matches(s, t) }
                    return false
                })
            else {
                feedback = .noOtherText
                keys.forget(token)
                return
            }
            feedback =
                capture.field == .search ? .search : capture.before.evidence == .missing ? .late : .waiting
            let session = InlineSession(token, capture: capture, value: s)
            live = session
            #if !CLIP_TEST
                if let editor = capture.editor as? InlineAXEditor {
                    if editor.needsResolution {
                        InlineAXEditor.prepare(editor.app, excluded: app.recorder.excluded)
                        resolve(session, editor: editor)
                    } else if capture.field == .search {
                        keys.resolve(token, field: .search, receiver: editor.searchTarget())
                    }
                }
            #endif
            DispatchQueue.main.asyncAfter(deadline: .now() + ShortcutFlow.delay + 0.05) { [weak self] in
                guard let self, self.keys.isWaiting(token) else { return }
                self.feedback = .expired
                self.end(token)
            }
        case .show(let id):
            if let item = live, item.id == id { open(item) } else { end(id) }
        case .move(let id, let step):
            guard let item = live, item.id == id, valid(item) else {
                end(id)
                return
            }
            if item.shown {
                item.list.move(step)
                bubble.refresh(item.list)
            } else {
                item.nextSteps = max(0, item.nextSteps + step)
            }
        case .use(let id):
            guard let item = live, item.id == id, item.shown, valid(item) else {
                end(id)
                return
            }
            apply(item)
        case .dismiss(let id): end(id)
        }
    }
    #if !CLIP_TEST
        private func resolve(_ session: InlineSession, editor: InlineAXEditor) {
            // Give the renderer a short chance to expose an editable field, then
            // release the arrow keys if the paste landed on a non-text control.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.045) {
                [weak self, weak session, weak editor] in
                guard let self, let session, let editor, self.valid(session),
                    self.keys.isWaiting(session.id), editor.needsResolution
                else { return }
                if editor.sameInput {
                    if self.keys.resolve(
                        session.id, field: editor.pasteField, receiver: editor.searchTarget()),
                        editor.pasteField == .search
                    {
                        self.feedback = .search
                    }
                    return
                }
                if ProcessInfo.processInfo.systemUptime - session.started < 0.32 {
                    self.resolve(session, editor: editor)
                } else {
                    self.feedback = .unavailable
                    self.end(session.id)
                }
            }
        }
    #endif
    private func open(_ session: InlineSession) {
        guard valid(session) else {
            end(session.id)
            return
        }
        let editor = session.capture.editor
        if let web = editor as? ComposerEditor {
            openComposer(session, editor: web)
            return
        }
        guard let after = editor.point(),
            let mark = PasteMark.locate(
                before: session.capture.before, after: after, paste: session.value, segment: editor.part)
        else {
            if ProcessInfo.processInfo.systemUptime - session.started < 0.36 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.045) { [weak self, weak session] in
                    if let session { self?.open(session) }
                }
            } else {
                unavailable(session.id)
            }
            return
        }
        let options = PasteOption.options(history: app.library.history, except: session.value)
        guard !options.isEmpty, valid(session) else {
            end(session.id)
            return
        }
        session.mark = mark
        session.list = PasteChoices(options)
        session.list.move(session.nextSteps)
        bubble.show(session.list, near: editor.anchorRect(mark.span))
        session.shown = true
        let t = Timer(timeInterval: 0.42, repeats: true) { [weak self, weak session] timer in
            guard let self, let session, session === self.live else {
                timer.invalidate()
                return
            }
            if !self.valid(session) || session.capture.editor.point() != mark.after { self.end(session.id) }
        }
        session.timer = t
        RunLoop.main.add(t, forMode: .common)
    }
    private func openComposer(_ item: InlineSession, editor: ComposerEditor) {
        guard valid(item) else {
            end(item.id)
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        if item.requestedAt == nil { item.requestedAt = now }
        let elapsed = now - (item.requestedAt ?? now)
        let current = editor.point()
        let recent = now - item.started < 0.6
        if elapsed < 0.24
            && (current == nil || (recent && current?.sameCursor(as: item.capture.before) == true))
        {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) { [weak self, weak item] in
                if let item { self?.open(item) }
            }
            return
        }
        guard editor.sameInput else {
            feedback = .unavailable
            end(item.id)
            return
        }
        let options = PasteOption.options(history: app.library.history, except: item.value)
        guard !options.isEmpty else {
            end(item.id)
            return
        }
        let match: ComposerMatch
        if let point = current {
            match = ComposerMatch.find(editor, before: item.capture.before, after: point, text: item.value)
        } else {
            // Keep the picker usable when a renderer cannot report a caret.
            match = ComposerMatch(
                kind: .copyOnly, after: item.capture.before, span: nil, original: item.value,
                backupMarkers: false)
        }
        guard valid(item), editor.sameInput else {
            end(item.id)
            return
        }
        feedback = match.copyOnly ? .manual : .choosing
        item.composer = match
        item.list = PasteChoices(options)
        item.list.move(item.nextSteps)
        let bounds = match.span ?? match.after.selection
        bubble.show(item.list, near: editor.anchorRect(bounds), style: match.copyOnly ? .copyOnly : .web)
        item.shown = true
        let t = Timer(timeInterval: 0.45, repeats: true) { [weak self, weak item] timer in
            guard let self, let item, self.live === item else {
                timer.invalidate()
                return
            }
            if !self.valid(item) || !editor.sameInput {
                self.end(item.id)
                return
            }
            if !match.copyOnly, let point = editor.point(), !point.sameCursor(as: match.after) {
                self.end(item.id)
            }
        }
        item.timer = t
        RunLoop.main.add(t, forMode: .common)
    }
    private func commitComposer(
        _ item: InlineSession, editor: ComposerEditor, match: ComposerMatch, option: PasteOption
    ) {
        item.timer?.invalidate()
        guard valid(item), editor.sameInput else {
            end(item.id)
            return
        }
        if match.copyOnly {
            do {
                try app.recorder.restore(.plain(option.text))
                app.toast.show("已复制所选内容，输入框保持原样")
            } catch { app.toast.show("无法写入剪贴板，原文未改动", warning: true) }
            end(item.id)
            return
        }
        bubble.view.style = .verifying
        var revision: Int?
        let transaction = ComposerCommit(
            editor, match: match, text: option.text,
            permitted: { [weak self, weak item] in
                guard let self, let item else { return false }
                return self.valid(item) && self.app.library.item(option.id) != nil
            },
            writeDefault: { [weak self] s in
                guard let self else { return false }
                do {
                    try self.app.recorder.restore(.plain(s))
                    revision = self.app.recorder.boardChange
                    return true
                } catch { return false }
            },
            intact: { [weak self, weak item] in
                guard let self, let item else { return false }
                return self.live === item && self.keys.matches(item.id) && self.app.isRecording
                    && self.app.recorder.boardChange == revision && self.app.blocking == 0
            },
            didFinish: { [weak self, weak item] result in
                guard let self, let item, self.live === item else { return }
                self.end(item.id)
                self.feedback = result == .applied ? .dispatched : result == .copied ? .manual : .changed
                switch result {
                case .applied:
                    self.app.library.promote(option.id)
                    self.app.persist()
                    self.app.refreshAfterChange()
                case .copied:
                    self.app.toast.show("输入框未接受选区，已仅复制所选内容", warning: true)
                case .changed:
                    self.app.toast.show("焦点、光标或剪贴板已变化，未替换", warning: true)
                case .boardFailed:
                    self.app.toast.show("剪贴板写入失败，未替换", warning: true)
                case .pasteFailed:
                    self.app.toast.show("选区发生变化，已仅复制所选内容", warning: true)
                case .selectionMismatch:
                    self.app.toast.show("选中的文字和原粘贴不一致，已取消", warning: true)
                case .selectionTimeout:
                    self.app.toast.show("输入框没有确认选区，已保留原文", warning: true)
                }
            })
        transaction.start()
    }
    private func unavailable(_ id: Int) {
        let show = keys.matches(id)
        end(id)
        if show {
            feedback = .unavailable
            app.toast.show("无法核对粘贴位置，已保留原文。可用 " + app.hotkeys.displayPanel + " 取用历史", warning: true)
        }
    }
    private func apply(_ item: InlineSession) {
        guard let option = item.list.current, app.library.item(option.id) != nil else {
            end(item.id)
            return
        }
        if let match = item.composer, let web = item.capture.editor as? ComposerEditor {
            commitComposer(item, editor: web, match: match, option: option)
            return
        }
        guard let mark = item.mark else {
            end(item.id)
            return
        }
        item.timer?.invalidate()
        let editor = item.capture.editor
        let outcome = swap(
            option: option, editor: editor, mark: mark, allowed: { self.valid(item) },
            enabled: { self.keys.matches(item.id) })
        end(item.id)
        switch outcome {
        case .complete:
            let counter = app.recorder.boardChange
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.32) { [weak self] in
                guard let self, self.app.isRecording, self.app.recorder.boardChange == counter,
                    let point = editor.point(), point.selection == mark.span,
                    mark.unchanged(point, selected: true, segment: editor.part)
                else { return }
                // Do not retry a paste automatically: a delayed editor could insert it twice.
                self.app.toast.show("已设为默认项。若文字未变，可按 ⌘V", warning: true)
            }
        case .changed, .unselectable: app.toast.show("位置已变化或不支持选区，保留原文", warning: true)
        case .boardFailed: app.toast.show("无法写入剪贴板，保留原文", warning: true)
        case .manual: app.toast.show("已复制到剪贴板，请确认位置后手动粘贴", warning: true)
        }
    }
    func swap(
        option: PasteOption, editor: InlineEditor, mark: PasteMark, allowed: () -> Bool, enabled: () -> Bool
    ) -> SwapResult {
        var revision: Int?
        let result = TextSwap.perform(
            mark: mark, using: editor, choice: option.text, stillCurrent: allowed,
            makeDefault: { [self] text in
                do {
                    try app.recorder.restore(.plain(text))
                    revision = app.recorder.boardChange
                    return true
                } catch { return false }
            }, newDefaultIsIntact: { enabled() && revision == self.app.recorder.boardChange })
        if result == .complete {
            app.library.promote(option.id)
            app.persist()
            app.refreshAfterChange()
        }
        return result
    }
}
