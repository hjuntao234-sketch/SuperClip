import Foundation

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    var folded: String {
        folding(
            options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
            locale: Locale(identifier: "en_US_POSIX")
        ).lowercased()
    }
    var compactLine: String {
        components(separatedBy: .newlines).filter { !$0.trimmed.isEmpty }.prefix(3).joined(separator: "  ")
            .trimmed
    }
}
struct ClipError: LocalizedError {
    var errorDescription: String?
    init(_ s: String) { errorDescription = s }
}
enum ClipKind: String, Codable, CaseIterable {
    case text = "文字"
    case image = "图片"
    case files = "文件"
    var symbol: String {
        switch self {
        case .text: return "text.alignleft"
        case .image: return "photo"
        case .files: return "folder.fill"
        }
    }
}
enum Shelf: String, CaseIterable {
    case all = "全部"
    case text = "文字"
    case image = "图片"
    case files = "文件"
    case pinned = "收藏"
    case queue = "顺序粘贴"
    var symbol: String {
        switch self {
        case .all: return "rectangle.stack"
        case .text: return ClipKind.text.symbol
        case .image: return ClipKind.image.symbol
        case .files: return "folder"
        case .pinned: return "star"
        case .queue: return "list.number"
        }
    }
}
struct SourceApp: Codable, Equatable, Hashable {
    var id: String
    var name: String
    static let unknown = SourceApp(id: "", name: "本机")
}
enum Payload: Codable, Equatable {
    case text(String, rtf: Data?, html: Data?)
    case png(Data, width: Int, height: Int)
    case files([String])
    static func plain(_ s: String) -> Self { .text(s, rtf: nil, html: nil) }
    var kind: ClipKind {
        switch self {
        case .text: return .text
        case .png: return .image
        case .files: return .files
        }
    }
    var bytes: Int {
        switch self {
        case .text(let s, let r, let h): return s.utf8.count + (r?.count ?? 0) + (h?.count ?? 0)
        case .png(let d, _, _): return d.count
        case .files(let paths): return paths.reduce(0) { $0 + $1.utf8.count }
        }
    }
    var hasFormatting: Bool {
        if case .text(_, let r, let h) = self { return r != nil || h != nil }
        return false
    }
    var title: String {
        switch self {
        case .text(let s, _, _): return String(s.prefix(225)).compactLine
        case .png(_, let w, let h): return "图片    \(w) × \(h)"
        case .files(let paths):
            let name = ((paths.first ?? "") as NSString).lastPathComponent
            return paths.count == 1 ? name : "\(name) 等 \(paths.count) 项"
        }
    }
    var details: String {
        switch self {
        case .text(let s, _, _):
            return "\(s.count) 个字符" + (hasFormatting ? "   ·   保留格式" : "   ·   纯文本")
        case .png(let data, let w, let h):
            return "\(w) × \(h) 像素   ·   "
                + ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file)
        case .files(let paths): return "\(paths.count) 个项目   ·   记录原文件位置"
        }
    }
    var searchValue: String {
        switch self {
        case .text(let s, _, _): return s
        case .files(let paths): return paths.joined(separator: "\n")
        case .png: return title
        }
    }
}
struct HistoryItem: Codable, Equatable {
    let id: UUID
    var time: Date
    var source: SourceApp
    var favorite: Bool
    var payload: Payload
    var label: String
    init(
        _ payload: Payload, source: SourceApp = .unknown, time: Date = Date(), favorite: Bool = false,
        label: String = ""
    ) {
        self.id = UUID()
        self.payload = payload
        self.time = time
        self.source = source
        self.favorite = favorite
        self.label = label
    }
    var title: String { label.isEmpty ? payload.title : label }
    func when(_ now: Date = Date()) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(time)))
        if seconds < 45 { return "刚刚" }
        if seconds < 3600 { return "\(max(1,seconds/60)) 分钟前" }
        let cal = Calendar.current
        if cal.isDate(time, inSameDayAs: now) {
            return String(
                format: "%02d:%02d", cal.component(.hour, from: time), cal.component(.minute, from: time))
        }
        if cal.isDateInYesterday(time) { return "昨天" }
        return String(format: "%d 月 %d 日", cal.component(.month, from: time), cal.component(.day, from: time))
    }
}
struct QueueSlot: Equatable {
    let id = UUID()
    let clip: UUID
}
struct RowRef: Equatable {
    let id: UUID
    let clip: UUID
    let position: Int?
}
struct CaptureResult {
    var id: UUID?
    var newlyAdded = false
    var queued = false
    var reason: String?
}
final class ClipLibrary {
    static let maxBytes = 96 * 1024 * 1024
    static let maxItems = 200
    static let maxFavorites = 60
    static let maxQueue = 80
    static let age: TimeInterval = 7 * 86400
    private(set) var history = [HistoryItem]()
    private(set) var queue = [QueueSlot]()
    private(set) var cursor = 0
    private var searchIndex = [UUID: String]()
    var batch = false
    let capacity: Int
    let byteLimit: Int
    var bytes: Int { history.reduce(0) { $0 + $1.payload.bytes } }
    var pinned: Int { history.filter(\.favorite).count }
    var remaining: Int { max(0, queue.count - cursor) }
    var next: HistoryItem? { queue.indices.contains(cursor) ? item(queue[cursor].clip) : nil }
    init(
        items: [HistoryItem] = [], capacity: Int = ClipLibrary.maxItems, byteLimit: Int = ClipLibrary.maxBytes
    ) {
        self.capacity = capacity
        self.byteLimit = byteLimit
        var ids = Set<UUID>()
        history = items.filter { ids.insert($0.id).inserted }
    }
    func item(_ id: UUID) -> HistoryItem? { history.first { $0.id == id } }
    func rows(_ shelf: Shelf, query: String = "") -> [RowRef] {
        let terms = query.folded.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        func matches(_ c: HistoryItem) -> Bool {
            guard !terms.isEmpty else { return true }
            if searchIndex[c.id] == nil {
                searchIndex[c.id] =
                    (c.payload.kind.rawValue + " " + c.source.name + " " + c.label + " "
                    + c.payload.searchValue).folded
            }
            let key = searchIndex[c.id] ?? ""
            return terms.allSatisfy { key.contains($0) }
        }
        if shelf == .queue {
            return queue.enumerated().compactMap { i, s in
                guard let c = item(s.clip), matches(c) else { return nil }
                return RowRef(id: s.id, clip: c.id, position: i)
            }
        }
        return history.compactMap { c in
            guard
                (shelf == .all || (shelf == .pinned && c.favorite)
                    || shelf.rawValue == c.payload.kind.rawValue) && matches(c)
            else { return nil }
            return RowRef(id: c.id, clip: c.id, position: nil)
        }
    }
    @discardableResult func record(_ value: Payload, from app: SourceApp = .unknown, at date: Date = Date())
        -> CaptureResult
    {
        if value.bytes > byteLimit { return CaptureResult(reason: "项目超过历史容量，未记录") }
        var result = CaptureResult()
        let previous = history.firstIndex { $0.payload == value }
        var entry = previous.map { history[$0] } ?? HistoryItem(value, source: app, time: date)
        if let i = previous {
            history.remove(at: i)
            entry.time = date
            entry.source = app
            searchIndex[entry.id] = nil
        } else {
            var current = bytes
            var n = history.count
            let protected = Set(queue.map(\.clip))
            var remove = Set<UUID>()
            for c in history.reversed() {
                if current + value.bytes <= byteLimit && n < capacity { break }
                if c.favorite || protected.contains(c.id) { continue }
                current -= c.payload.bytes
                n -= 1
                remove.insert(c.id)
            }
            if current + value.bytes > byteLimit || n >= capacity {
                return CaptureResult(reason: "收藏或队列已占满容量，请先整理")
            }
            if !remove.isEmpty {
                history.removeAll { remove.contains($0.id) }
                for id in remove { searchIndex[id] = nil }
            }
            result.newlyAdded = true
        }
        history.insert(entry, at: 0)
        result.id = entry.id
        if batch {
            result.queued = append(entry.id)
            if !result.queued {
                batch = false
                result.reason = "队列已满，已停止连续收集"
            }
        }
        return result
    }
    @discardableResult func togglePin(_ id: UUID) -> Bool {
        guard let i = history.firstIndex(where: { $0.id == id }) else { return false }
        if !history[i].favorite && pinned >= Self.maxFavorites { return false }
        history[i].favorite.toggle()
        return true
    }
    func promote(_ id: UUID) {
        guard let i = history.firstIndex(where: { $0.id == id }), i > 0 else { return }
        let entry = history.remove(at: i)
        history.insert(entry, at: 0)
    }
    func rename(_ id: UUID, _ name: String) {
        if let i = history.firstIndex(where: { $0.id == id }) {
            history[i].label = String(name.trimmed.prefix(64))
            searchIndex[id] = nil
        }
    }
    @discardableResult func append(_ clip: UUID) -> Bool {
        guard item(clip) != nil, queue.count < Self.maxQueue else { return false }
        queue.append(QueueSlot(clip: clip))
        return true
    }
    func removeSlot(_ i: Int) {
        guard queue.indices.contains(i) else { return }
        if i < cursor { cursor -= 1 }
        queue.remove(at: i)
    }
    func moveSlot(_ i: Int, delta: Int) {
        guard queue.indices.contains(i), queue.indices.contains(i + delta), i >= cursor, i + delta >= cursor
        else { return }
        queue.swapAt(i, i + delta)
    }
    func markReady(_ i: Int) { if queue.indices.contains(i) { cursor = i } }
    func restart() { cursor = 0 }
    func rewind() { cursor = max(0, cursor - 1) }
    func advance() { cursor = min(queue.count, cursor + 1) }
    func resetQueue() {
        queue = []
        cursor = 0
        batch = false
    }
    func delete(_ ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        for i in queue.indices.reversed() where ids.contains(queue[i].clip) { removeSlot(i) }
        history.removeAll { ids.contains($0.id) }
        for id in ids { searchIndex[id] = nil }
    }
    func clear(keepFavorites: Bool) {
        delete(Set(history.compactMap { (!keepFavorites || !$0.favorite) ? $0.id : nil }))
        if !keepFavorites { resetQueue() }
    }
    @discardableResult func expire(now: Date = Date()) -> Int {
        let ids = Set(
            history.compactMap { !$0.favorite && now.timeIntervalSince($0.time) >= Self.age ? $0.id : nil })
        delete(ids)
        return ids.count
    }
}

