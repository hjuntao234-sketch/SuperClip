import Foundation

// Decide the gesture for one paste only. Never inspect the current query,
// document value, selected text, application name or window title to do so.
enum PasteField: Equatable {
    case ordinary
    case search
    case unresolved
}

extension InputSupport {
    /// The AX bridge supplies these hints together with its bounded role query.
    /// Strings are examined in place and discarded. A combo box alone is ambiguous.
    func pasteField(
        aria: String = "", description: String = "", placeholder: String = "",
        identifier: String = "", domIdentifier: String = "", classes: [String] = []
    ) -> PasteField {
        guard case .editable = classify() else { return .unresolved }
        if role == "AXSearchField" || subrole == "AXSearchField" || inputType.lowercased() == "search"
            || aria.lowercased() == "searchbox"
        {
            return .search
        }
        guard ["AXTextField", "AXComboBox", "AXEditableText"].contains(role) else { return .ordinary }
        let description = Self.shortHint(description)
        if [
            "search field", "search text field", "search box", "searchbox", "搜索框", "搜索栏", "搜索文本栏",
            "搜索文本框", "搜索字段", "搜尋欄", "搜尋文字欄位", "搜尋框", "検索フィールド",
        ].contains(description) {
            return .search
        }
        for value in [identifier, domIdentifier] + Array(classes.prefix(16)) {
            let id = Self.shortHint(value).filter { $0 != "_" && $0 != "-" && $0 != "." }
            if [
                "search", "searchbox", "searchbar", "searchfield", "searchinput", "searchtextfield",
                "navsearchinput", "searchinputel", "navsearchbox", "globalsearch", "globalsearchinput",
                "searchquery",
                "searchbarinput", "searchtext", "omnibox",
            ].contains(id) {
                return .search
            }
        }
        let hint = Self.shortHint(placeholder)
        if [
            "搜索", "搜尋", "搜一搜", "搜一下", "搜点什么", "搜點什麼", "搜索或输入", "搜索或輸入",
            "请输入搜索", "請輸入搜尋", "输入关键词搜索", "輸入關鍵字搜尋", "検索",
        ].contains(where: hint.hasPrefix) {
            return .search
        }
        if hint == "search" || hint.hasPrefix("search ") || hint.hasPrefix("search…")
            || hint.hasPrefix("search...") || hint.hasPrefix("search:")
        {
            return .search
        }
        return .ordinary
    }

    private static func shortHint(_ string: String) -> String {
        guard string.utf8.prefix(193).count < 193 else { return "" }
        return string.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}
