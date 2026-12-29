import Foundation

// Decide the gesture for one paste only. The browser hint scopes a small
// set of New Tab labels. Never read the query, document value or window title.
enum PasteField: Equatable {
    case ordinary
    case search
    case unresolved
}

extension InputSupport {
    /// Ask for the accessible name only when a safe text control needs it.
    /// No name, DOM attribute or class is stored in the paste session.
    func pasteField(
        aria: String = "", description: String = "", placeholder: String = "",
        identifier: String = "", domIdentifier: String = "", classes: [String] = [],
        chromium: Bool = false, labels: () -> [String] = { [] }
    ) -> PasteField {
        guard case .editable = classify() else { return .unresolved }
        if role == "AXSearchField" || subrole == "AXSearchField" || inputType.lowercased() == "search"
            || aria.lowercased() == "searchbox"
        {
            return .search
        }
        let singleLine = ["AXTextField", "AXComboBox", "AXEditableText"].contains(role)
        guard singleLine || role == "AXTextArea" else { return .ordinary }
        // Google exposes a textarea with role=combobox, an empty placeholder,
        // a localized label and an unstable ID. Some AX bridges omit the name.
        let combo = role == "AXComboBox" || Self.shortHint(aria) == "combobox"
        if (combo || role == "AXTextArea") && classes.prefix(16).contains("gLFyf") {
            return .search
        }
        // Chrome's New Tab page exposes an editable textarea named "Ask Google".
        // It can have an empty AXPlaceholderValue and no search subrole.
        if chromium && Self.newTabLabel(placeholder) { return .search }
        // A placeholder in a multiline comment or document is too weak a hint.
        guard singleLine else { return Self.matchLabels(labels(), chromium: chromium) }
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
        return Self.matchLabels(labels(), chromium: chromium)
    }

    private static func newTabLabel(_ value: String) -> Bool {
        let hint = shortHint(value).split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        switch hint {
        case "问问 google", "问问google", "詢問 google", "詢問google", "問問 google", "問問google",
            "问问 google 或输入网址", "询问 google 或输入网址", "詢問 google 或輸入網址",
            "搜索 google 或输入网址", "在 google 上搜索或输入网址", "搜尋 google 或輸入網址",
            "ask google", "ask google or type a url", "search google or type a url":
            return true
        default: return false
        }
    }

    private static func matchLabels(_ labels: [String], chromium: Bool) -> PasteField {
        for label in labels.prefix(2) {
            if chromium && newTabLabel(label) { return .search }
            switch shortHint(label) {
            case "search", "search box", "search field", "google search", "search google",
                "搜索", "搜索框", "搜索栏", "google 搜索", "google搜索", "谷歌搜索", "谷歌 搜索",
                "搜尋", "搜尋框", "搜尋欄", "google 搜尋", "google搜尋", "検索", "google 検索",
                "address and search bar", "地址栏和搜索栏", "地址和搜索栏", "網址列和搜尋列":
                return .search
            default: continue
            }
        }
        return .ordinary
    }

    private static func shortHint(_ string: String) -> String {
        guard string.utf8.prefix(193).count < 193 else { return "" }
        return string.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}
