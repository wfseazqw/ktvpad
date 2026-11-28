import Foundation

/// 2 号楼（听歌）自己的歌源：网易云音乐。
///
/// 跟 1 号楼（K歌）彻底分开：搜索走网易的 cloudsearch，取流走网易的公开外链，
/// 时长口径按听歌自己的规矩（单曲 ≤ 15 分钟），缓存只用听歌自己的 ListenListCache。
/// B 站那套（BiliService / SearchCache）是 1 号楼的，这里一概不碰。
///
/// 网易有一批歌（版权受限）外链只给三四十秒的试听片段：拿不到「整首」的，直接判为不可播，
/// 列表里就不出现，避免出现“点了加载、放几秒就停”的情况。
final class ListenSource {
    static let shared = ListenSource()

    /// 听歌自己的 id 命名空间：B 站 bvid 不可能带这个前缀，两边的歌不会互相认错
    static let prefix = "ne:"
    /// 单曲上限 15 分钟：超过的不进听歌列表
    static let maxSeconds = 15 * 60
    /// 太短的片段（十几秒的剪辑）也不要
    static let minSeconds = 30
    /// 整首 mp3 的实际码率约 128kbps（16000 B/s）；低于这个数就说明是试听片段
    static let fullBytesPerSecond: Double = 10000

    static let userAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_2 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.2 Mobile Safari/604.1"
    static let referer = "https://music.163.com/"

    enum ListenError: LocalizedError {
        case badData
        case noStream
        case previewOnly

        var errorDescription: String? {
            switch self {
            case .badData: return "听歌源返回的数据不对"
            case .noStream: return "这首没取到可播的音频地址"
            case .previewOnly: return "这首只有试听片段，整首放不了"
            }
        }
    }

    private let ua = ListenSource.userAgent

    /// 已经核实过、可以直接播的直链（列表核验时就顺手存下，点播时不用再问一遍）
    private struct Resolved {
        let url: URL
        let at: Date
    }
    private var cache: [String: Resolved] = [:]
    private var cacheLock = NSLock()
    /// 直链有效期保守按 10 分钟算，过期重新解析
    private let cacheTTL: TimeInterval = 600

    /// 不跟 302：网易外链先回一个到 http CDN 的跳转，我们要自己拿到那个地址改成 https
    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    private lazy var noRedirectSession: URLSession = {
        URLSession(configuration: .ephemeral, delegate: NoRedirect(), delegateQueue: nil)
    }()

    /// 这个 bvid 是不是听歌自己的
    func isMine(_ bvid: String) -> Bool { bvid.hasPrefix(ListenSource.prefix) }

    func rid(of bvid: String) -> String? {
        guard isMine(bvid) else { return nil }
        let r = String(bvid.dropFirst(ListenSource.prefix.count))
        return r.isEmpty ? nil : r
    }

    // MARK: - 搜索

    func search(keyword: String, page: Int, size: Int = 30) async throws -> [Song] {
        let kw = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !kw.isEmpty else { return [] }
        guard var comp = URLComponents(string: "https://music.163.com/api/cloudsearch/pc") else {
            throw ListenError.badData
        }
        comp.queryItems = [
            URLQueryItem(name: "s", value: kw),
            URLQueryItem(name: "type", value: "1"),
            URLQueryItem(name: "limit", value: String(size)),
            URLQueryItem(name: "offset", value: String(max(0, page - 1) * size))
        ]
        guard let url = comp.url else { throw ListenError.badData }
        let data = try await get(url)
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let result = obj["result"] as? [String: Any],
              let items = result["songs"] as? [[String: Any]] else {
            throw ListenError.badData
        }

        var seen = Set<String>()
        var out: [Song] = []
        for it in items {
            let num = (it["id"] as? NSNumber)?.intValue ?? 0
            guard num > 0 else { continue }
            let title = clean((it["name"] as? String) ?? "")
            guard !title.isEmpty else { continue }

            // 2 号楼只听原唱：伴奏 / 纯音乐 / 消音 / KTV 伴奏 一律不进来，那些是 1 号楼的活
            if Song.looksLikeAccompaniment(title) || title.lowercased().contains("ktv") { continue }

            let ms = (it["dt"] as? NSNumber)?.intValue ?? 0
            let secs = ms / 1000
            guard secs >= ListenSource.minSeconds, secs <= ListenSource.maxSeconds else { continue }

            let artist = artistName(it)
            let key = title.lowercased() + "|" + artist.lowercased()
            guard !seen.contains(key) else { continue }
            seen.insert(key)

            out.append(Song(bvid: ListenSource.prefix + String(num),
                            title: title,
                            author: artist,
                            duration: ListenSource.timeText(secs),
                            cover: coverURL(from: it)))
        }
        return out
    }

