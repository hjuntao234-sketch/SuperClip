import CryptoKit
import Foundation
import Security

enum Retention: String {
    case session, week
    var label: String { self == .week ? "本机保留 7 天" : "仅本次运行" }
}
private struct Manifest: Codable {
    let version: Int
    var entries: [HistoryItem]
}
enum LocalKey {
    static func fetch(create: Bool) throws -> SymmetricKey {
        let tag: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "io.github.hjuntao234-sketch.superclip.storage",
            kSecAttrAccount as String: "clipboard-history-key-v1",
            kSecAttrSynchronizable as String: false,
        ]
        var query = tag
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let code = SecItemCopyMatching(query as CFDictionary, &item)
        if code == errSecSuccess, let data = item as? Data, data.count == 32 {
            return SymmetricKey(data: data)
        }
        guard code == errSecItemNotFound, create else { throw ClipError("本机钥匙串暂时无法提供密钥。原历史保持不变。") }
        let key = SymmetricKey(size: .bits256)
        var createQuery = tag
        createQuery[kSecAttrLabel as String] = "超级剪贴板 · 本机历史"
        createQuery[kSecValueData as String] = key.withUnsafeBytes { Data($0) }
        createQuery[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let status = SecItemAdd(createQuery as CFDictionary, nil)
        if status == errSecDuplicateItem { return try fetch(create: false) }
        guard status == errSecSuccess else { throw ClipError("无法在本机钥匙串保存密钥。仍可选择仅本次运行。") }
        return key
    }
}

final class Vault {
    let root: URL
    let key: SymmetricKey
    let fm = FileManager.default
    var index: URL { root.appendingPathComponent("history.v1") }
    let q = DispatchQueue(label: "io.github.hjuntao234-sketch.superclip.vault", qos: .utility)
    var onError: ((Error) -> Void)?
    var generation = 0
    private var pending: DispatchWorkItem?
    static func local() throws -> Vault {
        #if CLIP_TEST
            throw ClipError("测试不能访问你的钥匙串")
        #else
            let root = try FileManager.default.url(
                for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
            ).appendingPathComponent("io.github.hjuntao234-sketch.superclip/Local", isDirectory: true)
            let exists = FileManager.default.fileExists(
                atPath: root.appendingPathComponent("history.v1").path)
            let key = try LocalKey.fetch(create: !exists)
            return try Vault(folder: root, key: key)
        #endif
    }
    init(folder: URL, key: SymmetricKey) throws {
        self.root = folder
        self.key = key
        try fm.createDirectory(
            at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var u = folder
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try? u.setResourceValues(flags)
    }
    private func blob(_ id: UUID) -> URL { root.appendingPathComponent(id.uuidString + ".payload") }
    private func seal<T: Encodable>(_ object: T, name: String, to url: URL) throws {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let data = try encoder.encode(object)
        guard let out = try AES.GCM.seal(data, using: key, authenticating: Data(name.utf8)).combined else {
            throw ClipError("无法保存历史")
        }
        try out.write(to: url, options: .atomic)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
    private func read<T: Decodable>(_ t: T.Type, name: String, at url: URL) throws -> T {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        let box = try AES.GCM.SealedBox(combined: data)
        let bytes = try AES.GCM.open(box, using: key, authenticating: Data(name.utf8))
        return try PropertyListDecoder().decode(t, from: bytes)
    }
    func load(now: Date = Date()) throws -> [HistoryItem] {
        if !fm.fileExists(atPath: index.path) { return [] }
        let manifest = try read(Manifest.self, name: "superclip.v1", at: index)
        guard manifest.version == 1, manifest.entries.count <= ClipLibrary.maxItems else {
            throw ClipError("历史版本或容量不匹配")
        }
        var items = [HistoryItem]()
        for var entry in manifest.entries {
            if !entry.favorite && now.timeIntervalSince(entry.time) >= ClipLibrary.age { continue }
            entry.payload = try read(Payload.self, name: entry.id.uuidString, at: blob(entry.id))
            items.append(entry)
        }
        return items
    }
    private func sweep(keeping: Set<String>) throws {
        let children = try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        for url in children where url.pathExtension == "payload" && !keeping.contains(url.lastPathComponent) {
            if UUID(uuidString: url.deletingPathExtension().lastPathComponent) != nil {
                try fm.removeItem(at: url)
            }
        }
    }
    func saveNow(_ history: [HistoryItem]) throws {
        var rows = [HistoryItem]()
        var valid = Set<String>()
        for var entry in history {
            let url = blob(entry.id)
            valid.insert(url.lastPathComponent)
            if !fm.fileExists(atPath: url.path) {
                try seal(entry.payload, name: entry.id.uuidString, to: url)
            }
            entry.payload = .plain("")
            rows.append(entry)
        }
        try seal(Manifest(version: 1, entries: rows), name: "superclip.v1", to: index)
        try sweep(keeping: valid)
    }
    func schedule(_ values: [HistoryItem]) {
        pending?.cancel()
        generation += 1
        let version = generation
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            do { try self.saveNow(values) } catch {
                DispatchQueue.main.async {
                    if version == self.generation { self.onError?(error) }
                }
            }
        }
        pending = work
        q.asyncAfter(deadline: .now() + 0.35, execute: work)
    }
    func flush(_ history: [HistoryItem]) throws {
        generation += 1
        pending?.cancel()
        pending = nil
        try q.sync { try self.saveNow(history) }
    }
    func purge() throws {
        generation += 1
        pending?.cancel()
        pending = nil
        try q.sync {
            if fm.fileExists(atPath: index.path) { try fm.removeItem(at: index) }
            try self.sweep(keeping: [])
        }
    }
}
