import Foundation

// A web editor may count its rich document and its plain text differently.
// A numeric span is only a candidate. An exact comparison is still required
// after selection, and before the clipboard or the text is changed.
protocol ComposerEditor: InlineEditor {
    var sameInput: Bool { get }
    func prepareMarkers(before: PastePoint, after: PastePoint, expected: String) -> Bool
    func markerValid(selected: Bool, expected: String) -> Bool
    func useMarkers() -> Bool
    func collapseMarkers()
    func selectedString() -> String?
}
enum ComposerText {
    static func canonical(_ text: String) -> String {
        PasteMark.normalized(text).replacingOccurrences(of: "\u{2028}", with: "\n").replacingOccurrences(
            of: "\u{2029}", with: "\n")
    }
    static func matches(_ a: String, _ b: String) -> Bool {
        if PasteMark.matches(a, b) { return true }
        return canonical(a).utf16.elementsEqual(canonical(b).utf16)
    }
    static func permittedLengths(_ text: String) -> Set<Int> {
        [text.utf16.count, canonical(text).utf16.count]
    }
    static func numericCandidate(before: PastePoint, after: PastePoint, text: String) -> NSRange? {
        // For a browser, document counts may include a placeholder or paragraph
        // separator. The two endpoints and the actual range text are authoritative.
        let a = before.selection
        let b = after.selection
        guard !text.isEmpty, b.length == 0, a.location >= 0, a.location < 1_000_000_000,
            b.location >= a.location, b.location < 1_000_000_000
        else { return nil }
        guard before.sane, after.sane, after.evidence == .range else { return nil }
        let lengths = permittedLengths(text)
        if before.evidence != .range {
            // A late caret is useful only when the field's independently reported
            // length grew by exactly the pasted amount. Never guess from suffix alone.
            guard let old = before.count, let new = after.count, new > old,
                lengths.contains(new - old), b.location >= new - old
            else { return nil }
            return NSRange(location: b.location - (new - old), length: new - old)
        }
        let n = b.location - a.location
        if n > 0 && lengths.contains(n) { return NSRange(location: a.location, length: n) }
        // The first edit in an empty contenteditable may emit a document length
        // before the updated caret. Treat it only as a candidate, not as proof.
        if a.location == 0, b.location == 0, before.count == a.length, let length = after.count,
            length > 0, lengths.contains(length)
        {
            return NSRange(location: 0, length: length)
        }
        return nil
    }
}

struct ComposerMatch {
    enum Kind: Equatable { case markers, exact, checkOnSelect, copyOnly }
    let kind: Kind
    let after: PastePoint
    let span: NSRange?
    let original: String
    let backupMarkers: Bool
    var copyOnly: Bool { kind == .copyOnly }
    static func find(_ target: ComposerEditor, before: PastePoint, after: PastePoint, text: String)
        -> ComposerMatch
    {
        let numeric = ComposerText.numericCandidate(before: before, after: after, text: text)
        let direct = numeric.flatMap(target.part)
        let verified = direct.map { ComposerText.matches($0, text) } ?? false
        let canAnchor = before.evidence != .missing || before.count == 0 || numeric != nil
        let markers = canAnchor && target.prepareMarkers(before: before, after: after, expected: text)
        let method: Kind
        if verified {
            method = .exact
        } else if markers {
            method = .markers
        } else if numeric != nil {
            // On Chromium the parameterized range can represent flattened DOM text.
            // Only an exact AXSelectedText result may confirm this tentative span.
            method = .checkOnSelect
        } else {
            method = .copyOnly
        }
        return ComposerMatch(
            kind: method, after: after, span: numeric, original: text, backupMarkers: markers)
    }
    func stationary(_ editor: ComposerEditor) -> Bool {
        guard editor.sameInput, let now = editor.point(), now.sameCursor(as: after) else { return false }
        if let count = after.count, let nowCount = now.count, count != nowCount { return false }
        if kind == .markers { return editor.markerValid(selected: false, expected: original) }
        if kind == .exact, let span {
            guard let part = editor.part(span) else { return false }
            return ComposerText.matches(part, original)
        }
        return true
    }
    func selected(_ editor: ComposerEditor, markers: Bool) -> Bool {
        guard editor.sameInput, let point = editor.point() else { return false }
        if let count = after.count, let now = point.count, count != now { return false }
        if markers {
            guard editor.markerValid(selected: true, expected: original) else { return false }
        } else {
            guard point.evidence == .range, let span, point.selection == span else { return false }
        }
        if let selected = editor.selectedString(), !selected.isEmpty {
            return ComposerText.matches(selected, original)
        }
        if markers { return true }
        guard kind == .exact, let span, let text = editor.part(span) else { return false }
        return ComposerText.matches(text, original)
    }
}

