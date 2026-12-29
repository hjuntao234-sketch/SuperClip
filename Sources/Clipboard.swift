import AppKit
import ImageIO
import UniformTypeIdentifiers

enum SkipReason: String {
    case privateItem = "已跳过隐私内容"
    case ignored = "已忽略来源应用"
    case unsupported = "暂不支持这种格式"
    case tooLarge = "内容超出单条容量限制"
    case denied = "系统未允许访问剪贴板"
    case empty = "剪贴板为空"
}

enum ClipboardRead {
    case clip(Payload)
    case image(Data)
    case skip(SkipReason)
    func decoded() -> Self {
        if case .image(let bytes) = self { return ImageTools.convert(bytes) }
        return self
    }
}
enum ImageTools {
    static func convert(_ bytes: Data) -> ClipboardRead {
        guard bytes.count <= 110 * 1024 * 1024 else { return .skip(.tooLarge) }
        guard let source = CGImageSourceCreateWithData(bytes as CFData, nil),
            let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let w = info[kCGImagePropertyPixelWidth] as? Int,
            let h = info[kCGImagePropertyPixelHeight] as? Int,
            w > 0, h > 0, w < 50000, h < 50000
        else { return .skip(.unsupported) }
        guard w * h <= 32_000_000 else { return .skip(.tooLarge) }
        let png: Data
        var width = w
        var height = h
        if (CGImageSourceGetType(source) as String?) == UTType.png.identifier
            && (info[kCGImagePropertyOrientation] as? Int ?? 1) == 1
        {
            png = bytes
        } else {
            let props: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: max(w, h),
                kCGImageSourceCreateThumbnailWithTransform: true,
            ]
            guard let bitmap = CGImageSourceCreateThumbnailAtIndex(source, 0, props as CFDictionary) else {
                return .skip(.unsupported)
            }
            width = bitmap.width
            height = bitmap.height
            let buffer = NSMutableData()
            guard
                let dest = CGImageDestinationCreateWithData(
                    buffer as CFMutableData, UTType.png.identifier as CFString, 1, nil)
            else { return .skip(.unsupported) }
            CGImageDestinationAddImage(dest, bitmap, nil)
            guard CGImageDestinationFinalize(dest) else { return .skip(.unsupported) }
            png = buffer as Data
        }
        if png.count > 16 * 1024 * 1024 { return .skip(.tooLarge) }
        return .clip(.png(png, width: width, height: height))
    }
    static func thumb(_ data: Data, side: Int) -> NSImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let d: [CFString: Any] = [
            kCGImageSourceThumbnailMaxPixelSize: side, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceCreateThumbnailFromImageAlways: true,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, d as CFDictionary) else {
            return nil
        }
        return NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
    }
}

enum PasteboardBridge {
    static let oldFiles = NSPasteboard.PasteboardType("NSFilenamesPboardType")
    static let own = NSPasteboard.PasteboardType("io.github.hjuntao234-sketch.superclip.recalled")
    static let origin = NSPasteboard.PasteboardType("org.nspasteboard.source")
    static let images: [NSPasteboard.PasteboardType] = [
        .png, .tiff, .init("public.jpeg"), .init("public.heic"), .init("com.compuserve.gif"),
    ]
    static func read(_ board: NSPasteboard, source: SourceApp, excluded: Set<String>, skipDigits: Bool)
        -> ClipboardRead
    {
        if PrivateFilter.disallow(source.id, excluded: excluded) { return .skip(.ignored) }
        if #available(macOS 15.4, *), board.accessBehavior == .alwaysDeny { return .skip(.denied) }
        guard let list = board.types, !list.isEmpty else { return .skip(.empty) }
        if PrivateFilter.hidden(list.map(\.rawValue)) || list.contains(own) { return .skip(.privateItem) }
        if list.contains(origin), let declared = board.string(forType: origin),
            PrivateFilter.disallow(declared, excluded: excluded)
        {
            return .skip(.ignored)
        }
        if let items = board.pasteboardItems, items.count > 1,
            items.contains(where: { PrivateFilter.hidden($0.types.map(\.rawValue)) })
        {
            return .skip(.privateItem)
        }
        if list.contains(.fileURL) || list.contains(oldFiles) {
            let raw = board.pasteboardItems?.compactMap { $0.string(forType: .fileURL) } ?? []
            var paths = raw.compactMap { value -> String? in
                guard let url = URL(string: value), url.isFileURL,
                    (url.host ?? "").isEmpty || url.host == "localhost"
                else { return nil }
                return url.path
            }
            if !raw.isEmpty && paths.count != raw.count { return .skip(.unsupported) }
            if paths.isEmpty, let old = board.propertyList(forType: oldFiles) as? [String] {
                guard old.allSatisfy({ $0.hasPrefix("/") }) else { return .skip(.unsupported) }
                paths = old
            }
            guard !paths.isEmpty else { return .skip(.unsupported) }
            guard paths.count <= 500 && paths.reduce(0, { $0 + $1.utf8.count }) < 1024 * 1024 else {
                return .skip(.tooLarge)
            }
            return .clip(.files(paths))
        }
        if list.contains(.string), let text = board.string(forType: .string), !text.trimmed.isEmpty {
            if text.utf8.count > 1024 * 1024 { return .skip(.tooLarge) }
            if PrivateFilter.sensitive(text, skipDigits: skipDigits) { return .skip(.privateItem) }
            func small(_ type: NSPasteboard.PasteboardType) -> Data? {
                guard list.contains(type), let d = board.data(forType: type), d.count < 1024 * 1024 else {
                    return nil
                }
                return d
            }
            return .clip(.text(text, rtf: small(.rtf), html: small(.html)))
        }
        if let type = images.first(where: list.contains), let data = board.data(forType: type) {
            return data.count > 110 * 1024 * 1024 ? .skip(.tooLarge) : .image(data)
        }
        if list.contains(.URL), let str = board.string(forType: .URL), str.utf8.count < 1024 * 1024,
            !PrivateFilter.sensitive(str, skipDigits: skipDigits)
        {
            return .clip(.plain(str))
        }
        return .skip(.unsupported)
    }
    static func write(_ payload: Payload, to board: NSPasteboard, plain: Bool = false) throws {
        var seq = [NSPasteboardWriting]()
        switch payload {
        case .text(let s, let r, let h):
            let item = NSPasteboardItem()
            guard item.setString(s, forType: .string) else { throw ClipError("文字暂时无法复制") }
            if !plain {
                if let r { _ = item.setData(r, forType: .rtf) }
                if let h { _ = item.setData(h, forType: .html) }
            }
            item.setString("1", forType: own)
            seq = [item]
        case .png(let d, let w, let h):
            let item = NSPasteboardItem()
            guard item.setData(d, forType: .png) else { throw ClipError("图片无法复制") }
            if w * h <= 10_000_000, let rep = NSBitmapImageRep(data: d), let tiff = rep.tiffRepresentation {
                item.setData(tiff, forType: .tiff)
            }
            item.setString("1", forType: own)
            seq = [item]
        case .files(let paths):
            if plain {
                return try write(.plain(paths.joined(separator: "\n")), to: board)
            }
            let missing = paths.filter { (try? FileManager.default.attributesOfItem(atPath: $0)) == nil }
            if !missing.isEmpty { throw ClipError("有 \(missing.count) 项无法访问，请检查原位置") }
            seq = paths.map { URL(fileURLWithPath: $0) as NSURL }
        }
        guard !seq.isEmpty else { throw ClipError("没有可复制的内容") }
        board.prepareForNewContents(with: .currentHostOnly)
        guard board.writeObjects(seq) else { throw ClipError("系统剪贴板写入失败") }
    }
}

