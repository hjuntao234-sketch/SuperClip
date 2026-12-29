import Foundation

// This feature only works with strings. All offsets are measured in UTF-16,
// just like AXSelectedTextRange, NSString and AppKit's text system.
struct PastePoint: Equatable {
    let selection: NSRange
    let count: Int?
    var evidence: PositionEvidence = .range
    var sane: Bool {
        let r = selection
        guard r.location >= 0, r.length >= 0, r.location < 1_000_000_000, r.length < 1_000_000_000 else {
            return false
        }
        if let count { return count >= NSMaxRange(r) && count < 1_000_000_000 }
        return true
    }
}

struct PasteMark: Equatable {
    let span: NSRange
    let after: PastePoint
    let original: String
    static func normalized(_ s: String) -> String {
        if !s.utf8.contains(13) { return s }
        return s.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    }
    static func matches(_ a: String, _ b: String) -> Bool {
        if a.utf16.elementsEqual(b.utf16) { return true }
        return normalized(a).utf16.elementsEqual(normalized(b).utf16)
    }
    static func locate(before: PastePoint, after: PastePoint, paste: String, segment: (NSRange) -> String?)
        -> Self?
    {
        guard before.sane, after.sane, before.evidence == .range, after.evidence == .range, !paste.isEmpty,
            after.selection.length == 0
        else { return nil }
        let start = before.selection.location
        let n = after.selection.location - start
        guard n > 0, n == paste.utf16.count || n == normalized(paste).utf16.count else { return nil }
        if let old = before.count {
            guard after.count == old - before.selection.length + n else { return nil }
        }
        let span = NSRange(location: start, length: n)
        guard let exact = segment(span), exact.utf16.count == n, matches(exact, paste) else { return nil }
        return PasteMark(span: span, after: after, original: exact)
    }
    func unchanged(_ point: PastePoint?, selected: Bool, segment: (NSRange) -> String?) -> Bool {
        guard let point, point.sane, point.count == after.count,
            point.selection == (selected ? span : after.selection),
            let text = segment(span)
        else { return false }
        return original.utf16.elementsEqual(text.utf16)
    }
    func hasReplacement(_ replacement: String, at point: PastePoint?, segment: (NSRange) -> String?) -> Bool {
        guard let point else { return false }
        return Self.locate(
            before: PastePoint(selection: span, count: after.count), after: point, paste: replacement,
            segment: segment) != nil
    }
}

struct PasteOption: Equatable {
    let id: UUID
    let text: String
    let firstLine: String
    let source: String
    let favorite: Bool
    let when: String
    static func headline(_ text: String) -> String {
        // Avoid splitting an entire long document just to display its first line.
        let line = text.drop(while: { $0.isWhitespace }).prefix(161).prefix(while: { !$0.isNewline })
        let part = String(line).trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "\t", with: " ")
        if part.isEmpty { return "（空行）" }
        return part.count > 160 ? String(part.prefix(159)) + "…" : part
    }
    static func options(history: [HistoryItem], except original: String) -> [PasteOption] {
        var seen: Set<String> = [PasteMark.normalized(original)]
        var result = [PasteOption]()
        for entry in history {
            guard case .text(let s, _, _) = entry.payload, !s.isEmpty,
                seen.insert(PasteMark.normalized(s)).inserted
            else { continue }
            result.append(
                PasteOption(
                    id: entry.id, text: s, firstLine: headline(s), source: entry.source.name,
                    favorite: entry.favorite, when: entry.when()))
        }
        return result
    }
}

struct PasteChoices {
    let items: [PasteOption]
    private(set) var index = 0
    private(set) var top = 0
    let size: Int
    init(_ items: [PasteOption], size: Int = 6) {
        self.items = items
        self.size = max(1, size)
    }
    var current: PasteOption? { items.indices.contains(index) ? items[index] : nil }
    var visible: Range<Int> { top..<min(items.count, top + size) }
    mutating func move(_ delta: Int) {
        guard !items.isEmpty else { return }
        index = min(items.count - 1, max(0, index + delta))
        top = max(0, min(index, max(top, index - size + 1)))
    }
}

