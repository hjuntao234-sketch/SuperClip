import AppKit
import Carbon.HIToolbox

extension ClipApp {
    func refreshAfterChange() {
        if panel.isVisible || testing { redraw() } else { syncStatus() }
    }
    func favorite(_ item: UUID? = nil) {
        guard let id = item ?? current?.id else { return }
        if library.togglePin(id) {
            let added = library.item(id)?.favorite == true
            if !added && retention == .week { library.expire() }
            persist(immediate: !added)
            redraw()
            note(added ? "已加入收藏" : "已取消收藏")
        } else {
            note("最多收藏 60 条，请先整理", error: true)
        }
    }
    func rename() {
        guard let item = current else { return }
        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 26))
        input.stringValue = item.label
        input.placeholderString = "例如「对数课的引入」"
        let a = NSAlert()
        a.messageText = "给这条记录加备注"
        a.informativeText = "备注最多 64 个字。留空可移除备注，复制时只会使用原内容。"
        a.addButton(withTitle: "保存")
        a.addButton(withTitle: "取消")
        a.accessoryView = input
        a.window.initialFirstResponder = input
        if modal(a) == .alertFirstButtonReturn {
            library.rename(item.id, input.stringValue)
            persist()
            redraw()
        }
    }
    func enqueue() {
        guard let c = current else { return }
        if library.append(c.id) {
            redraw()
            note("已加入队列，待取 \(library.remaining) 条")
        } else {
            note("队列最多 80 条，请先整理", error: true)
        }
    }
    func deleteCurrent() {
        guard let c = current else { return }
        if let i = row?.position {
            library.removeSlot(i)
            redraw()
            note("已从队列移除，历史记录仍在")
            return
        }
        if (c.favorite || library.queue.contains(where: { $0.clip == c.id })) && !demo {
            guard confirm("删除这条记录？", "这会同时从收藏和队列移除它。原文件和系统剪贴板不会被删除。", "删除") else { return }
        }
        library.delete([c.id])
        persist(immediate: true)
        redraw()
        if statusIssue.isEmpty { note("已从历史中删除") }
    }
    func clearHistory(keepFavorites: Bool) {
        guard started else { return }
        let count = library.history.count - (keepFavorites ? library.pinned : 0)
        guard count > 0 else {
            signal("没有需要清理的记录")
            return
        }
        let text = keepFavorites ? "收藏会保留，其他记录及其队列项会移除。" : "包括所有收藏和队列项。"
        let phrase = keepFavorites ? "清空未收藏的 \(count) 条记录？" : "清空全部 \(count) 条记录？"
        guard confirm(phrase, text + "此操作无法撤销，不会更改系统剪贴板或原文件。", "确认清空") else { return }
        clearConfirmed(keepFavorites: keepFavorites)
    }
    func clearConfirmed(keepFavorites: Bool) {
        if isRecording { recorder.resume(poll: !testing) }
        pasteGate.cancel()
        library.batch = false
        library.clear(keepFavorites: keepFavorites)
        clearPreview()
        persist(immediate: true)
        refreshAfterChange()
        if statusIssue.isEmpty { signal(keepFavorites ? "已清理未收藏的记录" : "已清空历史和收藏") }
    }
    func primaryPressed() {
        if shelf == .queue {
            if library.remaining == 0 && !library.queue.isEmpty { restartQueue() } else { takeNext() }
        } else {
            copyCurrent()
        }
    }
    func secondaryPressed() {
        if shelf == .queue {
            if let i = row?.position, i != library.cursor { prepareSelected() } else { undoStep() }
        } else {
            enqueue()
        }
    }
    func copyCurrent(plain: Bool = false) {
        guard let c = current else { return }
        if demo {
            note("已模拟复制，真实剪贴板没有改变")
            return
        }
        guard started else { return }
        do {
            try recorder.restore(c.payload, plain: plain)
            let word = plain && c.payload.kind == .files ? "路径" : c.payload.kind.rawValue
            if !testing {
                hide()
                toast.show("已复制" + word + "，按 ⌘V 粘贴")
            }
        } catch { note(error.localizedDescription, error: true) }
    }
    func prepareSelected() {
        guard let pos = row?.position else { return }
        library.markReady(pos)
        refreshQueueSelection()
        redraw()
        note("下一条将取出第 \(pos+1) 条")
    }
    func undoStep() {
        library.rewind()
        refreshQueueSelection()
        redraw()
        note("已退回一步，不会撤销其他应用里的粘贴")
    }
    func restartQueue() {
        library.restart()
        query.stringValue = ""
        refreshQueueSelection()
        redraw()
        note("可以从第一条重新取用")
    }
    func clearQueue() {
        if !demo && !confirm("清空顺序粘贴队列？", "停止连拷，历史和收藏会保留。", "清空队列") { return }
        if started { recorder.series += 1 }
        library.resetQueue()
        redraw()
    }
    func toggleBatch() {
        if demo {
            if shelf == .queue {
                library = Examples.make()
                thumbs = [:]
            }
            switchShelf(.queue, clear: true)
            return
        }
        guard isRecording else {
            signal("请先恢复记录", error: true)
            return
        }
        if library.batch {
            finishCollection { [weak self] in self?.signal("已结束连拷，按 ⌃⌥N 取下一条") }
            return
        }
        if library.remaining == 0 { library.resetQueue() }
        guard library.queue.count < ClipLibrary.maxQueue else {
            signal("队列已满，请先清空", error: true)
            return
        }
        // An item already copied just before the button was pressed belongs to history only.
        recorder.observe()
        recorder.series += 1
        library.batch = true
        switchShelf(.queue, clear: true)
        if !testing {
            hide()
            toast.show(hotkeys.nextEnabled ? "连拷已开启，逐条 ⌘C，再按 ⌃⌥N 取用" : "连拷已开启，复制后请从面板取用")
        }
    }
    func finishCollection(_ completion: @escaping () -> Void) {
        if !library.batch || !started {
            completion()
            return
        }
        guard !finishingBatch else { return }
        finishingBatch = true
        recorder.observe()
        let series = recorder.series
        recorder.drain { [weak self] in
            guard let self else { return }
            self.finishingBatch = false
            guard self.recorder.series == series, self.started else { return }
            self.library.batch = false
            self.recorder.series += 1
            self.refreshAfterChange()
            completion()
        }
    }
    func moveSlot(_ direction: Int) {
        guard let i = row?.position else { return }
        library.moveSlot(i, delta: direction)
        redraw()
    }
    func takeNext(fromShortcut: Bool = false) {
        guard !finishingBatch && !pasteGate.busy else { return }
        if demo {
            guard library.remaining > 0 else { return }
            let n = library.cursor + 1
            library.advance()
            refreshQueueSelection()
            redraw()
            note("已模拟取出第 \(n) 条，真实剪贴板没有改变")
            return
        }
        guard started else { return }
        #if CLIP_TEST
            let target: PasteTarget? = nil
        #else
            let target =
                fromShortcut && direct && !testing && !panel.isVisible
                ? PasteTarget.snapshot(excluded: recorder.excluded) : nil
        #endif
        if library.batch {
            let change = recorder.boardChange
            finishCollection { [weak self] in
                guard let self else { return }
                guard self.recorder.boardChange == change else {
                    self.signal("剪贴板已变化，请再取一次", error: true)
                    return
                }
                self.deliverNext(target: target)
            }
        } else {
            deliverNext(target: target)
        }
    }
    func deliverNext(target: PasteTarget?) {
        guard let c = library.next else {
            signal("队列没有待取内容", error: true)
            return
        }
        let step = library.cursor + 1
        do {
            try recorder.restore(c.payload)
            library.advance()
            refreshQueueSelection()
            let info = "第 \(step) / \(library.queue.count) 条"
            let manual = info + " 已取出，按 ⌘V 粘贴"
            if panel.isVisible && !testing { hide() }
            refreshAfterChange()
            #if !CLIP_TEST
                if direct && !testing, let target, let bundle = target.app.bundleIdentifier,
                    target.app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
                    PastePolicy.allow(
                        bundle, excluded: recorder.excluded, secure: IsSecureEventInputEnabled()),
                    CGPreflightPostEventAccess()
                {
                    pasteGate.request(
                        target, boardCount: recorder.boardChange,
                        isReady: { [weak self] in
                            guard let self else { return false }
                            return self.direct && !self.panel.isVisible && self.blocking == 0
                                && NSApp.modalWindow == nil
                                && PastePolicy.allow(
                                    bundle, excluded: self.recorder.excluded,
                                    secure: IsSecureEventInputEnabled())
                        }, change: { [weak self] in self?.recorder.boardChange ?? -1 },
                        done: { [weak self] ok in
                            if ok {
                                self?.signal(info + " 已发送粘贴指令")
                            } else {
                                self?.signal(info + " 未自动粘贴，请核对剪贴板", error: true)
                            }
                        })
                    return
                }
            #endif
            signal(manual)
        } catch { signal(error.localizedDescription, error: true) }
    }
    func joinedText() -> String? {
        let parts = library.queue.dropFirst(library.cursor).compactMap { slot -> String? in
            guard let item = library.item(slot.clip), case .text(let value, _, _) = item.payload else {
                return nil
            }
            return value
        }
        guard parts.count > 0, parts.count == library.remaining,
            parts.reduce(0, { $0 + $1.utf8.count }) <= 8 * 1024 * 1024
        else { return nil }
        return parts.joined(separator: "\n")
    }
    func copyMerged() {
        guard let value = joinedText() else {
            note("仅支持合并 8 MB 以内的待取文字", error: true)
            return
        }
        if demo {
            note("模拟合并了 \(library.remaining) 条，队列保留")
            return
        }
        guard started else { return }
        do {
            try recorder.restore(.plain(value))
            if !testing {
                hide()
                toast.show("已按行合并，按 ⌘V 粘贴。队列保留")
            }
        } catch { note(error.localizedDescription, error: true) }
    }
}