// Reads only after opt-in and only when the system change counter has advanced.
// Resuming or changing the filter establishes a fresh baseline.
final class Recorder {
    private let board: NSPasteboard
    private var lastCount = 0
    private var accepted: String?
    func acceptedText(revision: Int) -> String? {
        guard active && revision == lastCount && board.changeCount == revision else { return nil }
        return accepted
    }
    private var tick: Timer?
    private var epoch = 0
    private var retries = 0
    private var busy = false
    private var pendingImageBytes = 0
    private let decodeQueue = DispatchQueue(
        label: "io.github.hjuntao234-sketch.superclip.decode", qos: .userInitiated)
    private(set) var active = false
    var source: () -> SourceApp = { .unknown }
    var skipDigits = true
    var excluded = Set<String>()
    var receive: ((ClipboardRead, SourceApp, Date, Int) -> Void)?
    var series = 0
    var boardChange: Int { board.changeCount }
    init(_ board: NSPasteboard) { self.board = board }
    func resume(poll: Bool = true) {
        pause()
        lastCount = board.changeCount
        active = true
        retries = 0
        guard poll else { return }
        let t = Timer(timeInterval: 0.14, repeats: true) { [weak self] _ in self?.observe() }
        t.tolerance = 0.024
        RunLoop.main.add(t, forMode: .common)
        tick = t
    }
    func pause() {
        active = false
        epoch += 1
        accepted = nil
        tick?.invalidate()
        tick = nil
    }
    func observe() {
        guard active && !busy else { return }
        let count = board.changeCount
        guard count != lastCount else { return }
        busy = true
        defer { busy = false }
        let currentEpoch = epoch
        let token = series
        let sender = source()
        let date = Date()
        let read = PasteboardBridge.read(board, source: sender, excluded: excluded, skipDigits: skipDigits)
        guard active && currentEpoch == epoch && count == board.changeCount else { return }
        if case .skip(.empty) = read, retries < 1 {
            retries += 1
            return
        }
        retries = 0
        lastCount = count
        if case .clip(.text(let value, _, _)) = read { accepted = value } else { accepted = nil }
        var rawBytes = 0
        if case .image(let data) = read {
            if pendingImageBytes + data.count > 135 * 1024 * 1024 {
                receive?(.skip(.tooLarge), sender, date, token)
                return
            }
            rawBytes = data.count
            pendingImageBytes += rawBytes
        }
        let bytes = rawBytes
        decodeQueue.async { [weak self] in
            let result = autoreleasepool { read.decoded() }
            DispatchQueue.main.async {
                guard let self else { return }
                self.pendingImageBytes = max(0, self.pendingImageBytes - bytes)
                guard self.active && currentEpoch == self.epoch else { return }
                self.receive?(result, sender, date, token)
            }
        }
    }
    func drain(_ completion: @escaping () -> Void) {
        decodeQueue.async { DispatchQueue.main.async { completion() } }
    }
    func restore(_ value: Payload, plain: Bool = false) throws {
        guard !busy else { throw ClipError("请先确认系统访问提示") }
        try PasteboardBridge.write(value, to: board, plain: plain)
        lastCount = board.changeCount
        accepted = nil
        if active, case .text(let s, _, _) = value { accepted = s }
    }
    deinit { tick?.invalidate() }
}
