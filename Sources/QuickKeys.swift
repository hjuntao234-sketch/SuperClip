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
    private var releases = KeyReleases()
    private var receiver: SearchTarget?
    private var deferred: DeferredSearchUp?
    // Call only inside sync; keep deferred input tied to this session.
    private func reset() {
        flow.reset()
        receiver = nil
        deferred = nil
        epoch &+= 1
    }
    @discardableResult func resolve(_ id: Int, field: PasteField, receiver target: SearchTarget? = nil)
        -> Bool
    {
        sync {
            guard eligible, field != .search || target != nil, flow.resolve(field, for: id) else {
                return false
            }
            receiver = field == .search ? target : nil
            epoch &+= 1
            return true
        }
    }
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
            if !allowed || exclusions != excluded { reset() }
            eligible = allowed
            exclusions = excluded
        }
    }
    func matches(_ id: Int) -> Bool { sync { flow.active && flow.token == id && eligible } }
    func isWaiting(_ id: Int) -> Bool { sync { flow.token == id && flow.phase == .armed } }
    func forget(_ id: Int? = nil) {
        sync { if id == nil || flow.token == id { reset() } }
    }
    func stop() {
        let snapshot: (CFMachPort?, CFRunLoop?, CFRunLoopSource?) = sync {
            let snapshot = (port, workerLoop, source)
            eligible = false
            port = nil
            workerLoop = nil
            source = nil
            reset()
            releases.clear()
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
            let wanted: [CGEventType] = [
                .keyDown, .keyUp, .flagsChanged, .leftMouseDown, .rightMouseDown, .otherMouseDown,
            ]
            let mask = wanted.reduce(CGEventMask(0)) { $0 | CGEventMask(1) << $1.rawValue }
            let context = Unmanaged.passUnretained(self).toOpaque()
            guard
                let p = CGEvent.tapCreate(
                    tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                    eventsOfInterest: mask,
                    callback: { proxy, kind, event, ref in
                        guard let ref else { return Unmanaged.passUnretained(event) }
                        let instance = Unmanaged<InlineKeys>.fromOpaque(ref).takeUnretainedValue()
                        let consume = autoreleasepool { instance.handle(proxy, kind, event) }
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
            let decision = flow.route(action, now: now, field: anchor?.field ?? .ordinary)
            for signal in decision.signals { received?(signal, anchor) }
            return decision.swallow
        }
    #endif
    #if CLIP_TEST
        // Exercise the production routing/timer path with in-process arrow events.
        // No event tap is installed and the only sink is a test-owned closure.
        var testCapture: PasteCapture?
        var testCanPost = true
        var testForward: ((KeyReleases.Forward) -> Void)?
        func testEvent(_ event: CGEvent) -> Bool { handle(nil, event.type, event) }
    #endif
    private func forwardUp(
        _ pending: DeferredSearchUp?, _ mode: KeyReleases.Forward, through proxy: CGEventTapProxy?
    ) {
        guard let pending, mode != .none else { return }
        #if CLIP_TEST
            _ = pending
            testForward?(mode)
        #else
            pending.send(mode, through: proxy)
        #endif
    }
    // This timer runs on the same thread as the event tap, so a release cannot
    // overtake the keyDown forwarded on timeout. A stale timer is a no-op.
    private func scheduleUp(_ id: Int, until deadline: Double) {
        let delay = max(0, deadline - ProcessInfo.processInfo.systemUptime)
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            self?.flushUp(id, deadline: deadline)
        }
        RunLoop.current.add(timer, forMode: .common)
    }
    private func flushUp(_ id: Int, deadline: Double) {
        let snapshot = sync { () -> DeferredSearchUp? in
            guard flow.token == id, flow.upDeadline == deadline else { return nil }
            return deferred
        }
        guard let snapshot else { return }
        let allowed = snapshot.target.permits(0)
        let result = sync { () -> KeyReleases.Forward? in
            guard eligible, flow.token == id, flow.upDeadline == deadline, deferred != nil else { return nil }
            let decision = flow.route(.other, now: deadline.nextUp)
            let value = releases.apply(decision, key: -1, deliver: allowed)
            deferred = nil
            receiver = nil
            return value
        }
        guard let result else { return }
        forwardUp(snapshot, result, through: nil)
        DispatchQueue.main.async { [weak self] in self?.received?(.dismiss(id), nil) }
    }
    private func handle(_ proxy: CGEventTapProxy?, _ kind: CGEventType, _ event: CGEvent) -> Bool {
        if kind == .tapDisabledByTimeout || kind == .tapDisabledByUserInput {
            let old = sync { () -> CFMachPort? in
                reset()
                releases.clear()
                return port
            }
            if let old, kind == .tapDisabledByTimeout { CGEvent.tapEnable(tap: old, enable: true) }
            DispatchQueue.main.async { [weak self] in self?.interrupted?() }
            return false
        }
        #if !CLIP_TEST
            if event.getIntegerValueField(.eventSourceUserData) == InlineAXEditor.marker { return false }
        #endif
        let keyDown = kind == .keyDown
        if kind == .keyUp {
            return sync {
                guard releases.pending else { return false }
                return releases.keyUp(Int(event.getIntegerValueField(.keyboardEventKeycode)))
            }
        }
        let flags = event.flags
        let command = flags.contains(.maskCommand)
        let modified = !flags.intersection([.maskAlternate, .maskControl, .maskShift]).isEmpty
        let state = sync {
            (
                eligible: eligible, active: flow.active, epoch: epoch, excluded: exclusions,
                held: releases.pending, prefix: deferred, search: receiver,
                armed: flow.phase == .armed, field: flow.field
            )
        }
        // Ignore modifier changes (especially releasing Command after paste),
        // except when they interrupt an in-progress search gesture.
        if kind == .flagsChanged && (state.prefix == nil || (!command && !modified)) { return false }
        if !state.eligible || (!state.active && !state.held && (!keyDown || !command || modified)) {
            return false
        }
        let key = keyDown ? Int(event.getIntegerValueField(.keyboardEventKeycode)) : -1
        let held = keyDown && event.getIntegerValueField(.keyboardEventAutorepeat) != 0
        if held && state.held && sync({ releases.consumesRepeat(key, active: state.active) }) { return true }
        let pressedAt = ProcessInfo.processInfo.systemUptime
        let stroke: InlineStroke =
            keyDown ? InlineKey.classify(key, command: command, modified: modified) : .other
        let isFirstUp = state.armed && state.prefix == nil && state.field == .search && stroke == .up && !held
        let destination = pid_t(exactly: event.getIntegerValueField(.eventTargetUnixProcessID)) ?? 0
        let canForward = state.prefix?.target.permits(destination) ?? false
        #if CLIP_TEST
            let canBegin = isFirstUp && state.search?.permits(destination) == true && testCanPost
        #else
            let canBegin =
                isFirstUp && state.search?.permits(destination) == true && CGPreflightPostEventAccess()
        #endif
        var cap: PasteCapture?
        if stroke == .paste && !held {
            #if CLIP_TEST
                cap = testCapture
            #else
                cap = InlineAXEditor.capture(excluded: state.excluded, pid: destination)
            #endif
            if cap == nil {
                DispatchQueue.main.async { [weak self] in self?.unavailable?() }
            }
        }
        var schedule: (Int, Double)?
        var forward: KeyReleases.Forward = .none
        let decision = sync { () -> ShortcutFlow.Decision? in
            guard eligible, state.epoch == epoch else { return nil }
            var processed = stroke
            if (stroke == .paste && cap == nil) || (isFirstUp && !canBegin)
                || (state.prefix != nil && !canForward && stroke != .paste)
            {
                processed = .other
            }
            // Wait for the controller's privacy and candidate checks before
            // considering a search prefix. A very early arrow remains native.
            let initial: PasteField = cap?.field == .ordinary ? .ordinary : .unresolved
            let time = processed == .paste ? ProcessInfo.processInfo.systemUptime : pressedAt
            let action = flow.route(processed, now: time, held: held, field: initial)
            forward = releases.apply(action, key: key, deliver: canForward)
            switch action.up {
            case .hold(let deadline):
                if let target = state.search {
                    deferred = DeferredSearchUp(target: target, flags: flags)
                    schedule = (flow.token, deadline)
                }
            case .release, .consume: deferred = nil
            case .none: break
            }
            if flow.phase != .armed || processed == .paste { receiver = nil }
            return action
        }
        guard let decision else { return false }
        if let (id, deadline) = schedule { scheduleUp(id, until: deadline) }
        forwardUp(state.prefix, forward, through: proxy)
        if !decision.signals.isEmpty {
            let captured = cap
            DispatchQueue.main.async { [weak self] in
                for action in decision.signals { self?.received?(action, captured) }
            }
        }
        return decision.swallow
    }
}
