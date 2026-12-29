import AppKit
import Carbon.HIToolbox
import CryptoKit

func fileReader(name: String, folder: String) throws {
    guard name.hasPrefix("io.github.hjuntao234-sketch.superclip.fixture."),
        URL(fileURLWithPath: folder).lastPathComponent.hasPrefix("sample-")
    else { exit(3) }
    let p = NSPasteboard(name: .init(name))
    let items = p.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
    let dir = URL(fileURLWithPath: folder).appendingPathComponent("课堂 资料", isDirectory: true)
    let file = dir.appendingPathComponent("讲义 #1.txt")
    guard let items, items.map({ $0.path }) == [file.path, dir.path],
        try Data(contentsOf: items[0]) == Data("教学样本".utf8),
        try FileManager.default.contentsOfDirectory(atPath: items[1].path) == ["讲义 #1.txt"]
    else { exit(4) }
    print("Peer file consumer read both items and matched original bytes.")
}

enum Failure: Error { case validation(String) }
final class Checks {
    let pc: ClipApp
    let board: NSPasteboard
    let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
        .appendingPathComponent("checks", isDirectory: true)
    let source = SourceApp(id: "sample.notes", name: "课堂笔记")
    lazy var tmp = root.appendingPathComponent("sample-" + UUID().uuidString, isDirectory: true)
    var passed = 0
    init(_ pc: ClipApp, board: NSPasteboard) {
        self.pc = pc
        self.board = board
    }
    func expect(_ condition: @autoclosure () throws -> Bool, _ description: String) throws {
        guard try condition() else { throw Failure.validation(description) }
        passed += 1
    }
    func shot(_ name: String) throws {
        guard let view = pc.panel.contentView else { throw Failure.validation("view") }
        try screenshot(view, name)
    }
    func screenshot(_ view: NSView, _ name: String) throws {
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
            throw Failure.validation("missing view bitmap")
        }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        // Keep generated previews independent of the developer's display profile.
        guard let standard = bitmap.converting(to: .sRGB, renderingIntent: .default),
            let data = standard.representation(using: .png, properties: [:])
        else {
            throw Failure.validation("cannot render " + name + " as sRGB")
        }
        try data.write(to: root.appendingPathComponent(name + ".png"))
    }
    func run() throws {
        setbuf(stdout, nil)
        try expect(
            !pc.panel.isVisible && pc.testing && !boardUsed,
            "testing on an offscreen app with no clipboard handle")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        try ClipLogo.makeIcon(root.appendingPathComponent("SuperClip.iconset"))
        pc.panel.appearance = NSAppearance(named: .aqua)
        try shot("welcome")
        pc.choose(.week)
        pc.panel.appearance = NSAppearance(named: .darkAqua)
        try shot("welcome-dark")
        pc.choose(.session)
        pc.panel.appearance = NSAppearance(named: .aqua)
        pc.sample.tap?()
        try expect(pc.demo && !pc.started && !pc.isRecording, "isolated demo")
        try shot("samples")
        pc.tabs[.image]?.tap?()
        try shot("image")
        pc.tabs[.files]?.tap?()
        try shot("files")
        pc.switchShelf(.queue)
        try shot("order")
        pc.primary.tap?()
        try expect(pc.library.remaining == 2, "demo queue advances")
        pc.panel.appearance = NSAppearance(named: .darkAqua)
        try shot("order-night")
        pc.switchShelf(.all)
        pc.query.stringValue = "对数"
        pc.redraw()
        try shot("search-night")
        pc.primary.tap?()
        pc.secondary.tap?()
        pc.exitDemo()
        try expect(
            !boardUsed && pc.library.history.isEmpty && !pc.prefs.bool(forKey: "accepted"),
            "demo did not obtain clipboard handle")
        pc.panel.appearance = NSAppearance(named: .aqua)
        board.clearContents()
        board.setString("Before opt-in", forType: .string)
        try pc.begin(.session)
        pc.showPanel()
        pc.sourceOverride = { self.source }
        pc.recorder.observe()
        try expect(
            pc.isRecording && pc.library.history.isEmpty && pc.vault == nil,
            "startup uses a fresh baseline and no vault")
        try shot("first")
        pc.switchShelf(.queue)
        try shot("order-empty")
        pc.switchShelf(.all)
        try expect(!pc.direct, "automatic paste starts off")
        try more()
        try expect(!pc.panel.isVisible && pc.testing, "checks never presented a window")
    }
    func wait(_ msg: String, until ready: () -> Bool) throws {
        let deadline = Date().addingTimeInterval(2)
        while !ready() && deadline.timeIntervalSinceNow > 0 {
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        }
        try expect(ready(), msg)
    }
    func drain() throws {
        var done = false
        pc.recorder.drain { done = true }
        try wait("wait for serialized read operations") { done }
    }
    func put(_ s: String) {
        board.clearContents()
        board.setString(s, forType: .string)
    }
    func receive(_ s: String) throws {
        put(s)
        pc.recorder.observe()
        try drain()
    }
    func more() throws {
        try checkpoints()
        try history()
        try transfer()
        try storage()
        try guards()
        try shortcuts()
        try viewQuality()
        try verifyInline()
        try verifyComposer()
        try nativeFields()
    }
    func checkpoints() throws {
        try drain()
        try expect(pc.library.history.isEmpty, "pre-opt-in item excluded")
        try receive("这是一条课堂笔记")
        try expect(
            pc.library.history.count == 1 && pc.library.history[0].payload == .plain("这是一条课堂笔记"),
            "read after opt-in")
        pc.toggleRecord()
        try receive("复制时已经暂停")
        pc.toggleRecord()
        pc.recorder.observe()
        try drain()
        try expect(pc.library.history.count == 1, "paused copies not ingested after resuming")
        put("pending copy")
        pc.recorder.observe()
        pc.pauseRecord()
        try drain()
        pc.toggleRecord()
        try expect(pc.library.history.count == 1, "in-flight copy discarded on pause")
        pc.suspend(Notification(name: .init("lock")))
        try receive("锁屏")
        pc.wake(Notification(name: .init("unlock")))
        pc.recorder.observe()
        try drain()
        try expect(pc.isRecording && pc.library.history.count == 1, "lock and unlock reset the baseline")
        pc.pauseRecord()
        pc.suspend(Notification(name: .init("lock")))
        pc.wake(Notification(name: .init("unlock")))
        try expect(!pc.isRecording, "manual pause survives sleep")
        pc.toggleRecord()
        pc.prefs.set(["sample.notes": "课堂笔记"], forKey: "ignore")
        pc.updateRecorder()
        try receive("不应记入的指定应用")
        try expect(pc.library.history.count == 1, "exclude foreground bundle")
        pc.prefs.removeObject(forKey: "ignore")
        pc.updateRecorder()
        for s in [
            "651234", "验证码 432156", "password = abcdef", "sk-proj-" + String(repeating: "0", count: 22),
            "3333 4444 5555 6666",
        ] {
            try receive(s)
        }
        try expect(pc.library.history.count == 1, "filter marked patterns and simple codes")
        pc.prefs.set(true, forKey: "includeNumbers")
        pc.updateRecorder()
        try receive("2026")
        try expect(pc.library.history.count == 2, "opt back into numeric classroom content")
        pc.prefs.removeObject(forKey: "includeNumbers")
        pc.updateRecorder()
        pc.clearConfirmed(keepFavorites: false)
        try expect(
            pc.library.history.isEmpty && board.string(forType: .string) == "2026",
            "clear leaves clipboard unchanged")
        put("普通记录")
        pc.toggleBatch()
        try receive("甲")
        try receive("乙")
        put("甲")
        pc.takeNext(fromShortcut: true)
        try wait("drain last Ctrl-C before reading sequence") { !self.pc.finishingBatch }
        try expect(
            pc.library.history.count == 3 && pc.library.queue.count == 3,
            "unrelated entry before start excluded from queue")
        try expect(
            !pc.library.batch && pc.library.cursor == 1 && board.string(forType: .string) == "甲",
            "first next ends batch and recalls first copy")
        pc.takeNext(fromShortcut: true)
        try expect(board.string(forType: .string) == "乙", "second retained")
        pc.takeNext(fromShortcut: true)
        try expect(
            board.string(forType: .string) == "甲" && pc.library.remaining == 0,
            "deduplicated copy still gets its own slot")
        pc.recorder.observe()
        try drain()
        try expect(pc.library.history.count == 3, "restoring is not recorded")
        pc.restartQueue()
        try expect(pc.joinedText() == "甲\n乙\n甲", "queue order during merging")
        pc.copyMerged()
        try expect(
            board.string(forType: .string) == "甲\n乙\n甲" && pc.library.cursor == 0,
            "one combined copy leaves queue intact")
        pc.switchShelf(.queue)
        pc.move(1)
        pc.moveSlot(-1)
        try expect(pc.joinedText() == "乙\n甲\n甲", "move one slot")
        pc.move(1)
        pc.prepareSelected()
        try expect(pc.library.cursor == 1 && pc.library.remaining == 2, "jump to selected position")
        pc.undoStep()
        try expect(pc.library.cursor == 0, "rewind")
        pc.deleteCurrent()
        try expect(
            pc.library.queue.count == 2 && pc.library.history.count == 3, "remove individual slot only")
        pc.switchShelf(.all)
        pc.favorite()
        pc.clearConfirmed(keepFavorites: true)
        try expect(
            pc.library.pinned == 1 && pc.library.history.count == 1 && pc.library.queue.count == 2,
            "keep favorite references only")
        put("pending deletion")
        pc.recorder.observe()
        pc.clearConfirmed(keepFavorites: false)
        try drain()
        try expect(
            pc.library.history.isEmpty && pc.library.queue.isEmpty,
            "in-flight capture does not resurrect after clear")
        pc.accept(.skip(.denied), source: source, date: Date(), token: pc.recorder.series)
        try expect(!pc.isRecording && pc.permissionBlocked, "access denied pauses, no repeated prompting")
        pc.toggleRecord()
    }
    func history() throws {
        let store = ClipLibrary(capacity: 4, byteLimit: 40)
        let a = store.record(.plain("甲")).id!
        store.togglePin(a)
        store.rename(a, "  课前导入 ")
        let b = store.record(.plain("乙")).id!
        store.append(b)
        for name in ["丙", "丁", "戊", "己"] { store.record(.plain(name)) }
        try expect(
            store.history.map { $0.payload.title } == ["己", "戊", "乙", "甲"],
            "capacity preserves queued and favorite content")
        let same = store.record(.plain("甲"), from: source)
        try expect(
            !same.newlyAdded && same.id == a && store.item(a)?.favorite == true
                && store.item(a)?.title == "课前导入",
            "duplicate updates existing item, retaining note and favorite")
        try expect(store.rows(.text, query: "导入 课堂").count == 1, "multi-token search")
        store.rename(a, "Logarithm")
        try expect(
            store.rows(.pinned, query: "课堂 ＬＯＧ").count == 1 && store.rows(.all, query: "课前").isEmpty,
            "rename invalidates case- and width-insensitive search")
        try expect(
            store.record(.plain(String(repeating: "A", count: 41))).id == nil && store.history.count == 4,
            "single oversized item rejected atomically")
        try expect(
            store.record(.plain(String(repeating: "B", count: 37))).id == nil && store.history.count == 4,
            "no destructive eviction on impossible fit")
        let queue = ClipLibrary()
        queue.batch = true
        for _ in 0..<83 { queue.record(.plain("x")) }
        try expect(
            queue.queue.count == 80 && !queue.batch && queue.history.count == 1, "queue cap and history dedup"
        )
        queue.advance()
        queue.advance()
        queue.removeSlot(0)
        try expect(queue.cursor == 1 && queue.remaining == 78, "completed queue slot removal")
        queue.delete([queue.history[0].id])
        try expect(queue.cursor == 0 && queue.queue.isEmpty, "purge every referenced slot on deletion")
        let shelf = ClipLibrary()
        for i in 0..<61 {
            let x = shelf.record(.plain("条目\(i)")).id!
            shelf.togglePin(x)
        }
        try expect(shelf.pinned == 60, "favorite cap")
        let old = Date().addingTimeInterval(-ClipLibrary.age - 4)
        let oldPin = shelf.record(.plain("old"), at: old).id!
        let pin = shelf.history.last!
        shelf.togglePin(pin.id)
        shelf.togglePin(oldPin)
        let expired = shelf.record(.plain("expired"), at: old).id!
        shelf.append(expired)
        try expect(
            shelf.expire() == 1 && shelf.item(oldPin) != nil && shelf.remaining == 0,
            "7 day expiry also clears expired queue links, retains favorites")
    }
    func read() -> ClipboardRead {
        PasteboardBridge.read(board, source: source, excluded: [], skipDigits: true).decoded()
    }
    func transfer() throws {
        let rtf = Data("{\\rtf1\\ansi abc}".utf8)
        let html = Data("<b>abc</b>".utf8)
        let item = NSPasteboardItem()
        item.setString("abc", forType: .string)
        item.setData(rtf, forType: .rtf)
        item.setData(html, forType: .html)
        board.clearContents()
        board.writeObjects([item])
        guard case .clip(let rich) = read() else { throw Failure.validation("read rich text") }
        try expect(rich == .text("abc", rtf: rtf, html: html), "rich text representations")
        try pc.recorder.restore(rich)
        try expect(board.data(forType: .rtf) == rtf && board.data(forType: .html) == html, "restore format")
        guard case .skip(.privateItem) = read() else { throw Failure.validation("self marker not honored") }
        try pc.recorder.restore(rich, plain: true)
        try expect(
            board.string(forType: .string) == "abc" && board.data(forType: .rtf) == nil
                && board.data(forType: .html) == nil, "strip formatting on request")
        for identifier in [
            "org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType",
            "org.nspasteboard.AutoGeneratedType",
        ] {
            let secret = NSPasteboardItem()
            secret.setString("do not retain", forType: .string)
            secret.setData(Data(), forType: .init(identifier))
            board.clearContents()
            board.writeObjects([secret])
            guard case .skip(.privateItem) = read() else {
                throw Failure.validation("private type " + identifier)
            }
            passed += 1
        }
        let origin = NSPasteboardItem()
        origin.setString("private material", forType: .string)
        origin.setString("com.apple.Passwords", forType: PasteboardBridge.origin)
        board.clearContents()
        board.writeObjects([origin])
        guard case .skip(.ignored) = read() else { throw Failure.validation("declared source") }
        passed += 1
        let png = ClipLogo.demoPNG()
        board.clearContents()
        board.setData(png, forType: .png)
        guard case .clip(let img) = read() else { throw Failure.validation("PNG") }
        try expect(img == .png(png, width: 800, height: 480), "PNG retained")
        try pc.recorder.restore(img)
        try expect(
            board.data(forType: .png) == png && board.data(forType: .tiff) != nil, "PNG with TIFF fallback")
        if let data = board.data(forType: .tiff) {
            board.clearContents()
            board.setData(data, forType: .tiff)
            guard case .clip(.png(_, 800, 480)) = read() else { throw Failure.validation("TIFF") }
            passed += 1
        }
        let dir = tmp.appendingPathComponent("课堂 资料", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("讲义 #1.txt")
        try Data("教学样本".utf8).write(to: file)
        print("Fixture URLs to private board")
        board.clearContents()
        board.writeObjects([file as NSURL, dir as NSURL])
        print("Read with capture bridge")
        guard case .clip(.files(let paths)) = read() else { throw Failure.validation("file read") }
        try expect(paths == [file.path, dir.path], "file group order and Unicode path")
        print("Recall URL objects to private board")
        try pc.recorder.restore(.files(paths))
        print("Read using separate peer")
        let task = Process()
        task.executableURL = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
        let other = NSPasteboard(
            name: NSPasteboard.Name("io.github.hjuntao234-sketch.superclip.fixture." + UUID().uuidString))
        defer { other.releaseGlobally() }
        try PasteboardBridge.write(.files(paths), to: other)
        task.arguments = ["--isolated-file-reader", other.name.rawValue, tmp.path]
        try task.run()
        try wait("peer finished") { !task.isRunning }
        try expect(task.terminationStatus == 0, "peer can read bytes from both file and folder links")
        print("Read using original writer process")
        let urls =
            board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
        try expect(urls?.map(\.path) == paths, "restore group of files on private pasteboard")
        print("Read ordinary path text")
        try pc.recorder.restore(.files(paths), plain: true)
        try expect(
            board.string(forType: .string) == paths.joined(separator: "\n"), "file group as plain paths")
        try FileManager.default.moveItem(at: file, to: dir.appendingPathComponent("renamed.txt"))
        let record = pc.library.record(.files(paths)).id!
        pc.library.append(record)
        pc.library.append(pc.library.record(img).id!)
        try expect(pc.joinedText() == nil, "refuse lossy mixed-type merge")
        put("keep existing")
        pc.takeNext()
        try expect(
            pc.library.cursor == 0 && board.string(forType: .string) == "keep existing" && pc.main.alert,
            "missing file never advances or clears board")
        pc.clearConfirmed(keepFavorites: false)
        put(String(repeating: "z", count: 1024 * 1024 + 1))
        guard case .skip(.tooLarge) = read() else { throw Failure.validation("text byte cap") }
        passed += 1
        board.clearContents()
        board.setData(ClipLogo.demoPNG(), forType: .png)
        pc.recorder.observe()
        try receive("图片后面的文字")
        try expect(
            pc.library.history.map(\.payload.kind) == [.text, .image],
            "async PNG and text retained in capture order")
    }
    func storage() throws {
        let folder = tmp.appendingPathComponent("history", isDirectory: true)
        let key = SymmetricKey(size: .bits256)
        let save = try Vault(folder: folder, key: key)
        pc.vaultOpener = { save }
        let sentinel = "SAMPLE-PRIVATE-TEST-2319"
        try receive(sentinel)
        let first = pc.library.history.first!
        pc.library.togglePin(first.id)
        pc.library.rename(first.id, "笔记备注")
        pc.library.append(first.id)
        pc.library.append(first.id)
        pc.library.advance()
        let original = pc.library.history
        try pc.enableWeek()
        try expect(
            pc.retention == .week && pc.library.cursor == 1 && pc.library.next?.payload == .plain(sentinel),
            "enable persistence without losing queue")
        let loaded = try save.load()
        try expect(
            loaded.map(\.payload) == original.map(\.payload) && loaded.first?.favorite == true
                && loaded.first?.label == "笔记备注", "encrypted history round-trip")
        try expect(loaded.count == 3, "all expected data persisted")
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        try expect(
            files.filter { $0.pathExtension == "payload" }.count == loaded.count, "separate encrypted blobs")
        for file in files {
            let data = try Data(contentsOf: file)
            try expect(
                data.range(of: Data(sentinel.utf8)) == nil && data.range(of: Data("笔记备注".utf8)) == nil,
                "no clear text in history or manifest")
            try expect(
                (try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int)
                    == 0o600, "private file permissions")
        }
        let independent = try Vault(folder: folder, key: key)
        try expect(try independent.load() == loaded, "new vault instance loads saved data")
        let wrong = try Vault(folder: folder, key: SymmetricKey(size: .bits256))
        var rejected = false
        do { _ = try wrong.load() } catch { rejected = true }
        try expect(rejected && (try independent.load()) == loaded, "incorrect key fails without overwriting")
        let future = Date().addingTimeInterval(8 * 86400)
        try expect(
            try independent.load(now: future).map(\.label) == ["笔记备注"],
            "7-day snapshots filter records before accessing images")
        pc.library.rename(pc.library.history[0].id, "课堂备课")
        pc.persist()
        pc.clearConfirmed(keepFavorites: true)
        try expect(
            try independent.load().map(\.label) == ["课堂备课"], "pending save cannot restore deleted records")
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        try expect(names.filter { $0.hasSuffix(".payload") }.count == 1, "removed files cleaned up")
        let unrelated = folder.appendingPathComponent("keep.txt")
        try Data("sample".utf8).write(to: unrelated)
        try pc.disableWeek()
        try expect(
            pc.retention == .session && pc.vault == nil && pc.library.history.count == 1,
            "session mode retains working history only")
        try expect(
            try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["keep.txt"],
            "purge encrypted copies only")
        pc.clearConfirmed(keepFavorites: false)
        let c = HistoryItem(.files(["/示例资料/图像.png", "/示例资料/函数.docx"]), source: source)
        let rich = HistoryItem(.text("复习", rtf: Data([0, 1, 4]), html: Data([6, 9, 2])), source: source)
        try save.flush([c, rich])
        try expect(try independent.load() == [c, rich], "file references and formatted payloads persist")
        try save.purge()
        try expect(try independent.load().isEmpty, "removed on next launch")
        let f = Vault.local
        do {
            _ = try f()
            throw Failure.validation("test may not access real keychain")
        } catch is ClipError { passed += 1 }
    }
    func guards() throws {
        try expect(
            !PastePolicy.allow("com.apple.Terminal", excluded: [], secure: false),
            "terminal auto-paste fallback")
        try expect(
            !PastePolicy.allow("com.apple.Passwords", excluded: [], secure: false), "password app bound")
        try expect(
            !PastePolicy.allow("org.example.a", excluded: ["org.example.a"], secure: false),
            "excluded application")
        try expect(!PastePolicy.allow("org.example.a", excluded: [], secure: true), "secure input")
        try expect(!PastePolicy.allow("", excluded: [], secure: false), "no unknown target")
        try expect(PastePolicy.allow("org.example.editor", excluded: [], secure: false), "normal editor")
        try expect(
            !PastePolicy.stable(pid: 2, front: 3, count: 4, current: 4, eligible: true),
            "switching target cancels")
        try expect(
            !PastePolicy.stable(pid: 2, front: 2, count: 4, current: 5, eligible: true),
            "changed clipboard cancels")
        try expect(
            !PastePolicy.stable(pid: 2, front: 2, count: 4, current: 4, eligible: false),
            "late denial cancels")
        try expect(
            PastePolicy.stable(pid: 2, front: 2, count: 4, current: 4, eligible: true),
            "unchanged focus and board")
        try expect(
            !pc.direct && pc.pasteGate.operation == nil, "no accessibility requests or post events in test")
    }
    func shortcuts() throws {
        pc.library = Examples.make()
        pc.switchShelf(.all)
        try expect(
            PastePolicy.textRole("AXTextField", subrole: "AXSearchField"), "allow regular controlled input")
        try expect(!PastePolicy.textRole("AXTextField", subrole: "AXSecureTextField"), "deny secure control")
        try expect(!PastePolicy.textRole("AXButton", subrole: ""), "ignore non-text targets")
        try expect(pc.handleKey(kVK_DownArrow) && pc.current?.title == "山间日落", "down arrow dispatch")
        try expect(pc.handleKey(kVK_UpArrow) && pc.rowIndex == 0, "up arrow dispatch")
        try expect(pc.handleKey(kVK_Tab) && pc.shelf == .text, "tab category")
        try expect(pc.handleKey(kVK_Tab, flags: [.shift]) && pc.shelf == .all, "shift tab category")
        try expect(
            pc.handleKey(kVK_ANSI_J, flags: [.command]) && pc.library.remaining == 4, "append shortcut")
        try expect(
            pc.handleKey(kVK_ANSI_J, flags: [.command], isRepeat: true) && pc.library.remaining == 4,
            "held shortcut cannot repeat insert")
        try expect(
            pc.handleKey(kVK_ANSI_D, flags: [.command]) && pc.current?.favorite == true, "favorite shortcut")
        try expect(
            pc.handleKey(kVK_ANSI_5, flags: [.command], characters: "5")
                && board.string(forType: .string)?.contains("log₂") == true, "quick copy by position")
        pc.query.stringValue = "不存在"
        pc.redraw()
        try expect(
            pc.handleKey(kVK_Escape) && pc.query.stringValue.isEmpty && !pc.rows.isEmpty,
            "escape clears filter first")
        pc.switchShelf(.files)
        try expect(
            pc.handleKey(kVK_Return, flags: [.shift])
                && board.string(forType: .string)?.contains("/示例资料/课堂练习.docx") == true,
            "shift return copies file paths")
        pc.switchShelf(.all)
        pc.move(-99)
        try expect(
            pc.handleKey(kVK_Return) && board.string(forType: .string)?.hasPrefix("从 1") == true,
            "return copies selected text")
        let before = board.changeCount
        try expect(
            !pc.handleKey(kVK_ANSI_V, flags: [.command]) && board.changeCount == before,
            "standard paste stays with user")
        try expect(pc.handleKey(kVK_ANSI_R, flags: [.command]) && !pc.isRecording, "pause shortcut")
        try expect(pc.handleKey(kVK_ANSI_R, flags: [.command]) && pc.isRecording, "resume shortcut")
        pc.clearConfirmed(keepFavorites: false)
    }
    func viewQuality() throws {
        pc.clearConfirmed(keepFavorites: false)
        pc.library = Examples.make()
        pc.switchShelf(.all)
        try shot("history")
        pc.query.stringValue = "对数"
        pc.selected = nil
        pc.redraw()
        try expect(pc.rows.count == 3 && pc.preview.body.string.contains("对数"), "filtered list and preview")
        let range = (pc.preview.body.string as NSString).range(of: "对数")
        try expect(
            pc.preview.body.textStorage?.attribute(.backgroundColor, at: range.location, effectiveRange: nil)
                != nil, "matching word highlighted")
        pc.resetQuery()
        pc.switchShelf(.queue)
        pc.primaryPressed()
        try expect(pc.library.cursor == 1, "real queue button restores named board")
        try shot("history-next")
        pc.clearConfirmed(keepFavorites: false)
        for i in 1...250 { pc.library.record(.plain("第 \(i) 份备课稿"), from: source) }
        pc.switchShelf(.all)
        try expect(pc.rows.count == 200 && pc.list.cache.count <= 10, "virtualized list")
        pc.move(199)
        try expect(
            pc.current?.title == "第 51 份备课稿" && pc.list.cache[199] != nil, "jump to oldest visible row")
        try shot("bottom")
        pc.move(-199)
        try expect(pc.current?.title == "第 250 份备课稿" && pc.list.cache[0] != nil, "jump to most recent")
        pc.favorite()
        pc.switchShelf(.pinned)
        try expect(pc.rows.count == 1 && pc.current?.title == "第 250 份备课稿", "star and select")
        pc.favorite()
        try expect(pc.rows.isEmpty && pc.preview.entry == nil, "remove from favorites")
        pc.clearConfirmed(keepFavorites: false)
        pc.library.record(.plain(String(repeating: "测试每行课堂笔记内容\n", count: 8200) + "数学课后小结"), from: source)
        pc.switchShelf(.all)
        try expect(pc.preview.large && pc.preview.body.string.count <= 16000, "bounded large preview")
        pc.query.stringValue = "数学课后小结"
        pc.redraw()
        try expect(
            pc.preview.body.string.hasSuffix("数学课后小结") && pc.preview.body.string.count <= 16000,
            "excerpt seeks to late match")
        try shot("long-hit")
        pc.copyCurrent()
        try expect(
            board.string(forType: .string)?.hasPrefix("测试每行课堂笔记内容") == true,
            "copy from excerpt includes original start")
        try expect(
            board.string(forType: .string)?.hasSuffix("数学课后小结") == true,
            "entire long string copied, not clipped preview")
        pc.clearConfirmed(keepFavorites: false)
        pc.recorder.resume(poll: true)
        put("定时轮询样本")
        try wait("isolated live timer") { self.pc.library.history.first?.title == "定时轮询样本" }
        pc.pauseRecord()
        try shot("paused")
    }
}
