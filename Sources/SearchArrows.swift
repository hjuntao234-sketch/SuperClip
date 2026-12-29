import AppKit
import ApplicationServices
import Carbon.HIToolbox

// A receiver is tied to a single paste and a particular focused control.
// It only checks identity, not the text in the control.
struct SearchTarget {
    let pid: pid_t
    let isCurrent: () -> Bool
    func permits(_ destination: pid_t) -> Bool {
        pid > 0 && (destination <= 0 || destination == pid) && isCurrent()
    }
}

// Pair each consumed keyDown with its own keyUp, even if Escape, a timeout
// or a focus change ends the session while that key is still held.
struct KeyReleases {
    enum Forward: Equatable { case none, downOnly, tap }
    private var swallowed = Set<Int>()
    private var quietUntilRelease = Set<Int>()
    var pending: Bool { !swallowed.isEmpty }
    mutating func clear() {
        swallowed.removeAll()
        quietUntilRelease.removeAll()
    }
    mutating func keyUp(_ code: Int) -> Bool {
        quietUntilRelease.remove(code)
        return swallowed.remove(code) != nil
    }
    func consumesRepeat(_ code: Int, active: Bool) -> Bool {
        guard swallowed.contains(code) else { return false }
        if !active || quietUntilRelease.contains(code) { return true }
        return code != kVK_UpArrow && code != kVK_DownArrow
    }
    mutating func apply(_ decision: ShortcutFlow.Decision, key: Int, deliver: Bool = true) -> Forward {
        var forward: Forward = .none
        if decision.up == .release && deliver {
            // If Up is still held, let its real release through later.
            forward = keyUp(kVK_UpArrow) ? .downOnly : .tap
        }
        if decision.swallow && key >= 0 { swallowed.insert(key) }
        if decision.up == .consume {
            for code in [kVK_UpArrow, kVK_DownArrow] where swallowed.contains(code) {
                quietUntilRelease.insert(code)
            }
        }
        return forward
    }
}

// In memory for at most the brief gesture window. No characters or event
// objects from other keys are buffered. The only event we can return is Up.
struct DeferredSearchUp {
    let target: SearchTarget
    let flags: CGEventFlags
    #if !CLIP_TEST
        func send(_ mode: KeyReleases.Forward, through proxy: CGEventTapProxy?) {
            guard mode != .none,
                let source = CGEventSource(stateID: .privateState),
                let down = CGEvent(
                    keyboardEventSource: source, virtualKey: CGKeyCode(kVK_UpArrow), keyDown: true),
                let up = CGEvent(
                    keyboardEventSource: source, virtualKey: CGKeyCode(kVK_UpArrow), keyDown: false)
            else { return }
            for event in (mode == .tap ? [down, up] : [down]) {
                event.flags = flags
                event.setIntegerValueField(.eventSourceUserData, value: InlineAXEditor.marker)
                if let proxy {
                    // Preserve ordering if a different key arrived before the timeout.
                    event.tapPostEvent(proxy)
                } else {
                    // A timer has no valid tap proxy. Never post to the whole session.
                    event.postToPid(target.pid)
                }
            }
        }
    #endif
}
