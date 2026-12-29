import AppKit
import ApplicationServices
import Carbon.HIToolbox

final class KeyBindings {
    enum Purpose: UInt32 {
        case panel = 1
        case next = 2
    }
    struct Key { let key: UInt32, mask: UInt32, label: String }
    static let options: [Key] = [
        .init(key: UInt32(kVK_ANSI_V), mask: UInt32(controlKey | optionKey), label: "⌃⌥V"),
        .init(key: UInt32(kVK_ANSI_V), mask: UInt32(shiftKey | cmdKey), label: "⇧⌘V"),
        .init(key: UInt32(kVK_ANSI_V), mask: UInt32(controlKey | shiftKey), label: "⌃⇧V"),
        .init(key: 0, mask: 0, label: "仅菜单栏"),
    ]
    var handler: EventHandlerRef?, panelRef: EventHotKeyRef?, nextRef: EventHotKeyRef?
    var panelIndex = 0
    var panelEnabled: Bool { panelIndex < 3 }
    var displayPanel: String { Self.options[panelIndex].label }
    var nextEnabled: Bool { nextRef != nil || simulation }
    var simulation = false
    var pressed: ((Purpose) -> Void)?
    private var down = Set<UInt32>()
    func install(_ fire: @escaping (Purpose) -> Void) {
        pressed = fire
        var events = [UInt32(kEventHotKeyPressed), UInt32(kEventHotKeyReleased)].map {
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: $0)
        }
        let result = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, ctx in
                guard let event, let ctx else { return OSStatus(eventNotHandledErr) }
                var key = EventHotKeyID()
                let result = GetEventParameter(
                    event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                    MemoryLayout<EventHotKeyID>.size, nil, &key)
                guard result == noErr, key.signature == 0x5343_4C50, let purpose = Purpose(rawValue: key.id)
                else { return OSStatus(eventNotHandledErr) }
                let host = Unmanaged<KeyBindings>.fromOpaque(ctx).takeUnretainedValue()
                if GetEventKind(event) == UInt32(kEventHotKeyReleased) {
                    host.down.remove(key.id)
                    return noErr
                }
                guard host.down.insert(key.id).inserted else { return noErr }
                host.pressed?(purpose)
                return noErr
            }, events.count, &events, Unmanaged.passUnretained(self).toOpaque(), &handler)
        if result != noErr { panelIndex = 3 }
    }
    @discardableResult func select(_ index: Int) -> Bool {
        guard Self.options.indices.contains(index) else { return false }
        if index == panelIndex && panelRef != nil { return true }
        let option = Self.options[index]
        var ref: EventHotKeyRef?
        if option.key != 0 && !simulation {
            guard handler != nil else { return false }
            let key = EventHotKeyID(signature: 0x5343_4C50, id: Purpose.panel.rawValue)
            guard
                RegisterEventHotKey(option.key, option.mask, key, GetApplicationEventTarget(), 0, &ref)
                    == noErr
            else { return false }
        }
        if let panelRef { UnregisterEventHotKey(panelRef) }
        down.remove(Purpose.panel.rawValue)
        panelIndex = index
        panelRef = ref
        return true
    }
    func setQueue(_ enabled: Bool) {
        if !enabled {
            if let nextRef { UnregisterEventHotKey(nextRef) }
            nextRef = nil
            down.remove(Purpose.next.rawValue)
        } else if nextRef == nil && !simulation && handler != nil {
            let key = EventHotKeyID(signature: 0x5343_4C50, id: Purpose.next.rawValue)
            var ref: EventHotKeyRef?
            if RegisterEventHotKey(
                UInt32(kVK_ANSI_N), UInt32(controlKey | optionKey), key, GetApplicationEventTarget(), 0, &ref)
                == noErr
            {
                nextRef = ref
            }
        }
    }
    func clear() {
        setQueue(false)
        if let panelRef { UnregisterEventHotKey(panelRef) }
        if let handler { RemoveEventHandler(handler) }
        panelRef = nil
        handler = nil
    }
}

enum PastePolicy {
    static let blocked = [
        "com.apple.terminal", "com.googlecode.iterm2", "dev.warp.warp-stable", "com.mitchellh.ghostty",
        "org.alacritty", "net.kovidgoyal.kitty", "com.github.wez.wezterm", "com.apple.loginwindow",
        "com.apple.systempreferences", "com.apple.securityagent",
    ]
    static func allow(_ bundle: String, excluded: Set<String>, secure: Bool) -> Bool {
        let key = bundle.lowercased()
        return !secure && !key.isEmpty && !blocked.contains(key)
            && !PrivateFilter.disallow(key, excluded: excluded)
    }
    static func textRole(_ role: String, subrole: String) -> Bool {
        ["AXTextArea", "AXTextField", "AXComboBox", "AXSearchField", "AXTextView", "AXEditableText"].contains(
            role) && !subrole.lowercased().contains("secure")
    }
    static func stable(pid: pid_t, front: pid_t?, count: Int, current: Int, eligible: Bool) -> Bool {
        pid > 0 && pid == front && count == current && eligible
    }
}

