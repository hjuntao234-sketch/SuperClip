import AppKit

extension ClipApp {
    func buildWelcome() {
        for (i, c) in [temporary, week].enumerated() {
            c.frame = NSRect(x: 342, y: 125 + i * 78, width: 355, height: 66)
            let mode: Retention = i == 0 ? .session : .week
            c.title = mode.label
            c.desc = i == 0 ? "退出时清空全部记录，包括收藏。" : "本机加密保存，收藏保留到手动删除。"
            c.name(c.title + "，" + c.desc)
            c.setAccessibilityRole(.radioButton)
            c.tap = { [weak self] in self?.choose(mode) }
            welcome.addSubview(c)
        }
        choose(.session)
        sample.frame = NSRect(x: 342, y: 359, width: 130, height: 41)
        sample.update("试用示例", "", .soft)
        sample.size = 14
        sample.tap = { [weak self] in self?.enterDemo() }
        start.frame = NSRect(x: 483, y: 359, width: 214, height: 41)
        start.size = 14
        start.tail = true
        start.update("开始记录", "arrow.right", .main)
        start.tap = { [weak self] in
            guard let self else { return }
            self.blocking += 1
            defer { self.blocking -= 1 }
            do {
                try self.begin(self.selectedMode)
                self.showPanel()
            } catch { self.inform("无法启用本机保存", "上次的历史保持不变。请检查钥匙串访问和磁盘空间，或选择「仅本次运行」。") }
        }
        welcomeClose.frame = NSRect(x: 686, y: 10, width: 32, height: 32)
        welcomeClose.symbolSize = 13
        welcomeClose.update("", "xmark", .icon, "收起到菜单栏，暂不记录")
        welcomeClose.tap = { [weak self] in self?.hide() }
        for c in [sample, start, welcomeClose] { welcome.addSubview(c) }
    }
    func buildMain() {
        func add(
            _ b: ClipButton, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat,
            _ tap: @escaping (ClipApp) -> Void
        ) {
            b.frame = NSRect(x: x, y: y, width: w, height: h)
            b.tap = { [weak self] in if let self { tap(self) } }
            main.addSubview(b)
        }
        add(pauseButton, 157, 13, 111, 30) { $0.toggleRecord() }
        pauseButton.size = 12.4
        pauseButton.symbolSize = 14
        add(help, 712, 12, 33, 32) { $0.showHelp() }
        help.update("", "questionmark.circle", .icon, "使用说明")
        help.symbolSize = 17
        add(gear, 748, 12, 33, 32) { $0.settings(sender: $0.gear) }
        gear.update("", "gearshape", .icon, "设置和隐私")
        gear.symbolSize = 17
        add(closeButton, 784, 12, 33, 32) { $0.hide() }
        closeButton.update("", "xmark", .icon, "收起  Esc")
        closeButton.symbolSize = 13
        query.frame = NSRect(x: 50, y: 65, width: 236, height: 23)
        query.isBordered = false
        query.isBezeled = false
        query.drawsBackground = false
        query.focusRingType = .none
        query.lineBreakMode = .byTruncatingTail
        query.font = .systemFont(ofSize: 14.2)
        query.textColor = .ink
        query.cell?.usesSingleLineMode = true
        query.cell?.isScrollable = true
        query.placeholderString = "搜索内容、备注或来源"
        query.delegate = self
        query.setAccessibilityLabel("搜索剪贴板历史")
        main.addSubview(query)
        add(cancelSearch, 285, 62, 26, 28) { $0.resetQuery() }
        cancelSearch.update("", "xmark.circle", .icon, "清空搜索")
        cancelSearch.isHidden = true
        var x: CGFloat = 330
        for (i, s) in Shelf.allCases.enumerated() {
            let t = ClipButton()
            let width: CGFloat = [62, 64, 64, 64, 64, 120][i]
            tabs[s] = t
            add(t, x, 59, width, 34) { $0.switchShelf(s) }
            t.size = 12.7
            t.symbolSize = 14
            x += width + 5
        }
        add(collect, 207, 118, 109, 29) { $0.toggleBatch() }
        collect.size = 12.4
        collect.symbolSize = 13
        add(queueMenu, 163, 118, 33, 29) { $0.queueOptions(sender: $0.queueMenu) }
        queueMenu.update("", "ellipsis.circle", .icon, "管理顺序粘贴")
        queueMenu.isHidden = true
        cleanScroll(scroll)
        scroll.frame = NSRect(x: 10, y: 153, width: 319, height: 354)
        scroll.documentView = list
        list.configure = { [weak self] i, line in self?.configureRow(i, line) }
        scroll.contentView.postsBoundsChangedNotifications = true
        scrollMonitor = NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification, object: scroll.contentView, queue: .main
        ) { [weak self] _ in self?.list.fill() }
        main.addSubview(scroll)
        main.addSubview(preview)
        preview.pin.tap = { [weak self] in self?.favorite() }
        preview.more.tap = { [weak self] in if let self { self.itemOptions(sender: self.preview.more) } }
        add(secondary, 492, 525, 156, 36) { $0.secondaryPressed() }
        add(primary, 658, 525, 160, 36) { $0.primaryPressed() }
        primary.symbolSize = 14
    }
    func resetQuery() {
        query.stringValue = ""
        if let field = query.currentEditor() { field.string = "" }
        selected = nil
        redraw()
        if !testing { panel.makeFirstResponder(query) }
    }
    func controlTextDidChange(_ obj: Notification) {
        if obj.object as? NSTextField === query {
            selected = nil
            clearNote()
            redraw()
        }
    }
    func switchShelf(_ destination: Shelf, clear: Bool = false) {
        shelf = destination
        selected = nil
        if clear {
            query.stringValue = ""
            query.currentEditor()?.string = ""
        }
        clearNote()
        redraw()
        if !testing { panel.makeFirstResponder(query) }
    }
    func configureRow(_ i: Int, _ line: ClipLine) {
        guard rows.indices.contains(i) else { return }
        let ref = rows[i]
        guard let c = library.item(ref.clip) else { return }
        line.entry = c
        line.index = i
        line.chosen = selected == ref.id
        line.slot = ref.position
        line.thumb = nil
        line.shortcut = i < 9 && shelf != .queue ? "⌘\(i+1)" : ""
        line.isNext = ref.position == library.cursor
        line.isDone = (ref.position ?? Int.max) < library.cursor
        if ref.position == nil {
            if case .png(let data, _, _) = c.payload {
                if thumbs[c.id] == nil { thumbs[c.id] = ImageTools.thumb(data, side: 92) }
                line.thumb = thumbs[c.id]
            }
        }
        line.name(c.title + "，" + c.source.name, hint: ref.position == nil ? "双击复制，右键查看更多操作" : "右键调整顺序或设为下一条")
        line.setAccessibilityRole(.button)
        line.setAccessibilitySelected(line.chosen)
        line.pick = { [weak self] count in
            guard let self else { return }
            self.pick(ref.id)
            if count >= 2 {
                if ref.position != nil { self.prepareSelected() } else { self.copyCurrent() }
            }
        }
        line.tap = { [weak self] in self?.pick(ref.id) }
        line.star = { [weak self] in self?.favorite(ref.clip) }
        line.menuAction = { [weak self, weak line] event in
            guard let self, let line else { return }
            self.pick(ref.id)
            self.itemOptions(sender: line, event: event)
        }
    }
    func pick(_ id: UUID) {
        guard rows.contains(where: { $0.id == id }) else { return }
        selected = id
        clearNote()
        redraw()
    }
    func move(_ amount: Int) {
        guard !rows.isEmpty else { return }
        let target = min(rows.count - 1, max(0, (rowIndex ?? 0) + amount))
        pick(rows[target].id)
    }
    func refreshQueueSelection() {
        if shelf == .queue {
            if library.queue.indices.contains(library.cursor) {
                selected = library.queue[library.cursor].id
            } else {
                selected = library.queue.last?.id
            }
        }
    }
    func redraw() {
        syncStatus()
        guard started || demo else { return }
        let search = query.stringValue.trimmed
        let seq = shelf == .queue
        let batch = library.batch
        rows = library.rows(shelf, query: search)
        if rowIndex == nil {
            if seq && search.isEmpty { refreshQueueSelection() }
            if rowIndex == nil { selected = rows.first?.id }
        }
        let noRecords = rows.isEmpty
        let count = library.remaining
        main.demo = demo
        main.keyhint = hotkeys.displayPanel
        pauseButton.update(
            demo ? "返回开始" : isRecording ? "正在记录" : "已暂停",
            demo ? "chevron.left" : isRecording ? "pause.circle" : "play.circle",
            isRecording ? .positive : .active, demo ? "结束示例，回到开始页" : isRecording ? "暂停记录" : "从下次复制起恢复记录")
        cancelSearch.isHidden = search.isEmpty
        for (s, t) in tabs {
            let suffix = s == .queue && count > 0 ? " \(count)" : ""
            t.update(s.rawValue + suffix, s.symbol, s == shelf ? .tabSelected : .tab)
            t.setAccessibilitySelected(s == shelf)
        }
        let section = shelf == .all ? "最近复制" : shelf == .pinned ? "我的收藏" : shelf.rawValue
        main.title =
            search.isEmpty
            ? (seq ? "待取 \(count)  /  共 \(library.queue.count) 条" : section + "  ·  " + String(rows.count))
            : "找到 \(rows.count) 条"
        queueMenu.isHidden = !seq || library.queue.isEmpty
        collect.update(
            demo ? (seq ? "重置示例" : "试试队列") : batch ? "结束连拷" : "开始连拷",
            demo
                ? (seq ? "arrow.clockwise" : "list.number")
                : batch ? "stop.fill" : "plus.rectangle.on.rectangle", batch ? .active : .quiet,
            demo ? "用示例体验顺序粘贴" : batch ? "停止向队列追加新复制的内容" : "把接下来复制的内容自动加入队列")
        collect.isDisabled = !isRecording && !demo
        let ids = Set(library.history.map(\.id))
        thumbs = thumbs.filter { ids.contains($0.key) }
        list.update(count: rows.count, width: scroll.contentSize.width - 2)
        if let idx = rowIndex { list.scrollRow(idx) }
        main.leftNote = ""
        main.prompt = ""
        var title = ""
        var hint = ""
        if noRecords {
            if !search.isEmpty {
                main.leftNote = "没有匹配的记录"
                main.prompt = "试试别的关键词，或切到「全部」"
                title = "换个词试试"
                hint = "也能搜文件名、应用名称和你写的备注"
            } else if seq {
                main.leftNote = "顺序粘贴队列为空"
                main.prompt = batch ? "回到原应用，逐条按 ⌘C" : "点「开始连拷」，或从历史里加入"
            } else if shelf == .pinned {
                main.leftNote = "还没有收藏"
                main.prompt = "选中记录，点星标或按 ⌘D"
                title = "把常用的几条放在这里"
                hint = retention == .session ? "仅本次运行模式下，退出时收藏也会清空" : "本机保存模式下，收藏会一直保留到你删除"
            } else if !isRecording && !demo {
                main.leftNote = permissionBlocked ? "缺少剪贴板访问权限" : "记录已暂停"
                main.prompt = permissionBlocked ? "点右上角的问号查看设置" : "点上方「已暂停」即可恢复"
                title = "暂停期间不会添加新记录"
                hint = "恢复后从下一次复制开始"
            } else {
                main.leftNote = shelf == .all ? "等你第一次复制" : "还没有" + shelf.rawValue + "记录"
                main.prompt = "⌘C 复制后，回到这里选取"
                title = "复制几条，随时找回来"
                hint = hotkeys.panelEnabled ? "在其他应用里按 " + hotkeys.displayPanel + " 打开历史" : "点菜单栏上的剪贴板图标打开历史"
            }
        }
        let pos = row?.position
        var caption: String = ""
        if let p = pos {
            caption = "第 \(p+1) 条" + (p == library.cursor ? "  ·  下一条" : p < library.cursor ? "  ·  已取出" : "")
        } else if let c = current, !c.label.isEmpty {
            caption = c.label
        }
        preview.present(
            current, query: search, shelf: !search.isEmpty && noRecords ? .all : shelf, slot: caption,
            emptyTitle: title, emptyHint: hint, demo: demo)
        if seq {
            let ended = count == 0 && !library.queue.isEmpty
            let nextSelected = pos == library.cursor && count > 0
            primary.update(
                ended ? "从头再来" : demo ? "模拟取下一条" : "取下一条  ↩",
                ended ? "arrow.counterclockwise" : "arrow.forward.circle", .main)
            primary.isDisabled = library.queue.isEmpty || (!search.isEmpty && !nextSelected)
            secondary.update(
                nextSelected || pos == nil ? "撤回一步" : "设为下一条",
                nextSelected || pos == nil ? "arrow.uturn.backward" : "arrow.up.to.line", .soft)
            secondary.isDisabled = (nextSelected || pos == nil) && library.cursor == 0
        } else {
            primary.update(demo ? "模拟复制" : "复制   ↩", "doc.on.doc", .main)
            secondary.update("加入队列   ⌘J", "text.badge.plus", .soft)
            primary.isDisabled = noRecords
            secondary.isDisabled = noRecords
        }
        if !statusIssue.isEmpty {
            main.footer = statusIssue
        } else if demo {
            main.footer = "示例模式   ·   复制操作只做演示，不会改动剪贴板"
        } else if seq {
            if batch {
                main.footer = "连拷中  ·  每次复制都会加入队列，取下一条时结束"
            } else if let i = pos, i != library.cursor && count > 0 {
                main.footer = "将取出第 \(library.cursor+1) 条，点「设为下一条」可改为第 \(i+1) 条"
            } else if !hotkeys.nextEnabled && count > 0 {
                main.footer = "请点「取下一条」，再回到目标应用按 ⌘V"
            } else {
                main.footer = direct ? "回到目标窗口，按 ⌃⌥N 直接粘贴下一条" : "⌃⌥N 取下一条     ⌘V 粘贴     右键调整顺序"
            }
        } else if noRecords {
            main.footer = retention.label + "   ·   最多 200 条   ·   右上角设置可更改"
        } else {
            main.footer =
                current?.payload.kind == .image
                ? "↑ ↓ 选择      ⌘D 收藏      右键查看更多操作"
                : "↑ ↓ 选择      ⌘D 收藏      ⇧↩ " + (current?.payload.kind == .files ? "复制路径" : "只复制文字")
        }
        main.needsDisplay = true
    }
    func clearNote() {
        pendingMessage?.cancel()
        pendingMessage = nil
        main.message = ""
        main.alert = false
        main.needsDisplay = true
    }
    func note(_ info: String, error: Bool = false) {
        clearNote()
        main.message = info
        main.alert = error
        main.needsDisplay = true
        let work = DispatchWorkItem { [weak self] in
            self?.main.message = ""
            self?.main.needsDisplay = true
        }
        pendingMessage = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (error ? 5 : 2.6), execute: work)
    }
    func signal(_ info: String, error: Bool = false) {
        if testing || panel.isVisible { note(info, error: error) } else { toast.show(info, warning: error) }
    }
}
