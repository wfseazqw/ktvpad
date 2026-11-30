import Foundation

/// 听歌模式可以选的三个曲库。歌的 bvid 前缀跟着源换，跨源的歌 id 互不认错：
/// 网易 `ne:<歌曲 id>`、酷我 `kw:<音乐 id>`、B 站就是原本的 BV 号（不带前缀）
enum ListenSourceKind: String, CaseIterable, Identifiable {
    case netease = "ne"
    case kuwo = "kw"
    case bili = "bv"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .netease: return "网易云"
        case .kuwo: return "酷我"
        case .bili: return "B 站"
        }
    }

    var prefix: String {
        switch self {
        case .netease: return "ne:"
        case .kuwo: return "kw:"
        case .bili: return ""
        }
    }
}

/// 2 号楼（听歌）自己的歌源：网易云 / 酷我 / B 站，设置里选一个。
///
/// 跟 1 号楼（K歌）彻底分开：搜索走选定曲库的公开接口，取流走各自的直链，
/// 时长口径按听歌自己的规矩（单曲 ≤ 15 分钟），缓存只用听歌自己的 ListenListCache。
///
/// 网易有一批歌（版权受限）外链只给三四十秒的试听片段：拿不到「整首」的，直接判为不可播，
/// 列表里就不出现，避免出现“点了加载、放几秒就停”的情况。
final class ListenSource {
    static let shared = ListenSource()

    /// 听歌自己的 id 命名空间：B 站 bvid 不可能带这个前缀，两边的歌不会互相认错
    static let prefix = "ne:"

    /// 音源设置：ktv.listen.source，默认网易云
    static let keySource = "ktv.listen.source"

