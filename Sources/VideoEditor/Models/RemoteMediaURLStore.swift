import Foundation

/// 记住 AI 生成文件下载前的原始网址。
///
/// Seedance 的参考视频只收公网网址（官方文档：视频 URL / 素材 ID，不收 Base64），
/// 本地文件发不过去。AI 生成的视频本来就有网址（一般 24 小时内有效），
/// 下载时把「本地路径 → 原始网址」记下来，之后拿它当参考就直接发网址。
final class RemoteMediaURLStore {
    static let shared = RemoteMediaURLStore()

    /// 原始网址按 24 小时有效算，留一小时余量
    static let validity: TimeInterval = 23 * 3600

    private struct Entry: Codable {
        var path: String
        var url: String
        var size: Int64
        var savedAt: Date
    }

    private var entries: [Entry] = []
    private let lock = NSLock()
    private let fileURL: URL

    private init() {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("BlackCat")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        fileURL = dir.appendingPathComponent("remote_media_urls.json")
        if let data = try? Data(contentsOf: fileURL),
           let list = try? JSONDecoder().decode([Entry].self, from: data) {
            entries = list
        }
    }

    private static func fileSize(_ url: URL) -> Int64 {
        ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.int64Value ?? -1
    }

    func record(localURL: URL, remoteURL: String) {
        let size = Self.fileSize(localURL)
        lock.lock()
        entries.removeAll { $0.path == localURL.path || Date().timeIntervalSince($0.savedAt) > Self.validity }
        entries.append(Entry(path: localURL.path, url: remoteURL, size: size, savedAt: Date()))
        let snapshot = entries
        lock.unlock()
        if let data = try? JSONEncoder().encode(snapshot) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }

    /// 还在有效期内的原始网址。路径对不上时（文件被改过名）按文件大小认一次
    func validRemoteURL(for localURL: URL) -> String? {
        let size = Self.fileSize(localURL)
        lock.lock(); defer { lock.unlock() }
        let fresh = entries.filter { Date().timeIntervalSince($0.savedAt) < Self.validity }
        if let e = fresh.last(where: { $0.path == localURL.path }), e.size == size || e.size < 0 {
            return e.url
        }
        if size > 0, let e = fresh.last(where: { $0.size == size }) {
            return e.url
        }
        return nil
    }
}
