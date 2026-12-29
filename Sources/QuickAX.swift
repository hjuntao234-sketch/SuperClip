import AppKit
import ApplicationServices
import Carbon.HIToolbox

struct PasteCapture {
    let editor: InlineEditor
    let before: PastePoint
    let revision: Int
    var field: PasteField = .ordinary
}

#if !CLIP_TEST
    final class InlineAXEditor: ComposerEditor {
        let app: NSRunningApplication
        let owner: AXUIElement
        private var field: AXUIElement
        let excluded: Set<String>
        private(set) var needsResolution = false
        private(set) var pasteField: PasteField = .unresolved

        // Snapshot identity, not editable content. The key handler will check this
        // same focused element before consuming a pair or returning a lone Up.
        func searchTarget() -> SearchTarget? {
            guard pasteField == .search, !needsResolution, !blocked else { return nil }
            let app = self.app
            let owner = self.owner
            let field = self.field
            return SearchTarget(pid: app.processIdentifier) {
                guard !app.isTerminated, !IsSecureEventInputEnabled(),
                    NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier,
                    let current = Self.focus(owner)
                else { return false }
                return CFEqual(current, field)
            }
        }
        private var blocked = false
        private var initialMarkers: AXTextMarkerRange?
        private var insertionEnd: AXTextMarkerRange?
        private var spanMarkers: AXTextMarkerRange?
        private var hasMarkerSupport = false

        private init(app: NSRunningApplication, owner: AXUIElement, field: AXUIElement, excluded: Set<String>)
        {
            self.app = app
            self.owner = owner
            self.field = field
            self.excluded = excluded
        }
        static let marker: Int64 = 0x5343_4c49_5056

        // Electron sometimes exposes only its window until assistive technology
        // requests the accessibility tree. Ask on activation, off the key event path.
        // This is per-process, does not grant TCC access and never collects document text.
        static func prepare(_ app: NSRunningApplication, excluded: Set<String>) {
            guard !app.isTerminated, app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
                let id = app.bundleIdentifier, let url = app.bundleURL,
                PastePolicy.allow(id, excluded: excluded, secure: IsSecureEventInputEnabled())
            else { return }
            let pid = app.processIdentifier
            let framework = url.appendingPathComponent("Contents/Frameworks/Electron Framework.framework")
            let browser = InputSupport.chromiumBrowser(id)
            DispatchQueue.global(qos: .userInitiated).async {
                let electron = FileManager.default.fileExists(atPath: framework.path)
                guard electron || browser, !app.isTerminated, app.isActive,
                    !IsSecureEventInputEnabled(), AXIsProcessTrusted()
                else { return }
                let owner = AXUIElementCreateApplication(pid)
                AXUIElementSetMessagingTimeout(owner, 0.12)
                if browser {
                    // Chromium uses an application-role request as an accessibility
                    // activation signal. Do this off the shortcut path, without
                    // changing browser preferences or requesting a window title.
                    var role: CFTypeRef?
                    _ = AXUIElementCopyAttributeValue(owner, kAXRoleAttribute as CFString, &role)
                }
                if electron {
                    var flag: CFTypeRef?
                    let attr = "AXManualAccessibility" as CFString
                    _ = AXUIElementCopyAttributeValue(owner, attr, &flag)
                    if flag as? Bool != true && app.isActive && !app.isTerminated {
                        _ = AXUIElementSetAttributeValue(owner, attr, kCFBooleanTrue)
                    }
                }
                if app.isActive && !app.isTerminated { _ = focus(owner) }
            }
        }
        private static func focus(_ owner: AXUIElement) -> AXUIElement? {
            var raw: CFTypeRef?
            guard
                AXUIElementCopyAttributeValue(owner, kAXFocusedUIElementAttribute as CFString, &raw)
                    == .success,
                let raw, CFGetTypeID(raw) == AXUIElementGetTypeID()
            else { return nil }
            return (raw as! AXUIElement)
        }
        private static func values(_ element: AXUIElement, _ names: [String], retry: Bool) -> [Any]? {
            var reply: CFArray?
            if AXUIElementCopyMultipleAttributeValues(element, names as CFArray, [], &reply) == .success,
                let result = reply as? [Any], result.count == names.count, result.first is String
            {
                return result
            }
            // A few app bridges reject the entire batch on an unsupported attribute.
            // Never do a sequence of individual reads in the keyboard tap.
            guard retry else { return nil }
            let end = ProcessInfo.processInfo.systemUptime + 0.12
            var result = [Any]()
            // Optional search hints must never prevent the core field read.
            for name in names.prefix(Self.names.count) {
                guard ProcessInfo.processInfo.systemUptime < end else { return nil }
                var v: CFTypeRef?
                let status = AXUIElementCopyAttributeValue(element, name as CFString, &v)
                guard status == .success || status == .attributeUnsupported || status == .noValue else {
                    return nil
                }
                result.append(v ?? NSNull())
            }
            if names.count > Self.names.count, ProcessInfo.processInfo.systemUptime < end {
                var hints: CFArray?
                let optional = Array(names.dropFirst(Self.names.count))
                if AXUIElementCopyMultipleAttributeValues(element, optional as CFArray, [], &hints)
                    == .success,
                    let list = hints as? [Any], list.count == optional.count
                {
                    result.append(contentsOf: list)
                }
            }
            return result
        }
        private static func range(_ value: Any) -> NSRange? {
            let object = value as CFTypeRef
            guard CFGetTypeID(object) == AXValueGetTypeID() else { return nil }
            let ax = object as! AXValue
            var pair = CFRange()
            guard AXValueGetType(ax) == .cfRange, AXValueGetValue(ax, .cfRange, &pair),
                pair.location >= 0, pair.length >= 0
            else { return nil }
            return NSRange(location: pair.location, length: pair.length)
        }
        private static let names = [
            kAXRoleAttribute, kAXSubroleAttribute, kAXSelectedTextRangeAttribute,
            kAXNumberOfCharactersAttribute, kAXSelectedTextRangesAttribute, kAXEnabledAttribute,
            "AXSelectedTextMarkerRange", "AXProtectedContent", "AXEditable", "AXDOMInputType",
        ]
        private static let fieldNames =
            names + [
                "AXARIARole", kAXRoleDescriptionAttribute, kAXPlaceholderValueAttribute,
                kAXIdentifierAttribute, "AXDOMIdentifier", "AXDOMClassList",
            ]
        private static let labelNames = [kAXDescriptionAttribute, kAXTitleAttribute]
        // Only called for a pre-validated editable text field. Either attribute
        // can be missing, so an error in one slot must not hide the other label.
        private static func labels(_ field: AXUIElement, initial: Bool) -> [String] {
            if initial { AXUIElementSetMessagingTimeout(field, 0.012) }
            defer { if initial { AXUIElementSetMessagingTimeout(field, 0.035) } }
            var reply: CFArray?
            guard
                AXUIElementCopyMultipleAttributeValues(field, labelNames as CFArray, [], &reply) == .success,
                let values = reply as? [Any], values.count == labelNames.count
            else { return [] }
            return values.compactMap { $0 as? String }
        }
        private func describe(_ control: AXUIElement, initial: Bool = false) -> InputSupport.Availability {
            let identifying = initial || needsResolution
            let names = identifying ? Self.fieldNames : Self.names
            guard let data = Self.values(control, names, retry: !initial),
                let role = data[0] as? String
            else { return .pending }
            let pointer = Self.markerRange(data[6] as CFTypeRef)
            let ranges = data[4] as? [Any]
            let main = Self.range(data[2]) ?? ranges?.first.flatMap(Self.range)
            let support = InputSupport(
                role: role, subrole: data[1] as? String ?? "",
                enabled: (data[5] as? Bool) != false, isProtected: data[7] as? Bool == true,
                editable: data[8] as? Bool, inputType: data[9] as? String ?? "",
                selections: ranges?.count ?? 0, selection: main, marker: pointer != nil,
                count: (data[3] as? NSNumber)?.intValue)
            let state = support.classify()
            if identifying, case .editable = state {
                func hint(_ i: Int) -> String { data.indices.contains(i) ? data[i] as? String ?? "" : "" }
                pasteField = support.pasteField(
                    aria: hint(10), description: hint(11), placeholder: hint(12),
                    identifier: hint(13), domIdentifier: hint(14),
                    classes: data.indices.contains(15) ? data[15] as? [String] ?? [] : [],
                    chromium: InputSupport.chromiumBrowser(app.bundleIdentifier ?? ""),
                    labels: { Self.labels(control, initial: initial) })
            }
            if case .editable = state, let pointer {
                hasMarkerSupport = true
                if initial { initialMarkers = pointer }
            }
            return state
        }
        // Two bounded reads plus an optional 12 ms label request before Cmd-V.
        // A timeout must not give the editor a fictitious caret at 0.
        static func capture(excluded: Set<String>, pid: pid_t) -> PasteCapture? {
            guard !IsSecureEventInputEnabled(), let app = NSWorkspace.shared.frontmostApplication,
                app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
                pid <= 0 || app.processIdentifier == pid,
                let id = app.bundleIdentifier, PastePolicy.allow(id, excluded: excluded, secure: false)
            else { return nil }
            let revision = NSPasteboard.general.changeCount
            let owner = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(owner, 0.035)
            let field = focus(owner)
            if let field { AXUIElementSetMessagingTimeout(field, 0.035) }
            let editor = InlineAXEditor(app: app, owner: owner, field: field ?? owner, excluded: excluded)
            let state = field.map { editor.describe($0, initial: true) } ?? .pending
            let before: PastePoint
            switch state {
            case .blocked: return nil
            case .editable(let point): before = point
            case .pending:
                // Binding only after a paste allows the picker, never an automatic
                // replacement: there is no trustworthy pre-paste selection.
                editor.needsResolution = true
                before = .unlocated()
            }
            if let field { AXUIElementSetMessagingTimeout(field, 0.085) }
            AXUIElementSetMessagingTimeout(owner, 0.065)
            return PasteCapture(editor: editor, before: before, revision: revision, field: editor.pasteField)
        }
        private var front: Bool {
            !app.isTerminated && !IsSecureEventInputEnabled()
                && NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier
                && PastePolicy.allow(app.bundleIdentifier ?? "", excluded: excluded, secure: false)
        }
        private var focused: Bool {
            guard !blocked, !needsResolution, front, let now = Self.focus(owner) else { return false }
            return CFEqual(field, now)
        }
        var sameInput: Bool { point() != nil }
        func point() -> PastePoint? {
            guard !blocked, front, let now = Self.focus(owner) else { return nil }
            if needsResolution {
                AXUIElementSetMessagingTimeout(now, 0.06)
            } else if !CFEqual(now, field) {
                return nil
            }
            switch describe(now) {
            case .editable(let point):
                if needsResolution {
                    field = now
                    needsResolution = false
                }
                return point
            case .blocked:
                blocked = true
                return nil
            case .pending: return nil
            }
        }
        private static func markerRange(_ item: CFTypeRef?) -> AXTextMarkerRange? {
            guard let item, CFGetTypeID(item) == AXTextMarkerRangeGetTypeID() else { return nil }
            return (item as! AXTextMarkerRange)
        }
        private func attribute(_ key: String) -> CFTypeRef? {
            var out: CFTypeRef?
            guard AXUIElementCopyAttributeValue(field, key as CFString, &out) == .success else { return nil }
            return out
        }
        private func query(_ key: String, _ param: CFTypeRef) -> CFTypeRef? {
            var raw: CFTypeRef?
            guard AXUIElementCopyParameterizedAttributeValue(field, key as CFString, param, &raw) == .success
            else { return nil }
            return raw
        }
        private func selectionMarkers() -> AXTextMarkerRange? {
            Self.markerRange(attribute("AXSelectedTextMarkerRange"))
        }
        private func markerString(_ pair: AXTextMarkerRange, expected: String) -> String? {
            guard front else { return nil }
            if let length = (query("AXLengthForTextMarkerRange", pair) as? NSNumber)?.intValue,
                !ComposerText.permittedLengths(expected).contains(length)
            {
                return nil
            }
            return query("AXStringForTextMarkerRange", pair) as? String
        }
        private func equalPoint(_ lhs: AXTextMarker, _ rhs: AXTextMarker) -> Bool {
            if CFEqual(lhs, rhs) { return true }
            let size = AXTextMarkerGetLength(lhs)
            guard size > 0, size == AXTextMarkerGetLength(rhs), size <= 4096 else { return false }
            // Two independent IPC replies can wrap identical opaque markers.
            // Compare for equality only. Do not decode, edit or persist their bytes.
            return memcmp(AXTextMarkerGetBytePtr(lhs), AXTextMarkerGetBytePtr(rhs), size) == 0
        }
        private func equalMarkers(_ pair: AXTextMarkerRange, _ ref: AXTextMarkerRange) -> Bool {
            let a = AXTextMarkerRangeCopyStartMarker(pair)
            let b = AXTextMarkerRangeCopyEndMarker(pair)
            let c = AXTextMarkerRangeCopyStartMarker(ref)
            let d = AXTextMarkerRangeCopyEndMarker(ref)
            return (equalPoint(a, c) && equalPoint(b, d)) || (equalPoint(a, d) && equalPoint(b, c))
        }
        func prepareMarkers(before: PastePoint, after: PastePoint, expected: String) -> Bool {
            spanMarkers = nil
            insertionEnd = nil
            guard hasMarkerSupport, after.selection.length == 0, focused, let caret = selectionMarkers()
            else { return false }
            let end = AXTextMarkerRangeCopyEndMarker(caret)
            guard
                equalPoint(AXTextMarkerRangeCopyStartMarker(caret), end)
                    || (query("AXLengthForTextMarkerRange", caret) as? NSNumber)?.intValue == 0
            else { return false }
            insertionEnd = caret
            let lengths = ComposerText.permittedLengths(expected)
            let known = ComposerText.numericCandidate(before: before, after: after, text: expected) != nil
            func matches(_ start: AXTextMarker) -> Bool {
                guard !equalPoint(start, end) else { return false }
                let span = AXTextMarkerRangeCreate(nil, start, end)
                if let reported = (query("AXLengthForTextMarkerRange", span) as? NSNumber)?.intValue {
                    guard lengths.contains(reported) else { return false }
                } else if !known {
                    return false
                }
                guard let text = query("AXStringForTextMarkerRange", span) as? String,
                    ComposerText.matches(text, expected)
                else { return false }
                spanMarkers = span
                return true
            }
            // A Chromium edit may replace its original text node. Prefer the actual
            // pre-paste marker, but regenerate the start from the current node if needed.
            if let old = initialMarkers {
                if matches(AXTextMarkerRangeCopyStartMarker(old)) { return true }
                if before.selection.length > 0 && matches(AXTextMarkerRangeCopyEndMarker(old)) { return true }
            }
            if before.selection.location == 0, known || before.count == before.selection.length,
                let own = Self.markerRange(query("AXTextMarkerRangeForUIElement", field)),
                matches(AXTextMarkerRangeCopyStartMarker(own))
            {
                return true
            }
            if known && expected.utf16.count <= 160 {
                var cursor = end
                let stop = ProcessInfo.processInfo.systemUptime + 0.07
                for _ in 0..<expected.count {
                    guard ProcessInfo.processInfo.systemUptime < stop,
                        let previous = query("AXPreviousTextMarkerForTextMarker", cursor),
                        CFGetTypeID(previous) == AXTextMarkerGetTypeID()
                    else { return false }
                    cursor = previous as! AXTextMarker
                }
                return matches(cursor)
            }
            return false
        }
        func markerValid(selected: Bool, expected: String) -> Bool {
            guard focused, let original = spanMarkers, let caret = insertionEnd, let now = selectionMarkers()
            else { return false }
            if selected {
                if !equalMarkers(now, original) {
                    guard let current = markerString(now, expected: expected),
                        ComposerText.matches(current, expected),
                        equalPoint(
                            AXTextMarkerRangeCopyEndMarker(now), AXTextMarkerRangeCopyEndMarker(original))
                    else { return false }
                }
            } else if !equalMarkers(now, caret) {
                return false
            }
            guard let actual = markerString(original, expected: expected) else { return false }
            return ComposerText.matches(actual, expected)
        }
        func useMarkers() -> Bool {
            guard focused, let spanMarkers else { return false }
            return AXUIElementSetAttributeValue(field, "AXSelectedTextMarkerRange" as CFString, spanMarkers)
                == .success
        }
        func collapseMarkers() {
            guard focused, let insertionEnd else { return }
            _ = AXUIElementSetAttributeValue(field, "AXSelectedTextMarkerRange" as CFString, insertionEnd)
        }
        func selectedString() -> String? {
            guard focused else { return nil }
            return attribute(kAXSelectedTextAttribute) as? String
        }
        func writable(_ key: String) -> Bool {
            var ok: DarwinBoolean = false
            return AXUIElementIsAttributeSettable(field, key as CFString, &ok) == .success && ok.boolValue
        }
        private func encode(_ range: NSRange) -> AXValue? {
            var r = CFRange(location: range.location, length: range.length)
            return AXValueCreate(.cfRange, &r)
        }
        func part(_ range: NSRange) -> String? {
            guard focused, range.location >= 0, range.length > 0, range.length <= 1024 * 1024,
                let bounds = encode(range)
            else { return nil }
            var raw: CFTypeRef?
            if AXUIElementCopyParameterizedAttributeValue(
                field, kAXStringForRangeParameterizedAttribute as CFString, bounds, &raw) == .success,
                let text = raw as? String
            {
                return text
            }
            // Some rich text editors expose only the attributed range query. Never
            // fall back to reading AXValue for an entire note or document.
            raw = nil
            guard front,
                AXUIElementCopyParameterizedAttributeValue(
                    field, kAXAttributedStringForRangeParameterizedAttribute as CFString, bounds, &raw)
                    == .success
            else { return nil }
            return (raw as? NSAttributedString)?.string
        }
        func select(_ range: NSRange) -> Bool {
            guard focused, let value = encode(range) else { return false }
            return AXUIElementSetAttributeValue(field, kAXSelectedTextRangeAttribute as CFString, value)
                == .success
        }
        func insert(_ replacement: String) -> Bool {
            guard focused, !replacement.isEmpty else { return false }
            // Only deliver the standard paste command to the same process. No Return,
            // Delete, Undo or raw text key events are ever posted.
            if CGPreflightPostEventAccess(),
                let src = CGEventSource(stateID: .privateState),
                let down = CGEvent(
                    keyboardEventSource: src, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true),
                let up = CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: false)
            {
                for e in [down, up] {
                    e.flags = .maskCommand
                    e.setIntegerValueField(.eventSourceUserData, value: Self.marker)
                }
                guard focused else { return false }
                down.postToPid(app.processIdentifier)
                up.postToPid(app.processIdentifier)
                return true
            }
            guard writable(kAXSelectedTextAttribute), focused else { return false }
            return AXUIElementSetAttributeValue(
                field, kAXSelectedTextAttribute as CFString, replacement as CFString) == .success
        }
        func anchorRect(_ range: NSRange) -> CGRect? {
            guard front else { return nil }
            for query in [
                NSRange(location: NSMaxRange(range), length: 0),
                NSRange(location: max(0, NSMaxRange(range) - 1), length: 1),
            ] {
                guard let value = encode(query) else { continue }
                var out: CFTypeRef?
                guard
                    AXUIElementCopyParameterizedAttributeValue(
                        field, kAXBoundsForRangeParameterizedAttribute as CFString, value, &out) == .success,
                    let out, CFGetTypeID(out) == AXValueGetTypeID()
                else { continue }
                let ax = out as! AXValue
                var box = CGRect.zero
                if AXValueGetType(ax) == .cgRect, AXValueGetValue(ax, .cgRect, &box),
                    box.height > 0, box.height < 500, box.origin.x.isFinite, box.origin.y.isFinite
                {
                    return CGRect(
                        x: box.minX, y: (NSScreen.screens.first?.frame.maxY ?? 0) - box.maxY,
                        width: max(1, box.width), height: box.height)
                }
            }
            return nil
        }
    }
#endif