    /// 只留下“能整首放”的歌：拿不到整首、只有试听的一律剔掉
    func playable(_ songs: [Song], concurrency: Int = 8) async -> [Song] {
        guard !songs.isEmpty else { return [] }
        var out: [Song] = []
        var index = 0
        let total = songs.count
        while index < total {
            let end = min(index + concurrency, total)
            let chunk = Array(songs[index..<end])
            let kept = await withTaskGroup(of: (Int, Song?).self) { group -> [(Int, Song?)] in
                for (offset, song) in chunk.enumerated() {
                    group.addTask {
                        let ok = (try? await ListenSource.shared.streamURL(for: song)) != nil
                        return (index + offset, ok ? song : nil)
                    }
                }
                var got: [(Int, Song?)] = []
                for await item in group { got.append(item) }
                return got
            }
            for (_, song) in kept.sorted(by: { $0.0 < $1.0 }) {
                if let s = song { out.append(s) }
            }
            index = end
        }
        return out
    }

    // MARK: - 取流

    /// 取可播的整首 mp3 直链（https）。拿不到整首就抛 .previewOnly
    func streamURL(for song: Song) async throws -> URL {
        if let c = cachedURL(for: song.bvid), Date().timeIntervalSince(c.at) < cacheTTL {
            return c.url
        }
        guard let rid = rid(of: song.bvid) else { throw ListenError.badData }
        guard var comp = URLComponents(string: "https://music.163.com/song/media/outer/url") else {
            throw ListenError.badData
        }
        comp.queryItems = [URLQueryItem(name: "id", value: rid + ".mp3")]
        guard let outer = comp.url else { throw ListenError.badData }

        let redirect = try await head(outer, session: noRedirectSession)
        guard redirect.statusCode == 301 || redirect.statusCode == 302,
              let loc = redirect.value(forHTTPHeaderField: "Location"),
              var target = URL(string: loc) else {
            throw ListenError.noStream
        }
        // 网易给的是 http://m*.music.126.net/...：同一条路径 https 也能取，改成 https 交给 AVPlayer
        if target.scheme == "http", var c = URLComponents(url: target, resolvingAgainstBaseURL: false) {
            c.scheme = "https"
            if let u = c.url { target = u }
        }
        guard target.scheme == "https" else { throw ListenError.noStream }

        let final = try await head(target, session: URLSession.shared)
        guard (200..<300).contains(final.statusCode) else { throw ListenError.noStream }
        let type = (final.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
        guard type.contains("audio") else { throw ListenError.noStream }
        let bytes = Int(final.value(forHTTPHeaderField: "Content-Length") ?? "") ?? 0
        let secs = Double(max(song.seconds, 1))
        guard bytes > 0, Double(bytes) / secs >= ListenSource.fullBytesPerSecond else {
            throw ListenError.previewOnly
        }

        store(url: target, for: song.bvid)
        return target
    }

    private func cachedURL(for bvid: String) -> Resolved? {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        return cache[bvid]
    }

    private func store(url: URL, for bvid: String) {
        cacheLock.lock()
        cache[bvid] = Resolved(url: url, at: Date())
        cacheLock.unlock()
    }

    private struct HeadResult {
        let statusCode: Int
        let headers: [AnyHashable: Any]
        func value(forHTTPHeaderField name: String) -> String? { headers[name] as? String }
    }

    private func head(_ url: URL, session: URLSession) async throws -> HeadResult {
        var req = URLRequest(url: url)
        req.httpMethod = "HEAD"
        req.timeoutInterval = 12
        req.setValue(ua, forHTTPHeaderField: "User-Agent")
        req.setValue(ListenSource.referer, forHTTPHeaderField: "Referer")
        let (_, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse else { throw ListenError.badData }
        return HeadResult(statusCode: http.statusCode, headers: http.allHeaderFields)
    }

    // MARK: - 小工具

    static func timeText(_ seconds: Int) -> String {
        let m = seconds / 60
        let s = seconds % 60
        return String(format: "%d:%02d", m, s)
    }

    private func artistName(_ it: [String: Any]) -> String {
        if let ar = it["ar"] as? [[String: Any]], let first = ar.first {
            return clean((first["name"] as? String) ?? "")
        }
        if let artists = it["artists"] as? [[String: Any]], let first = artists.first {
            return clean((first["name"] as? String) ?? "")
        }
        return ""
    }

    private func coverURL(from it: [String: Any]) -> String {
        var pic = ""
        if let al = it["al"] as? [String: Any] {
            pic = (al["picUrl"] as? String) ?? ""
        }
        if pic.isEmpty, let album = it["album"] as? [String: Any] {
            pic = (album["picUrl"] as? String) ?? ""
        }
        guard !pic.isEmpty else { return "" }
        if pic.hasPrefix("http://") { pic = "https://" + pic.dropFirst(7) }
        if pic.hasPrefix("https://") { return pic + "?param=300y300" }
        return pic
    }

    private func clean(_ raw: String) -> String {
        var t = raw
        for (k, v) in ["&nbsp;": " ", "&amp;": "&", "&quot;": "\"", "&#39;": "'", "&lt;": "<", "&gt;": ">"] {
            t = t.replacingOccurrences(of: k, with: v)
        }
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func get(_ url: URL) async throws -> Data {
        var req = URLRequest(url: url)
        req.setValue(ua, forHTTPHeaderField: "User-Agent")
        req.setValue(ListenSource.referer, forHTTPHeaderField: "Referer")
        req.timeoutInterval = 15
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw ListenError.badData
        }
        return data
    }
}