// Check only identity and control type. Never read the target's text or selection.
struct PasteTarget {
    let app: NSRunningApplication
    let field: AXUIElement
    #if !CLIP_TEST
        static func snapshot(excluded: Set<String>) -> PasteTarget? {
            guard let app = NSWorkspace.shared.frontmostApplication,
                app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
                let name = app.bundleIdentifier,
                PastePolicy.allow(name, excluded: excluded, secure: IsSecureEventInputEnabled()),
                CGPreflightPostEventAccess(), AXIsProcessTrusted(), let focus = control(app.processIdentifier)
            else { return nil }
            return PasteTarget(app: app, field: focus)
        }
        static func control(_ pid: pid_t) -> AXUIElement? {
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, 0.08)
            var raw: CFTypeRef?
            guard
                AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &raw)
                    == .success,
                let raw, CFGetTypeID(raw) == AXUIElementGetTypeID()
            else { return nil }
            let element = raw as! AXUIElement
            AXUIElementSetMessagingTimeout(element, 0.08)
            var role: CFTypeRef?
            var subrole: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &role) == .success,
                let name = role as? String
            else { return nil }
            let result = AXUIElementCopyAttributeValue(element, kAXSubroleAttribute as CFString, &subrole)
            guard result == .success || result == .attributeUnsupported || result == .noValue else {
                return nil
            }
            guard PastePolicy.textRole(name, subrole: subrole as? String ?? "") else { return nil }
            return element
        }
        func sameField() -> Bool {
            guard let current = Self.control(app.processIdentifier) else { return false }
            return CFEqual(field, current)
        }
    #endif
}
final class PasteGate {
    var operation: DispatchWorkItem?
    var busy: Bool { operation != nil }
    func cancel() {
        operation?.cancel()
        operation = nil
    }
    #if !CLIP_TEST
        func request(
            _ target: PasteTarget, boardCount: Int, isReady: @escaping () -> Bool,
            change: @escaping () -> Int, done: @escaping (Bool) -> Void
        ) {
            cancel()
            let application = target.app
            let pid = application.processIdentifier
            let mouse = NSEvent.mouseLocation
            let deadline = ProcessInfo.processInfo.systemUptime + 0.95
            func check() {
                operation = nil
                guard ProcessInfo.processInfo.systemUptime <= deadline,
                    !application.isTerminated,
                    NSEvent.mouseLocation == mouse, NSEvent.pressedMouseButtons == 0,
                    PastePolicy.stable(
                        pid: pid, front: NSWorkspace.shared.frontmostApplication?.processIdentifier,
                        count: boardCount, current: change(), eligible: isReady()),
                    !IsSecureEventInputEnabled(), CGPreflightPostEventAccess()
                else {
                    done(false)
                    return
                }
                if !NSEvent.modifierFlags.intersection([.control, .option, .shift, .command, .function])
                    .isEmpty
                {
                    schedule()
                    return
                }
                guard target.sameField(), NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
                    change() == boardCount, NSEvent.mouseLocation == mouse, !IsSecureEventInputEnabled(),
                    let source = CGEventSource(stateID: .privateState),
                    let down = CGEvent(
                        keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true),
                    let up = CGEvent(
                        keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: false)
                else {
                    done(false)
                    return
                }
                down.flags = .maskCommand
                up.flags = .maskCommand
                down.setIntegerValueField(.eventSourceUserData, value: InlineAXEditor.marker)
                up.setIntegerValueField(.eventSourceUserData, value: InlineAXEditor.marker)
                down.postToPid(pid)
                up.postToPid(pid)
                done(true)
            }
            func schedule() {
                let work = DispatchWorkItem { check() }
                operation = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.045, execute: work)
            }
            schedule()
        }
    #endif
}
final class NoteView: FlatView {
    var info = ""
    var warning = false
    override func draw(_ dirtyRect: NSRect) {
        bounds.fill(.paper, r: 14)
        bounds.line(.rim, r: 14)
        glyph(
            warning ? "exclamationmark.circle.fill" : "checkmark.circle.fill", CGPoint(x: 25, y: bounds.midY),
            18, warning ? .alert : .good)
        label(info, 43, bounds.midY, bounds.width - 55, 13.5, .ink, .medium)
    }
}
final class NotifyPanel {
    var window: NSPanel?
    var pending: DispatchWorkItem?
    let view = NoteView()
    func show(_ text: String, warning: Bool = false) {
        #if !CLIP_TEST
            let screen =
                NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main
            guard let area = screen?.visibleFrame else { return }
            let size = NSSize(
                width: min(max(190, measure(text, 13.5, .medium) + 65), area.width - 32), height: 44)
            let frame = NSRect(
                x: round(area.midX - size.width / 2), y: area.minY + 44, width: size.width,
                height: size.height)
            if window == nil {
                let p = NSPanel(
                    contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
                    defer: false)
                p.ignoresMouseEvents = true
                p.hidesOnDeactivate = false
                p.hasShadow = true
                p.backgroundColor = .clear
                p.isOpaque = false
                p.level = .statusBar
                p.isReleasedWhenClosed = false
                p.isRestorable = false
                p.collectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary, .canJoinAllSpaces]
                p.contentView = view
                window = p
            }
            view.info = text
            view.warning = warning
            view.needsDisplay = true
            window?.setFrame(frame, display: true)
            window?.orderFrontRegardless()
            pending?.cancel()
            let job = DispatchWorkItem { [weak self] in self?.close() }
            pending = job
            DispatchQueue.main.asyncAfter(deadline: .now() + (warning ? 3.6 : 1.7), execute: job)
        #endif
    }
    func close() {
        pending?.cancel()
        pending = nil
        window?.orderOut(nil)
    }
}