enum PrivateFilter {
    static let known: Set<String> = [
        "com.apple.passwords", "com.apple.keychainaccess", "com.agilebits.onepassword7",
        "com.1password.1password", "com.1password.1password-launcher", "com.bitwarden.desktop",
        "com.keepassxc.keepassxc", "org.keepassxc.keepassxc", "com.dashlane.dashlane",
        "com.lastpass.lastpass", "com.apple.keychain-access", "com.apple.keychainaccess.app",
        "io.github.hjuntao234-sketch.superclip",
    ]
    static let skipTypes: Set<String> = [
        "org.nspasteboard.concealedtype", "org.nspasteboard.transienttype",
        "org.nspasteboard.autogeneratedtype", "com.agilebits.onepassword",
        "com.agilebits.onepassword.concealed", "com.apple.is-remote-don't-save", "com.typeit4me.clipping",
        "org.keepassxc.keepassxc", "com.apple.pasteboard.promised-file-url",
        "org.nspasteboard.concealed-type",
    ]
    static let patterns: [NSRegularExpression] = [
        #"(?i)(?:^|\b)(?:sk-(?:proj-|ant-)?[a-z0-9_-]{15,}|gh[pousr]_[a-z0-9]{20,}|github_pat_[a-z0-9_]{15,}|AKIA[0-9A-Z]{16}|xox[baprs]-[a-z0-9-]{10,}|eyJ[\w-]{10,}\.[\w-]{8,}\.[\w-]{8,})"#,
        #"(?i)-----BEGIN [\w ]*PRIVATE KEY-----|\bbearer\s+[^\s]{8,}"#,
        #"(?i)(?:api[_-]?key|access[_-]?token|client[_-]?secret|password|passwd|authorization|验证码|登录码|动态口令|密码)[\"']?\s*(?:[:：=]|是|为)\s*[^\s]{3,}"#,
        #"(?i)(?:验证码|校验码|动态码|动态口令|一次性密码|verification code|one.time code|security code|\bOTP\b)[^\d\n]{0,18}\d[\d -]{3,9}"#,
        #"(?i)^(?:[0-9]{4,8})\s*(?:is your|是您的|是你的)"#,
        #"^\d[\d -]{12,22}\d$"#,
    ].compactMap { try? NSRegularExpression(pattern: $0) }
    static func disallow(_ app: String, excluded: Set<String>) -> Bool {
        let key = app.lowercased()
        return known.contains(key) || excluded.contains(key) || key.hasPrefix("com.agilebits.onepassword")
            || key.hasPrefix("com.1password.")
    }
    static func hidden(_ raw: [String]) -> Bool { raw.contains { skipTypes.contains($0.lowercased()) } }
    static func sensitive(_ s: String, skipDigits: Bool) -> Bool {
        let str = s.trimmed
        if skipDigits && (4...8).contains(str.count) && str.allSatisfy(\.isNumber) { return true }
        let range = NSRange(str.startIndex..., in: str)
        return patterns.contains { $0.firstMatch(in: str, range: range) != nil }
    }
}
