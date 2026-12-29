import Foundation

// A missing selection is different from a selection at offset zero.
// In particular, Electron can expose an editable control one frame before
// exposing either its cursor or its document's text markers.
enum PositionEvidence: Equatable { case range, markers, missing }

struct InputSupport {
    enum Availability: Equatable {
        case blocked
        case pending
        case editable(PastePoint)
    }

    var role: String
    var subrole = ""
    var enabled = true
    var isProtected = false
    var editable: Bool?
    var inputType = ""
    var selections = 0
    var selection: NSRange?
    var marker = false
    var count: Int?

    func classify() -> Availability {
        let type = inputType.lowercased()
        let traits = (role + " " + subrole).lowercased()
        guard enabled, !isProtected, editable != false, selections <= 1,
            !traits.contains("secure"), !traits.contains("password"),
            !traits.contains("protected"), type != "password", type != "hidden"
        else {
            return .blocked
        }
        let ordinary = PastePolicy.textRole(role, subrole: subrole)
        let container = ["AXGroup", "AXWebArea", "AXScrollArea"].contains(role)
        guard ordinary || (container && editable == true) else {
            // Some renderers initially focus their document, not the editor.
            // A later check must still find a safe, editable field.
            return container || ["AXApplication", "AXWindow", "AXUnknown"].contains(role)
                ? .pending : .blocked
        }
        var length = count.flatMap { $0 >= 0 && $0 < 1_000_000_000 ? $0 : nil }
        if let selection {
            guard PastePoint(selection: selection, count: nil).sane else { return .blocked }
            if let n = length, NSMaxRange(selection) > n { length = nil }
            return .editable(PastePoint(selection: selection, count: length))
        }
        return .editable(PastePoint.unlocated(length: length, markers: marker))
    }
}

extension PastePoint {
    static func unlocated(length: Int? = nil, markers: Bool = false) -> PastePoint {
        PastePoint(
            selection: NSRange(location: 0, length: 0), count: length,
            evidence: markers ? .markers : .missing)
    }
    func sameCursor(as other: PastePoint) -> Bool {
        evidence == other.evidence && selection == other.selection
    }
}

extension InputSupport {
    // Only a warm-up hint. Any app with an editable control can use the picker.
    static func chromiumBrowser(_ id: String) -> Bool {
        let key = id.lowercased()
        return [
            "com.google.chrome", "org.chromium.chromium", "com.microsoft.edgemac", "com.brave.browser",
            "company.thebrowser.browser", "com.vivaldi.vivaldi", "com.operasoftware.opera",
        ]
        .contains { key == $0 || key.hasPrefix($0 + ".") }
    }
}

// A single in-memory result, with no text, application names, key codes,
// document locations or timestamps. Never written to preferences or to disk.
enum PickerFeedback: String {
    case idle = "⌘V 后松开 Command，5 秒内按 ↓ 换贴。搜索栏请先按 ↑ 再按 ↓。"
    case unavailable = "未识别到可用输入框。请点进普通文字输入框再试，或直接打开历史。"
    case notRecorded = "这次粘贴的文字没有参与记录。启动、恢复或改动隐私设置后，请重新复制普通文字。"
    case noOtherText = "还没有另一条可选文字。先复制两段不同的普通文字，再试一次。"
    case waiting = "已收到粘贴。松开 Command，在 5 秒内按 ↓，期间不要换窗口或继续打字。"
    case search = "已识别为搜索栏。单按 ↓ 选搜索建议。换贴请在 ⌘V 后 5 秒内先按 ↑，再于 0.4 秒内按 ↓。"
    case late = "输入框还没报告选区。若无法核对粘贴位置，将只复制你选的内容。"
    case choosing = "已打开候选列表。选择后会先核对原文字和光标。"
    case manual = "输入框没有提供足够的位置证据。回车仅复制，选中原文后可用 ⌘V 手动替换。"
    case dispatched = "选区已核对，已向原输入框请求粘贴。请以输入框实际显示为准。"
    case changed = "文字、焦点或选区已发生变化，已停止替换。"
    case expired = "换贴已超时。重新粘贴后，普通输入框按 ↓，搜索栏先按 ↑ 再按 ↓。"
}