extension ClipApp {
    func bindPanelShortcut() {
        let index = prefs.integer(forKey: "hotkey")
        if !hotkeys.select(index) { hotkeys.select(3) }
        welcome.shortcut = hotkeys.displayPanel
        main.keyhint = hotkeys.displayPanel
        refreshTray()
    }
    func hotkey(_ which: KeyBindings.Purpose) {
        guard Date().timeIntervalSince(lastKey) > 0.15, blocking == 0, NSApp.modalWindow == nil,
            !pasteGate.busy
        else { return }
        lastKey = Date()
        switch which {
        case .panel: togglePanel()
        case .next:
            guard started && (library.remaining > 0 || library.batch) else { return }
            takeNext(fromShortcut: true)
        }
    }
    func keyPressed(_ e: NSEvent) -> Bool {
        if quick.onPractice { return quick.handlePractice(e) }
        guard panel.isKeyWindow, NSApp.modalWindow == nil, blocking == 0,
            e.window == nil || e.window === panel
        else { return false }
        if (panel.firstResponder as? NSTextView)?.hasMarkedText() == true { return false }
        return handleKey(
            Int(e.keyCode), flags: e.modifierFlags.intersection([.command, .option, .control, .shift]),
            characters: e.charactersIgnoringModifiers ?? "", isRepeat: e.isARepeat)
    }
    func handleKey(
        _ key: Int, flags: NSEvent.ModifierFlags = [], characters: String = "", isRepeat: Bool = false
    ) -> Bool {
        if key == kVK_Escape && flags.isEmpty {
            if !showingWelcome && !query.stringValue.isEmpty {
                resetQuery()
            } else if demo {
                exitDemo()
            } else {
                hide()
            }
            return true
        }
        if flags == [.command] && key == kVK_ANSI_W {
            hide()
            return true
        }
        guard !showingWelcome else { return false }
        if flags == [.command] {
            if let d = Int(characters), (1...9).contains(d), d <= rows.count {
                if !isRepeat {
                    pick(rows[d - 1].id)
                    if shelf != .queue { copyCurrent() }
                }
                return true
            }
            switch key {
            case kVK_ANSI_F:
                panel.makeFirstResponder(query)
                query.selectText(nil)
            case kVK_ANSI_J: if !isRepeat { enqueue() }
            case kVK_ANSI_D: if !isRepeat { favorite() }
            case kVK_ANSI_R: if !isRepeat && !demo { toggleRecord() }
            case kVK_Delete:
                if !query.stringValue.isEmpty && panel.firstResponder === query.currentEditor() {
                    return false
                }
                if !isRepeat { deleteCurrent() }
            case kVK_ANSI_Comma: settings(sender: gear)
            default: return false
            }
            return true
        }
        guard flags.isEmpty || flags == [.shift] else { return false }
        switch key {
        case kVK_UpArrow, kVK_DownArrow:
            if !flags.isEmpty { return false }
            move(key == kVK_UpArrow ? -1 : 1)
        case kVK_Tab:
            let all = Shelf.allCases
            if let i = all.firstIndex(of: shelf) {
                switchShelf(all[(i + (flags.isEmpty ? 1 : -1) + all.count) % all.count])
            }
        case kVK_Return, kVK_ANSI_KeypadEnter:
            guard !isRepeat else { return true }
            if !flags.isEmpty { copyCurrent(plain: true) } else if !primary.isDisabled { primaryPressed() }
        default: return false
        }
        return true
    }
}
