import AppKit

// A private, offscreen Cocoa field editor. Reading or writing the system
// clipboard, key event posting and application switching are not part of this test.
private final class CocoaEditor: ComposerEditor {
    let board: NSPasteboard
    let view: NSTextView
    var sameInput: Bool { view.isEditable }
    var writes = 0
    init(view: NSTextView, board: NSPasteboard) {
        self.view = view
        self.board = board
    }
    func point() -> PastePoint? {
        let range = view.accessibilitySelectedTextRange()
        return PastePoint(selection: range, count: view.accessibilityNumberOfCharacters())
    }
    func part(_ range: NSRange) -> String? {
        guard NSMaxRange(range) <= view.string.utf16.count else { return nil }
        return view.accessibilityString(for: range)
            ?? view.accessibilityAttributedString(for: range)?.string
    }
    func select(_ range: NSRange) -> Bool {
        view.setAccessibilitySelectedTextRange(range)
        return true
    }
    func selectedString() -> String? { view.accessibilitySelectedText() }
    func insert(_ text: String) -> Bool {
        writes += 1
        return board.string(forType: .string) == text && view.readSelection(from: board, type: .string)
    }
    func anchorRect(_ range: NSRange) -> CGRect? { nil }
    func prepareMarkers(before: PastePoint, after: PastePoint, expected: String) -> Bool { false }
    func markerValid(selected: Bool, expected: String) -> Bool { false }
    func useMarkers() -> Bool { false }
    func collapseMarkers() {}
}
extension Checks {
    // Use real NSTextView selections, including a non-BMP character in the prefix.
    // This verifies AppKit in this process. It does not simulate a system-wide key tap.
    func nativeFields() throws {
        let hidden = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 540, height: 350),
            styleMask: .titled, backing: .buffered, defer: false)
        hidden.isRestorable = false
        guard let root = hidden.contentView else { throw Failure.validation("window content") }
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let inputs: [(NSView, Bool)] = [
            (NSTextField(), true), (NSSearchField(), true), (NSComboBox(), true),
            (NSTextView(), true), (NSSecureTextField(), false),
        ]
        for (index, entry) in inputs.enumerated() {
            let (control, allowed) = entry
            let name = String(describing: type(of: control))
            control.frame = NSRect(x: 4, y: index * 54, width: 500, height: 48)
            root.addSubview(control)
            _ = hidden.makeFirstResponder(control)
            let cell = (control as? NSControl)?.cell
            let role = cell?.accessibilityRole()?.rawValue ?? control.accessibilityRole()?.rawValue ?? ""
            let subrole =
                cell?.accessibilitySubrole()?.rawValue ?? control.accessibilitySubrole()?.rawValue ?? ""
            let classification = InputSupport(role: role, subrole: subrole).classify()
            let eligible: Bool
            if case .editable = classification { eligible = true } else { eligible = false }
            try expect(!hidden.isVisible && eligible == allowed, name + " role and protection")
            let gesture = InputSupport(role: role, subrole: subrole).pasteField()
            let expected: PasteField =
                !allowed ? .unresolved : (control is NSSearchField ? .search : .ordinary)
            try expect(gesture == expected, name + " selects the correct arrow shortcut")
            guard allowed else { continue }
            if control is NSTextView {
                // The center box and Google's home page expose editable text areas
                // with different accessible names. Exercise the AppKit label path.
                for (label, expected) in [
                    ("问问 Google", PasteField.search), ("Search", .search), ("评论", .ordinary),
                ] {
                    control.setAccessibilityLabel(label)
                    let field = InputSupport(role: role, subrole: subrole)
                    let result = field.pasteField(
                        chromium: true, labels: { [control.accessibilityLabel() ?? ""] })
                    try expect(result == expected, "real AppKit text area label " + label)
                }
                control.setAccessibilityLabel(nil)
            }
            for empty in [true, false] {
                let prefix = empty ? "" : "头🌊"
                let selected = empty ? "" : "改我"
                let suffix = empty ? "" : "尾"
                let range = NSRange(location: prefix.utf16.count, length: selected.utf16.count)
                let source = prefix + selected + suffix
                let editor: NSTextView
                if let field = control as? NSTextField {
                    field.isEditable = true
                    field.stringValue = source
                    guard let text = hidden.fieldEditor(true, for: field) as? NSTextView, let cell else {
                        throw Failure.validation(name + " field editor unavailable")
                    }
                    cell.select(
                        withFrame: field.bounds, in: field, editor: text, delegate: field,
                        start: range.location, length: range.length)
                    editor = text
                } else if let text = control as? NSTextView {
                    editor = text
                } else {
                    throw Failure.validation(name + " unsupported editor")
                }
                defer { (control as? NSTextField)?.cell?.endEditing(editor) }
                editor.isRichText = false
                editor.string = source
                editor.setSelectedRange(range)
                let adapter = CocoaEditor(view: editor, board: pasteboard)
                let old = "今天🌏"
                let new = "明天🐋"
                pasteboard.clearContents()
                guard pasteboard.setString(old, forType: .string), let before = adapter.point(),
                    editor.readSelection(from: pasteboard, type: .string),
                    editor.string == prefix + old + suffix,
                    let after = adapter.point()
                else { throw Failure.validation(name + " initial paste") }
                let match = ComposerMatch.find(adapter, before: before, after: after, text: old)
                var result: ComposerResult?
                let operation = ComposerCommit(
                    adapter, match: match, text: new, permitted: { true },
                    writeDefault: { text in
                        pasteboard.clearContents()
                        return pasteboard.setString(text, forType: .string)
                    }, intact: { pasteboard.string(forType: .string) == new },
                    didFinish: { result = $0 })
                operation.start()
                let limit = Date().addingTimeInterval(1)
                while result == nil && limit.timeIntervalSinceNow > 0 {
                    RunLoop.current.run(until: Date().addingTimeInterval(0.01))
                }
                try expect(
                    !hidden.isVisible && result == .applied && editor.string == prefix + new + suffix
                        && adapter.writes == 1 && pasteboard.string(forType: .string) == new,
                    name + (empty ? " empty field" : " replace only the pasted span"))
            }
        }
    }
}
