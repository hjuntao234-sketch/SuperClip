import AppKit
import UniformTypeIdentifiers

private final class MenuTask: NSObject {
    let run: () -> Void
    init(_ fn: @escaping () -> Void) { run = fn }
    @objc func click(_ sender: Any?) { run() }
}
extension NSMenu {
    @discardableResult func option(
        _ name: String, symbol: String = "", checked: Bool = false, enabled: Bool = true,
        _ f: @escaping () -> Void
    ) -> NSMenuItem {
        autoenablesItems = false
        let task = MenuTask(f)
        let i = NSMenuItem(title: name, action: #selector(MenuTask.click(_:)), keyEquivalent: "")
        i.representedObject = task
        i.target = task
        i.isEnabled = enabled
        if checked { i.state = .on }
        if !symbol.isEmpty { i.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
        addItem(i)
        return i
    }
    func group(_ name: String, symbol: String = "") -> NSMenu {
        let item = NSMenuItem(title: name, action: nil, keyEquivalent: "")
        if !symbol.isEmpty { item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
        let m = NSMenu(title: name)
        item.submenu = m
        addItem(item)
        return m
    }
    func divide() { addItem(.separator()) }
}
extension ClipApp {
    func configureMenu() {
        let bar = NSMenu()
        let app = bar.group("超级剪贴板")
        app.addItem(withTitle: "退出超级剪贴板", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let edit = bar.group("编辑")
        for (name, sel, key) in [
            ("撤销", Selector(("undo:")), "z"), ("重做", Selector(("redo:")), "Z"),
            ("剪切", #selector(NSText.cut(_:)), "x"), ("复制", #selector(NSText.copy(_:)), "c"),
            ("粘贴", #selector(NSText.paste(_:)), "v"), ("全选", #selector(NSText.selectAll(_:)), "a"),
        ] {
            edit.addItem(withTitle: name, action: sel, keyEquivalent: key)
        }
        NSApp.mainMenu = bar
    }
    func setupStatus() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        status = item
        if let b = item.button {
            b.imagePosition = .imageLeading
            b.target = self
            b.action = #selector(pressStatus)
            b.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)
            b.sendAction(on: [.leftMouseUp, .rightMouseUp])
            b.setAccessibilityLabel("超级剪贴板")
        }
        refreshTray()
    }
    func syncStatus() {
        quick.updateGate()
        if !testing { hotkeys.setQueue(started && (library.remaining > 0 || library.batch)) }
        refreshTray()
    }
    func refreshTray() {
        guard let b = status?.button else { return }
        let desc = demo ? "示例中" : !started ? "尚未开始" : isRecording ? (library.batch ? "连拷中" : "记录中") : "已暂停"
        let total = started ? library.remaining : 0
        b.image = ClipLogo.status(paused: !isRecording)
        b.title = started && (total > 0 || library.batch) ? (library.batch ? " +" : " ") + String(total) : ""
        b.toolTip =
            "超级剪贴板  ·  " + desc + "  ·  " + hotkeys.displayPanel + (total > 0 ? "\n待取 \(total) 条" : "")
            + "\n右键打开设置"
        b.setAccessibilityLabel("超级剪贴板，" + desc)
    }
    @objc func pressStatus() {
        guard blocking == 0, NSApp.modalWindow == nil else { return }
        if NSApp.currentEvent?.type == .rightMouseUp
            || NSApp.currentEvent?.modifierFlags.contains(.control) == true
        {
            if let b = status?.button { settings(sender: b, tray: true) }
        } else {
            togglePanel()
        }
    }
    func present(_ menu: NSMenu, on sender: NSView, event: NSEvent? = nil) {
        guard !testing else { return }
        blocking += 1
        defer { blocking -= 1 }
        if let e = event {
            NSMenu.popUpContextMenu(menu, with: e, for: sender)
        } else {
            menu.popUp(
                positioning: nil, at: NSPoint(x: 0, y: sender.isFlipped ? sender.bounds.height + 5 : -5),
                in: sender)
        }
    }
    func itemOptions(sender: NSView, event: NSEvent? = nil) {
        guard let c = current else { return }
        let menu = NSMenu()
        menu.option(demo ? "模拟复制" : "复制", symbol: "doc.on.doc") { self.copyCurrent() }
        if c.payload.kind != .image {
            menu.option(c.payload.kind == .text ? "只复制文字     ⇧↩" : "复制文件路径     ⇧↩", symbol: "text.alignleft")
            { self.copyCurrent(plain: true) }
        }
        if let i = row?.position {
            menu.divide()
            menu.option("设为下一条", symbol: "arrow.up.to.line", enabled: i != library.cursor) {
                self.prepareSelected()
            }
            menu.option("上移", symbol: "arrow.up", enabled: i > library.cursor) { self.moveSlot(-1) }
            menu.option(
                "下移", symbol: "arrow.down", enabled: i >= library.cursor && i + 1 < library.queue.count
            ) { self.moveSlot(1) }
        } else {
            menu.option("加入队列     ⌘J", symbol: "text.badge.plus") { self.enqueue() }
        }
        menu.divide()
        menu.option((c.favorite ? "取消收藏" : "收藏") + "     ⌘D", symbol: c.favorite ? "star.slash" : "star") {
            self.favorite()
        }
        if !demo { menu.option("编辑备注…", symbol: "pencil") { self.rename() } }
        menu.option(
            shelf == .queue ? "从队列移除" : "删除记录     ⌘⌫", symbol: shelf == .queue ? "minus.circle" : "trash"
        ) { self.deleteCurrent() }
        present(menu, on: sender, event: event)
    }
    func queueOptions(sender: NSView) {
        let menu = NSMenu()
        menu.option("从头取用", symbol: "arrow.counterclockwise", enabled: library.cursor > 0) {
            self.restartQueue()
        }
        menu.option("退回一步", symbol: "arrow.uturn.backward", enabled: library.cursor > 0) { self.undoStep() }
        menu.option("按行合并待取文字并复制", symbol: "text.append", enabled: joinedText() != nil) { self.copyMerged() }
        menu.divide()
        menu.option("清空队列…", symbol: "trash") { self.clearQueue() }
        present(menu, on: sender)
    }
    func settings(sender: NSView, tray: Bool = false) {
        let menu = NSMenu()
        if tray {
            menu.option("打开超级剪贴板     " + hotkeys.displayPanel, symbol: "rectangle.stack") { self.showPanel() }
            menu.divide()
        }
        if started {
            menu.option("粘贴后换一条…", symbol: "arrow.up.arrow.down", checked: quick.mode == .ready) {
                self.quick.showPractice()
            }
            menu.option("检查换贴状态…", symbol: "checkmark.circle") { self.quick.showFeedback() }
            if quick.mode == .ready { menu.option("关闭粘贴后换贴", symbol: "pause") { self.quick.disable() } }
            menu.option(
                isRecording ? "暂停记录     ⌘R" : "恢复记录     ⌘R",
                symbol: isRecording ? "pause.circle" : "play.circle"
            ) { self.toggleRecord() }
            menu.option(library.batch ? "结束连拷" : "开始连拷", symbol: "square.stack.3d.up", enabled: isRecording) {
                self.toggleBatch()
            }
            if library.remaining > 0 {
                menu.option("取下一条    \(library.remaining) 条待取", symbol: "arrow.right.circle") {
                    self.takeNext()
                }
            }
            let storage = menu.group("保留方式  ·  " + retention.label, symbol: "internaldrive")
            storage.option("仅本次运行，退出清空", checked: retention == .session) { self.changeRetention(.session) }
            storage.option("本机加密保留 7 天，收藏除外", checked: retention == .week) { self.changeRetention(.week) }
            storage.divide()
            let usage = ByteCountFormatter.string(fromByteCount: Int64(library.bytes), countStyle: .memory)
            storage.option("共 \(library.history.count) 条，已用 \(usage)", enabled: false) {}
            let privacy = menu.group("隐私与忽略的应用", symbol: "hand.raised")
            privacy.option("跳过 4 至 8 位纯数字", checked: skipDigits) {
                self.prefs.set(self.skipDigits, forKey: "includeNumbers")
                self.updateRecorder()
                self.signal(self.skipDigits ? "已跳过短数字串" : "已允许短数字串，请留意验证码")
            }
            privacy.option("忽略指定应用…", symbol: "plus") { self.chooseIgnored() }
            if !ignores.isEmpty {
                privacy.divide()
                privacy.option("点应用名称取消忽略", enabled: false) {}
                for (id, name) in ignores.sorted(by: { $0.value < $1.value }) {
                    privacy.option(name, checked: true) {
                        var map = self.ignores
                        map[id] = nil
                        self.prefs.set(map, forKey: "ignore")
                        self.updateRecorder()
                    }
                }
            }
            menu.option("按 ⌃⌥N 直接粘贴…", symbol: "doc.on.clipboard", checked: direct) { self.configureDirect() }
            let cleanup = menu.group("清理历史", symbol: "trash")
            cleanup.option("清空未收藏的记录…", enabled: library.pinned < library.history.count) {
                self.clearHistory(keepFavorites: true)
            }
            cleanup.option("清空全部记录和收藏…", enabled: !library.history.isEmpty) {
                self.clearHistory(keepFavorites: false)
            }
        } else if demo {
            menu.option("结束示例，回到开始页", symbol: "arrow.turn.up.left") { self.exitDemo() }
        }
        if !demo {
            let keys = menu.group("打开历史的快捷键", symbol: "keyboard")
            for (i, key) in KeyBindings.options.enumerated() {
                keys.option(key.label, checked: i == hotkeys.panelIndex) {
                    if self.hotkeys.select(i) {
                        self.prefs.set(i, forKey: "hotkey")
                        self.welcome.shortcut = key.label
                        self.main.keyhint = key.label
                        self.welcome.needsDisplay = true
                        self.main.needsDisplay = true
                        self.refreshTray()
                    } else {
                        self.inform("快捷键已被占用", "请选择另一个组合键，也可以直接点击菜单栏图标。")
                    }
                }
            }
        }
        menu.divide()
        menu.option("使用说明与隐私", symbol: "questionmark.circle") { self.showHelp() }
        menu.option("退出超级剪贴板     ⌘Q", symbol: "power") { NSApp.terminate(nil) }
        present(menu, on: sender)
    }
    @discardableResult func modal(_ a: NSAlert) -> NSApplication.ModalResponse {
        guard !testing else { return .alertSecondButtonReturn }
        blocking += 1
        defer { blocking -= 1 }
        let show = panel.isVisible
        NSApp.activate(ignoringOtherApps: true)
        a.icon = ClipLogo.image(64)
        a.window.level = .modalPanel
        let result = a.runModal()
        if show { panel.makeKeyAndOrderFront(nil) }
        return result
    }
    func confirm(_ title: String, _ body: String, _ action: String) -> Bool {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = body
        a.addButton(withTitle: "取消")
        a.addButton(withTitle: action)
        a.buttons[0].keyEquivalent = "\u{1b}"
        a.buttons[1].keyEquivalent = ""
        if testing { return false }
        return modal(a) == .alertSecondButtonReturn
    }
    func inform(_ title: String, _ body: String) {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = body
        a.addButton(withTitle: "知道了")
        modal(a)
    }
    func changeRetention(_ mode: Retention) {
        guard retention != mode, started else { return }
        do {
            if mode == .week {
                guard confirm("启用本机加密保存？", "将保存当前历史和以后复制的内容。普通记录最多保留 7 天，收藏会保留到你移除。密钥存放于本机钥匙串。", "启用保存")
                else { return }
                try enableWeek()
            } else {
                guard confirm("改为仅本次运行？", "将删除本机保存的历史和收藏副本，当前窗口内仍能使用，退出后全部清空。", "切换并删除副本") else { return }
                try disableWeek()
            }
            signal("已切换到" + mode.label)
        } catch {
            inform("无法切换保留方式", "请检查钥匙串权限、剩余空间和历史容量。当前模式保持不变。")
        }
    }
    func chooseIgnored() {
        guard started && !testing else { return }
        let p = NSOpenPanel()
        p.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        p.allowedContentTypes = [.applicationBundle]
        p.canChooseDirectories = false
        p.allowsMultipleSelection = true
        p.canChooseFiles = true
        p.resolvesAliases = true
        p.message = "尽量跳过在所选应用中复制的内容。系统可能无法准确识别来源，敏感内容请先暂停记录。"
        p.prompt = "忽略"
        blocking += 1
        defer { blocking -= 1 }
        let visible = panel.isVisible
        NSApp.activate(ignoringOtherApps: true)
        p.level = .modalPanel
        let result = p.runModal()
        if visible { panel.makeKeyAndOrderFront(nil) }
        guard result == .OK else { return }
        var map = ignores
        for url in p.urls {
            if let id = Bundle(url: url)?.bundleIdentifier?.lowercased() {
                map[id] = url.deletingPathExtension().lastPathComponent
            }
        }
        prefs.set(map, forKey: "ignore")
        updateRecorder()
        signal("已忽略 \(map.count) 个指定应用")
    }
    func configureDirect() {
        guard !testing && started else { return }
        if direct {
            prefs.set(false, forKey: "direct")
            pasteGate.cancel()
            redraw()
            signal("已改为手动粘贴")
            return
        }
        #if !CLIP_TEST
            guard
                confirm(
                    "用快捷键直接粘贴下一条？",
                    "仅当你在目标窗口按 ⌃⌥N 时，才向该应用发送一次 ⌘V。请先点好输入位置。部分应用、焦点变化或权限不足时，请手动粘贴。\n\n此功能需要 macOS 辅助功能权限。手动取用无需此权限。",
                    "继续开启")
            else { return }
            if CGPreflightPostEventAccess() || CGRequestPostEventAccess() {
                prefs.set(true, forKey: "direct")
                redraw()
                signal("已开启按 ⌃⌥N 直接粘贴")
            } else {
                inform("直接粘贴暂未启用", "你仍可以按 ⌃⌥N 取用，再按 ⌘V 粘贴。若希望一步完成，可在系统设置的「隐私与安全性」中允许超级剪贴板使用辅助功能，然后回来重新开启。")
            }
        #endif
    }
    func showHelp() {
        let title = "超级剪贴板  ·  使用说明"
        let shortcut = hotkeys.panelEnabled ? "按 " + hotkeys.displayPanel : "点菜单栏上的剪贴板图标"
        let extra = permissionBlocked ? "系统拒绝访问时，请在系统设置中搜索「剪贴板」或「粘贴」，允许此应用读取，再点恢复记录。\n\n" : ""
        let text =
            extra
            + "⌘V 后松开 Command，5 秒内按 ↓ 换贴。识别到搜索栏时，单按 ↓ 选搜索建议，先按 ↑ 再于 0.4 秒内按 ↓ 才打开换贴。列表中用 ↑ ↓ 选择，回车只替换刚粘贴的那一段。显示「仅复制」时请手动选中原文后粘贴。下次 ⌘V 会默认使用刚选中的文字。按 Esc 取消。面板顶部可练习和授权。\n\n"
            + shortcut
            + " 打开历史，输入关键词搜索。用 ↑ ↓ 选择，按回车复制，回到目标窗口按 ⌘V 粘贴。⇧↩ 复制纯文字或文件路径。\n\n点「开始连拷」，回到原应用逐条按 ⌘C。切到目标位置，按 ⌃⌥N 取一条，再按 ⌘V。也可用 ⌘J 加入队列，右键调整顺序。取出后不会自动删除历史。\n\n⌘R 暂停或恢复，⌘D 收藏。来源通过前台应用等信息估计，隐私过滤可能漏判。敏感操作前请暂停。文件只记原位置。\n\n点右上角齿轮或右键菜单栏图标可修改设置。"
        inform(title, text)
    }
}