    static var current: ListenSourceKind {
        get { ListenSourceKind(rawValue: UserDefaults.standard.string(forKey: keySource) ?? "ne") ?? .netease }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: keySource) }
    }

    /// 各源的 Referer（取流时塞进 AVURLAsset 的头）
    static func headerReferer(_ kind: ListenSourceKind) -> String {
        switch kind {
        case .netease: return ListenSource.referer
        case .kuwo: return "https://www.kuwo.cn/"
        case .bili: return "https://www.bilibili.com/"
        }
    }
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

    /// 这首歌是哪个曲库来的（看 bvid 前缀；不带前缀的一律当 B 站的 BV 号）
    func kind(of bvid: String) -> ListenSourceKind {
        if bvid.hasPrefix("ne:") { return .netease }
        if bvid.hasPrefix("kw:") { return .kuwo }
        return .bili
    }

    /// 这个 bvid 是不是“当前选的音源”的歌：切源之后，旧源的歌不进队列 / 收藏 / 最近
    func isMine(_ bvid: String) -> Bool { kind(of: bvid) == ListenSource.current }

    /// 剥掉前缀，拿源里的原 id（B 站的 bvid 直接用，不走这里）
    func rid(of bvid: String) -> String? {
        for p in ["ne:", "kw:"] where bvid.hasPrefix(p) {
            let r = String(bvid.dropFirst(p.count))
            return r.isEmpty ? nil : r
        }
        return nil
    }

    // MARK: - 搜索

    /// 一次取一批：网易 100 条（接口上限）、酷我 60 条、B 站连取 3 页（每页 20）
    func search(keyword: String, page: Int, size: Int = 30) async throws -> [Song] {
        let kw = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !kw.isEmpty else { return [] }
        switch ListenSource.current {
        case .netease: return try await searchNetease(kw, page: page, size: max(size, 100))
        case .kuwo: return try await searchKuwo(kw, page: page, size: 60)
        case .bili: return try await searchBili(kw, page: page)
        }
    }

    // 网易：cloudsearch，一次给一页
    private func searchNetease(_ kw: String, page: Int, size: Int) async throws -> [Song] {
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

    // 酷我：老搜索接口回的是一段带单引号的伪 JSON，只能按字段自己抠
    private func searchKuwo(_ kw: String, page: Int, size: Int) async throws -> [Song] {
        guard var comp = URLComponents(string: "https://search.kuwo.cn/r.s") else {
            throw ListenError.badData
        }
        comp.queryItems = [
            URLQueryItem(name: "all", value: kw),
            URLQueryItem(name: "ft", value: "music"),
            URLQueryItem(name: "client", value: "kt"),
            URLQueryItem(name: "pn", value: String(max(0, page - 1))),
            URLQueryItem(name: "rn", value: String(size)),
            URLQueryItem(name: "rformat", value: "json"),
            URLQueryItem(name: "encoding", value: "utf8")
        ]
        guard let url = comp.url else { throw ListenError.badData }
        let data = try await get(url, referer: "https://www.kuwo.cn/")
        let text = String(data: data, encoding: .utf8) ?? ""
        guard !text.isEmpty else { throw ListenError.badData }

        var seen = Set<String>()
        var out: [Song] = []
        for chunk in text.components(separatedBy: "{'AARTIST'") {
            guard let rid = tag(chunk, "DC_TARGETID"), !rid.isEmpty,
                  let name = tag(chunk, "NAME"), !name.isEmpty else { continue }
            let title = clean(name)
            guard !title.isEmpty else { continue }
            // 听歌只听原唱：伴奏 / 纯音乐 / KTV 版一律不进来
            if Song.looksLikeAccompaniment(title) || title.lowercased().contains("ktv") { continue }

            let secs = Int(tag(chunk, "DURATION") ?? "") ?? 0
            guard secs >= ListenSource.minSeconds, secs <= ListenSource.maxSeconds else { continue }

            let artist = clean(tag(chunk, "ARTIST") ?? "")
            let key = title.lowercased() + "|" + artist.lowercased()
            guard !seen.contains(key) else { continue }
            seen.insert(key)

            var cover = tag(chunk, "PICPATH") ?? ""
            if !cover.hasPrefix("http") { cover = "" }   // 空的一般是没封面，宁可不显示也不给错图

            out.append(Song(bvid: "kw:" + rid,
                            title: title,
                            author: artist,
                            duration: ListenSource.timeText(secs),
                            cover: cover))
        }
        return out
    }

    // B 站：跟 1 号楼共用那套搜索。一页只给 20 条、筛完还剩十来条，所以一次连取 3 页凑够一批
    private func searchBili(_ kw: String, page: Int) async throws -> [Song] {
        var seen = Set<String>()
        var out: [Song] = []
        for step in 0..<3 {
            let list: [Song]
            do {
                list = try await BiliService.shared.search(keyword: kw, page: page + step)
            } catch {
                // 后面几页挂了不影响前面已经拿到的
                if out.isEmpty { throw error }
                break
            }
            for s in list {
                let secs = s.seconds
                guard secs >= ListenSource.minSeconds, secs <= ListenSource.maxSeconds else { continue }
                if Song.looksLikeAccompaniment(s.title) { continue }
                let key = s.title.lowercased() + "|" + s.author.lowercased()
                guard !seen.contains(key) else { continue }
                seen.insert(key)
                out.append(s)
            }
        }
        return out
    }

    /// 酷我那套伪 JSON 抠一个字段：'KEY':'value'
    private func tag(_ raw: String, _ key: String) -> String? {
        guard let r = raw.range(of: "'\(key)':'") else { return nil }
        let start = r.upperBound
        guard let end = raw[start...].firstIndex(of: "'") else { return nil }
        return String(raw[start..<end])
    }

    /// 只留下“能整首放”的歌：拿不到整首、只有试听的一律剔掉
    /// B 站的歌不在这里核（每条都要多打两个接口，太慢），取流那一步失败会自动跳下一首
    func playable(_ songs: [Song], concurrency: Int = 8) async -> [Song] {
        guard !songs.isEmpty else { return [] }
        if ListenSource.current == .bili { return songs }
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
        switch kind(of: song.bvid) {
        case .netease: return try await neteaseStream(song, rid: rid)
        case .kuwo: return try await kuwoStream(song, rid: rid)
        case .bili: throw ListenError.noStream   // B 站走 BiliService，不走这里
        }
    }

    /// 网易：外链跳到 http 的 CDN 地址，自己换成 https 再核一遍是不是整首
    private func neteaseStream(_ song: Song, rid: String) async throws -> URL {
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

    /// 酷我：anti.s 直接回一段纯文本的 mp3 地址（本来就是 https）
    /// 注意走 https：App 没开明文 HTTP 许可（ATS），用 http 请求会被系统直接拦掉，
    /// 结果就是每首取流都失败、整份列表被校验剔空。
    private func kuwoStream(_ song: Song, rid: String) async throws -> URL {
        guard let api = URL(string: "https://antiserver.kuwo.cn/anti.s?type=convert_url&format=mp3&response=url&rid=MUSIC_\(rid)") else {
            throw ListenError.badData
        }
        let data = try await get(api, referer: "https://www.kuwo.cn/")
        let text = (String(data: data, encoding: .utf8) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.hasPrefix("http"), let raw = URL(string: text) else { throw ListenError.noStream }

        var target = raw
        if target.scheme == "http", var c = URLComponents(url: target, resolvingAgainstBaseURL: false) {
            c.scheme = "https"
            if let u = c.url { target = u }
        }
        guard target.scheme == "https" else { throw ListenError.noStream }

        let final = try await head(target, session: URLSession.shared)
        guard (200..<300).contains(final.statusCode) else { throw ListenError.noStream }
        let type = (final.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
        guard type.contains("audio") || type.contains("octet-stream") else { throw ListenError.noStream }
        // 酷我偶尔给的是片段：按码率判一下，太小的当试听
        let bytes = Int(final.value(forHTTPHeaderField: "Content-Length") ?? "") ?? 0
        let secs = Double(max(song.seconds, 1))
        if bytes > 0, Double(bytes) / secs < 6000 { throw ListenError.previewOnly }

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

    private func get(_ url: URL, referer: String = ListenSource.referer) async throws -> Data {
        var req = URLRequest(url: url)
        req.setValue(ua, forHTTPHeaderField: "User-Agent")
        req.setValue(referer, forHTTPHeaderField: "Referer")
        req.timeoutInterval = 15
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw ListenError.badData
        }
        return data
    }
}