enum ComposerResult: Equatable {
    case applied, copied, changed, pasteFailed, boardFailed, selectionMismatch, selectionTimeout
}

// Renderer selection can lag its AX setter. Wait for a confirmed range instead
// of treating an immediate stale read as a failure. Never retry a paste event.
final class ComposerCommit {
    typealias Later = (TimeInterval, @escaping () -> Void) -> Void
    let editor: ComposerEditor
    let match: ComposerMatch
    let text: String
    let permitted: () -> Bool
    let writeDefault: (String) -> Bool
    let intact: () -> Bool
    let didFinish: (ComposerResult) -> Void
    let later: Later
    private var done = false
    private var markers = false
    private var triedMarkers = false
    private var tries = 0
    init(
        _ editor: ComposerEditor, match: ComposerMatch, text: String,
        permitted: @escaping () -> Bool, writeDefault: @escaping (String) -> Bool,
        intact: @escaping () -> Bool,
        later: @escaping Later = { delay, job in
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: job)
        },
        didFinish: @escaping (ComposerResult) -> Void
    ) {
        self.editor = editor
        self.match = match
        self.text = text
        self.permitted = permitted
        self.writeDefault = writeDefault
        self.intact = intact
        self.later = later
        self.didFinish = didFinish
    }
    func finish(_ r: ComposerResult) {
        guard !done else { return }
        done = true
        didFinish(r)
    }
    func start() {
        guard !done, permitted(), !text.isEmpty, match.stationary(editor) else {
            finish(.changed)
            return
        }
        if match.copyOnly {
            copyOnly()
            return
        }
        if match.kind == .markers {
            tryMarkers()
            return
        }
        guard let span = match.span, editor.select(span) else {
            tryMarkers()
            return
        }
        verify()
    }
    private func copyOnly() {
        guard permitted(), match.stationary(editor) else {
            finish(.changed)
            return
        }
        finish(writeDefault(text) ? .copied : .boardFailed)
    }
    private func tryMarkers() {
        guard permitted(), match.stationary(editor) else {
            finish(.changed)
            return
        }
        if !triedMarkers && match.backupMarkers
            && editor.markerValid(selected: false, expected: match.original)
        {
            triedMarkers = true
            if editor.useMarkers() {
                markers = true
                tries = 0
                verify()
                return
            }
        }
        copyOnly()
    }
    private func restore() {
        guard editor.sameInput else { return }
        if markers {
            if editor.markerValid(selected: true, expected: match.original) { editor.collapseMarkers() }
        } else if let span = match.span, editor.point()?.selection == span {
            _ = editor.select(match.after.selection)
        }
    }
    private func verify() {
        guard !done else { return }
        guard permitted(), editor.sameInput else {
            finish(.changed)
            return
        }
        guard match.selected(editor, markers: markers) else {
            guard let point = editor.point(),
                point.sameCursor(as: match.after) || point.selection == match.span || markers
            else {
                finish(.changed)
                return
            }
            if point.selection == match.span, let selected = editor.selectedString(), !selected.isEmpty,
                !ComposerText.matches(selected, match.original)
            {
                restore()
                finish(.selectionMismatch)
                return
            }
            if tries < 12 {
                tries += 1
                let delay: Double = tries < 4 ? 0.014 : 0.036
                later(delay) { [self] in verify() }
                return
            }
            if !markers && !triedMarkers && point.sameCursor(as: match.after) && match.backupMarkers {
                tryMarkers()
                return
            }
            restore()
            finish(.selectionTimeout)
            return
        }
        guard permitted() else {
            finish(.changed)
            return
        }
        guard writeDefault(text) else {
            restore()
            finish(.boardFailed)
            return
        }
        guard intact(), match.selected(editor, markers: markers), intact(), editor.insert(text) else {
            if intact() { restore() }
            finish(.pasteFailed)
            return
        }
        finish(.applied)
    }
}
