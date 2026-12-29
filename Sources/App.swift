import AppKit
import Carbon.HIToolbox

final class ClipApp: NSObject, NSApplicationDelegate, NSTextFieldDelegate, NSWindowDelegate {
    let prefs: UserDefaults
    let testing: Bool
    let provideBoard: () -> NSPasteboard
    lazy var recorder: Recorder = {
        let r = Recorder(provideBoard())
        r.source = { [weak self] in self?.sourceOverride?() ?? Self.foreground() }
        r.receive = { [weak self] e, origin, time, token in
            self?.accept(e, source: origin, date: time, token: token)
        }
        return r
    }()
    var sourceOverride: (() -> SourceApp)?
    var library = ClipLibrary()
    var vault: Vault?
    var vaultOpener: () throws -> Vault = { try Vault.local() }
    var started = false
    var demo = false
    var isRecording: Bool { started && recorder.active }
    var retention: Retention = .session
    var selectedMode: Retention = .session
    var direct: Bool { prefs.bool(forKey: "direct") }
    var skipDigits: Bool { !prefs.bool(forKey: "includeNumbers") }
    var ignores: [String: String] { prefs.dictionary(forKey: "ignore") as? [String: String] ?? [:] }
    var shelf: Shelf = .all
    var rows = [RowRef]()
    var selected: UUID?
    var rowIndex: Int? { rows.firstIndex { $0.id == selected } }
    var row: RowRef? { rowIndex.map { rows[$0] } }
    var current: HistoryItem? { row.flatMap { library.item($0.clip) } }
    var thumbs = [UUID: NSImage]()
    var status: NSStatusItem?
    var hotkeys = KeyBindings()
    var pasteGate = PasteGate()
    lazy var quick = QuickController(self)
    var keyMonitor: Any?
    var scrollMonitor: NSObjectProtocol?
    var refreshTimer: Timer?
    var pendingMessage: DispatchWorkItem?
    var statusIssue = ""
    var showingWelcome = true
    var blocking = 0
    var switching = false
    var lastKey = Date.distantPast
    var priorApp: NSRunningApplication?
    var afterLaunch: (() -> Void)?
    let panel = ClipPanel(
        contentRect: NSRect(x: 0, y: 0, width: 730, height: 430), styleMask: [.borderless],
        backing: .buffered, defer: false)
    let welcome = WelcomeView(frame: NSRect(x: 0, y: 0, width: 730, height: 430))
    let start = ClipButton(), sample = ClipButton(), welcomeClose = ClipButton()
    let temporary = Choice(), week = Choice()
    let main = MainCanvas(frame: NSRect(x: 0, y: 0, width: 838, height: 570))
    let preview = Preview(frame: NSRect(x: 340, y: 109, width: 498, height: 407))
    let query = NSTextField()
    let cancelSearch = ClipButton(), pauseButton = ClipButton(), help = ClipButton(), gear = ClipButton(),
        closeButton = ClipButton()
    let collect = ClipButton(), queueMenu = ClipButton(), secondary = ClipButton(), primary = ClipButton()
    let list = ListHost(), scroll = NSScrollView()
    let toast = NotifyPanel()
    var tabs = [Shelf: ClipButton]()
    var finishingBatch = false
    var pausedAfterLock = false
    var permissionBlocked = false
    init(_ prefs: UserDefaults, testing: Bool, board: @escaping () -> NSPasteboard) {
        self.prefs = prefs
        self.testing = testing
        self.provideBoard = board
        super.init()
    }
    static func foreground() -> SourceApp {
        guard let app = NSWorkspace.shared.frontmostApplication else { return .unknown }
        return SourceApp(id: app.bundleIdentifier ?? "", name: app.localizedName ?? "本机")
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(testing ? .prohibited : .accessory)
        NSWindow.allowsAutomaticWindowTabbing = false
        panel.appearance = nil
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.title = "超级剪贴板"
        panel.delegate = self
        panel.isReleasedWhenClosed = false
        panel.isRestorable = false
        panel.isExcludedFromWindowsMenu = true
        panel.dismiss = { [weak self] in self?.hide() }
        buildWelcome()
        buildMain()
        main.addSubview(quick.chip)
        quick.status(.untrusted)
        quick.start()
        if !testing {
            configureMenu()
            setupStatus()
            hotkeys.install { [weak self] which in self?.hotkey(which) }
            bindPanelShortcut()
            keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
                guard let self else { return e }
                return self.keyPressed(e) ? nil : e
            }
            let workspace = NSWorkspace.shared.notificationCenter
            for n in [
                NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.willSleepNotification,
                NSWorkspace.screensDidSleepNotification,
            ] {
                workspace.addObserver(self, selector: #selector(suspend), name: n, object: nil)
            }
            for n in [
                NSWorkspace.sessionDidBecomeActiveNotification, NSWorkspace.didWakeNotification,
                NSWorkspace.screensDidWakeNotification,
            ] {
                workspace.addObserver(self, selector: #selector(wake), name: n, object: nil)
            }
            DistributedNotificationCenter.default().addObserver(
                self, selector: #selector(suspend), name: NSNotification.Name("com.apple.screenIsLocked"),
                object: nil)
            DistributedNotificationCenter.default().addObserver(
                self, selector: #selector(wake), name: NSNotification.Name("com.apple.screenIsUnlocked"),
                object: nil)
            let t = Timer(timeInterval: 60, repeats: true) { [weak self] _ in self?.maintain() }
            t.tolerance = 5
            RunLoop.main.add(t, forMode: .common)
            refreshTimer = t
        }
        if prefs.bool(forKey: "accepted"),
            let mode = Retention(rawValue: prefs.string(forKey: "retention") ?? "")
        {
            do {
                try begin(mode, resume: !prefs.bool(forKey: "paused"))
                if !testing { quick.resumeInterface() } else { showPanel() }
            } catch {
                selectedMode = mode
                showPanel()
                if !testing { inform("上次的本机历史暂时无法载入", "已停止记录，没有覆盖原历史。你可以重新允许访问钥匙串后再试，或选「仅本次运行」临时使用。") }
            }
        } else {
            showPanel()
        }
        afterLaunch?()
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if NSApp.modalWindow == nil {
            if quick.practicePanel?.isVisible == true {
                NSApp.activate()
                quick.practicePanel?.makeKeyAndOrderFront(nil)
            } else {
                showPanel()
            }
        }
        return true
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if let vault {
            do { try vault.flush(library.history) } catch {
                if !testing && !confirm("最近的更改还没保存", "本机历史写入失败，退出后可能丢失最新记录，或保留尚未删除的旧记录。", "仍然退出") {
                    return .terminateCancel
                }
            }
        }
        return .terminateNow
    }
    func applicationWillTerminate(_ notification: Notification) {
        if started { recorder.pause() }
        quick.stop()
        pasteGate.cancel()
        hotkeys.clear()
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        if let scrollMonitor { NotificationCenter.default.removeObserver(scrollMonitor) }
        refreshTimer?.invalidate()
        if !testing {
            NSWorkspace.shared.notificationCenter.removeObserver(self)
            DistributedNotificationCenter.default().removeObserver(self)
        }
    }
    func maintain() {
        guard started else { return }
        if retention == .week && library.expire() > 0 {
            persist(immediate: true)
            refreshAfterChange()
        } else if panel.isVisible {
            list.fill(force: true)
            preview.needsDisplay = true
        }
    }
    @objc func suspend(_ note: Notification) {
        if isRecording {
            pausedAfterLock = true
            recorder.pause()
        }
        quick.refresh()
        pasteGate.cancel()
        toast.close()
        if panel.isVisible { hide(returnFocus: false) }
    }
    @objc func wake(_ note: Notification) {
        if pausedAfterLock && started && !prefs.bool(forKey: "paused") { recorder.resume(poll: !testing) }
        pausedAfterLock = false
        maintain()
        quick.refresh()
        syncStatus()
    }
    func enterDemo() {
        guard !started else { return }
        demo = true
        library = Examples.make()
        shelf = .all
        selected = nil
        thumbs = [:]
        query.stringValue = ""
        clearNote()
        showPanel()
    }
    func exitDemo() {
        guard demo else { return }
        demo = false
        library = ClipLibrary()
        clearPreview()
        showPanel()
    }
    func choose(_ value: Retention) {
        selectedMode = value
        temporary.chosen = value == .session
        week.chosen = value == .week
    }
    func begin(_ mode: Retention, resume: Bool = true) throws {
        guard !started else { return }
        var store: Vault?
        var past = [HistoryItem]()
        if mode == .week {
            let v = try vaultOpener()
            past = try v.load()
            try v.flush(past)
            store = v
        }
        demo = false
        started = true
        retention = mode
        selectedMode = mode
        self.vault = store
        installVaultHandler()
        library = ClipLibrary(items: past)
        clearPreview()
        prefs.set(mode.rawValue, forKey: "retention")
        prefs.set(true, forKey: "accepted")
        prefs.set(!resume, forKey: "paused")
        updateRecorder()
        if resume { recorder.resume(poll: !testing) }
        if !testing { bindPanelShortcut() }
        quick.refresh()
        syncStatus()
    }
    func installVaultHandler() {
        vault?.onError = { [weak self] _ in self?.saveError() }
    }
    func saveError() {
        statusIssue = "本机保存失败，请检查磁盘空间或权限"
        if isRecording { pauseRecord() }
        note(statusIssue, error: true)
        if !testing && !panel.isVisible { toast.show("本机保存失败，记录已暂停", warning: true) }
    }
    func persist(immediate: Bool = false) {
        guard let vault, started else { return }
        if immediate {
            do {
                try vault.flush(library.history)
                statusIssue = ""
            } catch { saveError() }
        } else {
            vault.schedule(library.history)
        }
    }
    func enableWeek() throws {
        let store = try vaultOpener()
        let old = try store.load()
        let combined = ClipLibrary(items: old)
        var mapping = [UUID: UUID]()
        for item in library.history.reversed() {
            let outcome = combined.record(item.payload, from: item.source, at: item.time)
            guard let id = outcome.id else { throw ClipError("本机历史已满，请先整理收藏。") }
            mapping[item.id] = id
            if item.favorite && combined.item(id)?.favorite == false && !combined.togglePin(id) {
                throw ClipError("合并后的收藏多于 60 条，请先整理。")
            }
            if !item.label.isEmpty { combined.rename(id, item.label) }
        }
        for slot in library.queue {
            guard let id = mapping[slot.clip], combined.append(id) else {
                throw ClipError("队列中的项目太大，请先完成顺序粘贴。")
            }
        }
        guard library.history.allSatisfy({ item in mapping[item.id].flatMap { combined.item($0) } != nil })
        else { throw ClipError("合并后容量不足，请先整理历史。") }
        for _ in 0..<library.cursor { combined.advance() }
        combined.batch = library.batch
        try store.flush(combined.history)
        selected = selected.flatMap { mapping[$0] }
        library = combined
        vault = store
        installVaultHandler()
        retention = .week
        prefs.set("week", forKey: "retention")
        statusIssue = ""
        thumbs = [:]
        redraw()
    }
    func disableWeek() throws {
        guard let vault else { return }
        try vault.purge()
        self.vault = nil
        retention = .session
        prefs.set("session", forKey: "retention")
        statusIssue = ""
        redraw()
    }
    func updateRecorder() {
        guard started else { return }
        quick.cancel()
        recorder.excluded = Set(ignores.keys)
        recorder.skipDigits = skipDigits
        quick.updateGate()
        if isRecording { recorder.resume(poll: !testing) }
    }
    func pauseRecord() {
        guard started else { return }
        recorder.pause()
        library.batch = false
        recorder.series += 1
        pasteGate.cancel()
        prefs.set(true, forKey: "paused")
        quick.refresh()
        redraw()
    }
    func toggleRecord() {
        if demo {
            exitDemo()
            return
        }
        guard started else { return }
        if isRecording {
            pauseRecord()
            note("暂停期间复制的内容不会进入历史")
        } else {
            if !statusIssue.isEmpty {
                persist(immediate: true)
                if !statusIssue.isEmpty { return }
            }
            permissionBlocked = false
            recorder.resume(poll: !testing)
            prefs.set(false, forKey: "paused")
            quick.refresh()
            redraw()
            note("记录已恢复，从下次复制开始")
        }
    }
    func accept(_ read: ClipboardRead, source: SourceApp, date: Date, token: Int) {
        guard isRecording else { return }
        switch read {
        case .clip(let value):
            let collecting = library.batch
            let wasCurrent = recorder.series == token
            if !wasCurrent { library.batch = false }
            let result = library.record(value, from: source, at: date)
            if !wasCurrent { library.batch = collecting }
            if result.id != nil { persist() }
            if let msg = result.reason { signal(msg, error: true) }
            if panel.isVisible || testing { redraw() } else { syncStatus() }
        case .skip(.denied):
            permissionBlocked = true
            pauseRecord()
            signal("系统未允许访问剪贴板，请点帮助查看设置", error: true)
        case .skip(let why):
            if library.batch && token == recorder.series && why != .empty {
                signal(why.rawValue + "，未入队", error: true)
            } else if why == .tooLarge {
                signal(why.rawValue, error: true)
            }
        case .image: break
        }
    }
    func clearPreview() {
        selected = nil
        shelf = .all
        rows = []
        query.stringValue = ""
        thumbs = [:]
        preview.present(nil, query: "", shelf: .all)
        list.update(count: 0, width: 315)
        clearNote()
    }
    func showPanel() {
        quick.cancel()
        quick.practicePanel?.orderOut(nil)
        if !testing, let modal = NSApp.modalWindow {
            NSApp.activate()
            modal.makeKeyAndOrderFront(nil)
            return
        }
        switching = true
        defer { switching = false }
        showingWelcome = !started && !demo
        let view: NSView = showingWelcome ? welcome : main
        let size = showingWelcome ? NSSize(width: 730, height: 430) : NSSize(width: 838, height: 570)
        let wasVisible = panel.isVisible
        if !testing && !wasVisible, let a = NSWorkspace.shared.frontmostApplication,
            a.processIdentifier != ProcessInfo.processInfo.processIdentifier
        {
            priorApp = a
        }
        let location = NSEvent.mouseLocation
        let area =
            (NSScreen.screens.first(where: { $0.frame.contains(location) }) ?? NSScreen.main)?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1200, height: 800)
        let cx = wasVisible ? panel.frame.midX : area.midX
        let cy = wasVisible ? panel.frame.midY : area.midY + 30
        let point = CGPoint(
            x: floor(max(area.minX, min(area.maxX - size.width, cx - size.width / 2))),
            y: floor(max(area.minY, min(area.maxY - size.height, cy - size.height / 2))))
        if panel.contentView !== view { panel.contentView = nil }
        panel.setFrame(NSRect(origin: point, size: size), display: false)
        view.frame = NSRect(origin: .zero, size: size)
        if panel.contentView !== view { panel.contentView = view }
        panel.invalidateShadow()
        welcome.shortcut = hotkeys.displayPanel
        welcome.returning = prefs.bool(forKey: "accepted")
        choose(selectedMode)
        welcome.needsDisplay = true
        if !showingWelcome {
            maintain()
            redraw()
        }
        syncStatus()
        if !testing {
            NSApp.activate(ignoringOtherApps: true)
            panel.makeKeyAndOrderFront(nil)
            if !showingWelcome {
                panel.makeFirstResponder(query)
                query.selectText(nil)
            }
        }
    }
    func hide(returnFocus: Bool = true) {
        switching = true
        defer { switching = false }
        panel.orderOut(nil)
        if demo {
            demo = false
            library = ClipLibrary()
            showingWelcome = true
            syncStatus()
        }
        clearPreview()
        if !testing && returnFocus && NSApp.isActive, let a = priorApp, !a.isTerminated {
            a.activate(options: [])
        }
        priorApp = nil
    }
    func windowDidResignKey(_ notification: Notification) {
        guard !switching && !showingWelcome && !demo && blocking == 0 && !testing else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.blocking == 0, !self.panel.isKeyWindow, self.panel.isVisible,
                NSApp.modalWindow == nil
            else { return }
            self.hide(returnFocus: false)
        }
    }
    func togglePanel() {
        if !panel.isVisible && isRecording { recorder.observe() }
        if panel.isVisible && panel.isKeyWindow { hide() } else { showPanel() }
    }
}
