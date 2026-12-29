import AppKit
import ApplicationServices
import Carbon.HIToolbox

enum InlineKey {
    static func classify(_ key: Int, command: Bool, modified: Bool) -> InlineStroke {
        if modified { return .other }
        if command { return key == kVK_ANSI_V ? .paste : .other }
        switch key {
        case kVK_UpArrow: return .up
        case kVK_DownArrow: return .down
        case kVK_Return, kVK_ANSI_KeypadEnter: return .confirm
        case kVK_Escape: return .cancel
        default: return .other
        }
    }
}

final class InlineKeys {
    let lock = NSLock()
    private var flow = ShortcutFlow()
    private var swallowing = Set<Int>()
    private var exclusions = Set<String>()
    private var eligible = false
    private var epoch = 0
    private var port: CFMachPort?
    private var workerLoop: CFRunLoop?
    private var source: CFRunLoopSource?
    // Main-thread callbacks carry only an action and a paste anchor, never typed characters.
    var received: ((InlineSignal, PasteCapture?) -> Void)?
    var interrupted: (() -> Void)?
    var unavailable: (() -> Void)?
    private func sync<T>(_ block: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return block()
    }
    var running: Bool { sync { port != nil } }
    var enabledNow: Bool {
        sync {
            guard let port else { return false }
            return CGEvent.tapIsEnabled(tap: port)
        }
    }
    func configure(allowed: Bool, excluded: Set<String>) {
        sync {
            if !allowed || exclusions != excluded {
                flow.reset()
                epoch &+= 1
            }
            eligible = allowed
            exclusions = excluded
        }
    }
    func matches(_ id: Int) -> Bool { sync { flow.active && flow.token == id && eligible } }
    func isWaiting(_ id: Int) -> Bool { sync { flow.token == id && flow.phase == .armed } }
    func forget(_ id: Int? = nil) {
        sync {
            if id == nil || flow.token == id {
                flow.reset()
                epoch &+= 1
            }
        }
    }
    func stop() {
        let snapshot: (CFMachPort?, CFRunLoop?, CFRunLoopSource?) = sync {
            let snapshot = (port, workerLoop, source)
            eligible = false
            port = nil
            workerLoop = nil
            source = nil
            flow.reset()
            epoch &+= 1
            swallowing.removeAll()
            return snapshot
        }
        if let p = snapshot.0 {
            CGEvent.tapEnable(tap: p, enable: false)
            CFMachPortInvalidate(p)
        }
        if let s = snapshot.2 { CFRunLoopSourceInvalidate(s) }
        if let loop = snapshot.1 { CFRunLoopStop(loop) }
    }
    @discardableResult func start() -> Bool {
        #if CLIP_TEST
            return false
        #else
            if running { return true }
            guard AXIsProcessTrusted() else { return false }
            let wanted: [CGEventType] = [.keyDown, .keyUp, .leftMouseDown, .rightMouseDown, .otherMouseDown]
            let mask = wanted.reduce(CGEventMask(0)) { $0 | CGEventMask(1) << $1.rawValue }
            let context = Unmanaged.passUnretained(self).toOpaque()
            guard
                let p = CGEvent.tapCreate(
                    tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                    eventsOfInterest: mask,
                    callback: { _, kind, event, ref in
                        guard let ref else { return Unmanaged.passUnretained(event) }
                        let instance = Unmanaged<InlineKeys>.fromOpaque(ref).takeUnretainedValue()
                        let consume = autoreleasepool { instance.handle(kind, event) }
                        return consume ? nil : Unmanaged.passUnretained(event)
                    }, userInfo: context),
                let input = CFMachPortCreateRunLoopSource(nil, p, 0)
            else { return false }
            sync {
                port = p
                source = input
            }
            let thread = Thread { [self] in
                guard let loop = CFRunLoopGetCurrent() else { return }
                let ok = sync { () -> Bool in
                    guard port === p else { return false }
                    workerLoop = loop
                    return true
                }
                guard ok else { return }
                CFRunLoopAddSource(loop, input, .commonModes)
                CGEvent.tapEnable(tap: p, enable: true)
                if sync({ port === p }) { CFRunLoopRun() }
                CFRunLoopRemoveSource(loop, input, .commonModes)
            }
            thread.name = "SuperClip · paste shortcuts"
            thread.qualityOfService = .userInteractive
            thread.start()
            return true
        #endif
    }
    #if CLIP_TEST
        @discardableResult func example(
            _ action: InlineStroke, _ anchor: PasteCapture? = nil, now: Double = 1
        ) -> Bool {
            guard eligible else { return false }
            let decision = flow.route(action, now: now)
            for signal in decision.signals { received?(signal, anchor) }
            return decision.swallow
        }
    #endif
    #if !CLIP_TEST
        private func handle(_ kind: CGEventType, _ event: CGEvent) -> Bool {
            if kind == .tapDisabledByTimeout || kind == .tapDisabledByUserInput {
                let old = sync { () -> CFMachPort? in
                    flow.reset()
                    swallowing.removeAll()
                    epoch &+= 1
                    return port
                }
                if let old, kind == .tapDisabledByTimeout { CGEvent.tapEnable(tap: old, enable: true) }
                DispatchQueue.main.async { [weak self] in self?.interrupted?() }
                return false
            }
            if event.getIntegerValueField(.eventSourceUserData) == InlineAXEditor.marker { return false }
            let keyDown = kind == .keyDown
            if kind == .keyUp {
                return sync {
                    guard !swallowing.isEmpty else { return false }
                    return swallowing.remove(Int(event.getIntegerValueField(.keyboardEventKeycode))) != nil
                }
            }
            let flags = event.flags
            let command = flags.contains(.maskCommand)
            let modified = !flags.intersection([.maskAlternate, .maskControl, .maskShift]).isEmpty
            // Outside the short paste window ignore all non-Command input without inspecting its key code.
            let state = sync { (eligible, flow.active, epoch, exclusions, !swallowing.isEmpty) }
            if !state.0 || (!state.1 && !state.4 && (!keyDown || !command || modified)) { return false }
            let key = keyDown ? Int(event.getIntegerValueField(.keyboardEventKeycode)) : -1
            let held = keyDown && event.getIntegerValueField(.keyboardEventAutorepeat) != 0
            if held && state.4 && sync({ swallowing.contains(key) }) {
                if key != kVK_UpArrow && key != kVK_DownArrow { return true }
                if !state.1 { return true }
            }
            let kind: InlineStroke =
                keyDown ? InlineKey.classify(key, command: command, modified: modified) : .other
            var cap: PasteCapture?
            if kind == .paste && !held {
                let rawPid = event.getIntegerValueField(.eventTargetUnixProcessID)
                let pid = pid_t(exactly: rawPid) ?? 0
                cap = InlineAXEditor.capture(excluded: state.3, pid: pid)
                if cap == nil {
                    DispatchQueue.main.async { [weak self] in self?.unavailable?() }
                }
            }
            let decision = sync { () -> (Bool, [InlineSignal]) in
                guard eligible, state.2 == epoch else { return (false, []) }
                let processed = kind == .paste && cap == nil ? InlineStroke.other : kind
                let action = flow.route(processed, now: ProcessInfo.processInfo.systemUptime, held: held)
                if action.swallow && keyDown { swallowing.insert(key) }
                return (action.swallow, action.signals)
            }
            if !decision.1.isEmpty {
                let captured = cap
                DispatchQueue.main.async { [weak self] in
                    for action in decision.1 { self?.received?(action, captured) }
                }
            }
            return decision.0
        }
    #endif
}