enum InlineStroke: Equatable {
    case paste, down, up, confirm, cancel, other
}
enum InlineSignal: Equatable {
    case prepare(Int)
    case show(Int)
    case move(Int, Int)
    case use(Int)
    case dismiss(Int)
}
struct ShortcutFlow {
    static let delay: Double = 5
    static let pairDelay: Double = 0.4
    enum Phase: Equatable { case none, armed, choosing, applying }
    enum UpAction: Equatable {
        case none
        case hold(until: Double)
        case release, consume
    }
    struct Decision {
        let swallow: Bool
        let signals: [InlineSignal]
        let up: UpAction
    }
    private(set) var phase: Phase = .none
    private(set) var token = 0
    private(set) var expires: Double = 0
    private(set) var field: PasteField = .unresolved
    private(set) var upDeadline: Double?
    var active: Bool { phase != .none }
    mutating func reset() {
        phase = .none
        expires = 0
        field = .unresolved
        upDeadline = nil
    }
    @discardableResult mutating func resolve(_ value: PasteField, for id: Int) -> Bool {
        guard token == id, phase == .armed, field == .unresolved, value != .unresolved else { return false }
        field = value
        return true
    }

    // A search field owns Down and Return until it receives the deliberate
    // Up-then-Down gesture. A pending Up is never leaked on a successful pair.
    mutating func route(
        _ stroke: InlineStroke, now: Double, held: Bool = false,
        field target: PasteField = .ordinary
    ) -> Decision {
        var signals = [InlineSignal]()
        var up: UpAction = .none
        if let limit = upDeadline {
            upDeadline = nil
            if now <= limit && stroke == .down && !held {
                phase = .choosing
                return Decision(swallow: true, signals: [.show(token)], up: .consume)
            }
            // Timeout, repeat or a different key. Return Up before that key.
            up = .release
            signals.append(.dismiss(token))
            reset()
        }
        if phase == .armed && now > expires {
            signals.append(.dismiss(token))
            reset()
        }
        if stroke == .paste {
            if active {
                signals.append(.dismiss(token))
                reset()
            }
            if !held {
                token &+= 1
                field = target
                phase = .armed
                expires = now + Self.delay
                signals.append(.prepare(token))
            }
            return Decision(swallow: false, signals: signals, up: up)
        }
        var swallow = true
        switch (phase, stroke) {
        case (.armed, .up) where field == .search && !held:
            let limit = min(expires, now + Self.pairDelay)
            upDeadline = limit
            up = .hold(until: limit)
        case (.armed, .down) where field == .ordinary && !held:
            phase = .choosing
            signals.append(.show(token))
        case (.choosing, .up), (.choosing, .down):
            signals.append(.move(token, stroke == .up ? -1 : 1))
        case (.choosing, .confirm) where !held:
            phase = .applying
            signals.append(.use(token))
        case (.choosing, .cancel), (.applying, .cancel):
            signals.append(.dismiss(token))
            reset()
        case (.applying, .confirm), (.choosing, .confirm):
            break
        default:
            if active {
                signals.append(.dismiss(token))
                reset()
            }
            swallow = false
        }
        return Decision(swallow: swallow, signals: signals, up: up)
    }
}
// Small editor interface shared by the real AX bridge, isolated test views and the built-in practice page.
// It intentionally has no method that gets or sets a document's entire value.
protocol InlineEditor: AnyObject {
    func point() -> PastePoint?
    func part(_ range: NSRange) -> String?
    func select(_ range: NSRange) -> Bool
    func insert(_ replacement: String) -> Bool
    func anchorRect(_ range: NSRange) -> CGRect?
}

enum SwapResult: Equatable {
    case complete, changed, unselectable, boardFailed, manual
}
enum TextSwap {
    static func check(_ editor: InlineEditor, _ mark: PasteMark, selected: Bool = false) -> Bool {
        mark.unchanged(editor.point(), selected: selected, segment: editor.part)
    }
    @discardableResult static func perform(
        mark: PasteMark, using editor: InlineEditor, choice: String,
        stillCurrent: () -> Bool, makeDefault: (String) -> Bool, newDefaultIsIntact: () -> Bool
    ) -> SwapResult {
        guard !choice.isEmpty, stillCurrent(), check(editor, mark) else { return .changed }
        // Only range selection is allowed, never backspace, Cmd-Z, or rewriting the document.
        guard editor.select(mark.span) else { return .unselectable }
        func restoreCaret() {
            if check(editor, mark, selected: true) { _ = editor.select(mark.after.selection) }
        }
        guard stillCurrent(), check(editor, mark, selected: true) else {
            restoreCaret()
            return .changed
        }
        guard makeDefault(choice) else {
            restoreCaret()
            return .boardFailed
        }
        guard newDefaultIsIntact(), check(editor, mark, selected: true), newDefaultIsIntact() else {
            restoreCaret()
            return .manual
        }
        guard editor.insert(choice) else {
            restoreCaret()
            return .manual
        }
        return .complete
    }
}
