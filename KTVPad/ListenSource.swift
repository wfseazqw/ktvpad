import Foundation

/// 2 号楼（听歌）自己的歌源。
///
/// 跟 1 号楼（K歌）彻底分开：搜索走酷我，取流走酷我直链，时长口径按听歌自己的规矩（单曲 ≤ 15 分钟），
/// 缓存只用听歌自己的 ListenListCache。B 站那套（BiliService / SearchCache）是 1 号楼的，这里一概不碰。
final class ListenSource {
    static let shared = ListenSource()

    /// 听歌自己的 id 命名空间：B 站 bvid 不可能带这个前缀，两边的歌不会互相认错
    static let prefix = "kw:"
    /// 单曲上限 15 分钟：超过的不进听歌列表
    static let maxSeconds = 15 * 60
    /// 太短的片段（十几秒的剪辑）也不要
    static let minSeconds = 30

    static let userAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_2 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.2 Mobile Safari/604.1"

    enum ListenError: LocalizedError {
        case badData
        case noStream

        var errorDescription: String? {
            switch self {
            case .badData: return "听歌源返回的数据不对"
            case .noStream: return "这首没取到可播的音频地址"
            }
        }
    }

    private let ua = ListenSource.userAgent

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
        guard var comp = URLComponents(string: "https://search.kuwo.cn/r.s") else { throw ListenError.badData }
        comp.queryItems = [
            URLQueryItem(name: "all", value: kw),
            URLQueryItem(name: "ft", value: "music"),
            URLQueryItem(name: "itemset", value: "web_2013"),
            URLQueryItem(name: "client", value: "kt"),
            URLQueryItem(name: "pn", value: String(max(0, page - 1))),
            URLQueryItem(name: "rn", value: String(size)),
            URLQueryItem(name: "rformat", value: "json"),
            URLQueryItem(name: "encoding", value: "utf8")
        ]
        guard let url = comp.url else { throw ListenError.badData }
        let data = try await get(url)
        let text = String(data: data, encoding: .utf8) ?? ""
        // 酷我这个接口回的是单引号包起来的 JSON，先统一成双引号再解
        guard let obj = try? JSONSerialization.jsonObject(with: Data(text.replacingOccurrences(of: "'", with: "\"").utf8)) as? [String: Any],
              let items = obj["abslist"] as? [[String: Any]] else {
            throw ListenError.badData
        }

        var seen = Set<String>()
        var out: [Song] = []
        for it in items {
            guard let ridRaw = it["MUSICRID"] as? String else { continue }
            let num = ridRaw.replacingOccurrences(of: "MUSIC_", with: "")
            guard !num.isEmpty, Int(num) != nil else { continue }

            let title = clean((it["SONGNAME"] as? String) ?? "")
            guard !title.isEmpty else { continue }

            // 2 号楼只听原唱：伴奏 / 纯音乐 / 消音 / KTV 伴奏 一律不进来，那些是 1 号楼的活
            if Song.looksLikeAccompaniment(title) || title.lowercased().contains("ktv") { continue }

            let secs = Int("\(it["DURATION"] ?? "")") ?? 0
            guard secs >= ListenSource.minSeconds, secs <= ListenSource.maxSeconds else { continue }

            let artist = clean((it["ARTIST"] as? String) ?? "")
            let key = title.lowercased() + "|" + artist.lowercased()
            guard !seen.contains(key) else { continue }
            seen.insert(key)

            out.append(Song(bvid: ListenSource.prefix + num,
                            title: title,
                            author: artist,
                            duration: ListenSource.timeText(secs),
                            cover: coverURL(from: it)))
        }
        return out
    }

    /// 取可播的 mp3 直链（每次播放现取，这种链接有时效，不能存下来下次直接用）
    func streamURL(for song: Song) async throws -> URL {
        guard let rid = rid(of: song.bvid) else { throw ListenError.badData }
        guard var comp = URLComponents(string: "https://antiserver.kuwo.cn/anti.s") else { throw ListenError.badData }
        comp.queryItems = [
            URLQueryItem(name: "type", value: "convert_url"),
            URLQueryItem(name: "format", value: "mp3"),
            URLQueryItem(name: "response", value: "url"),
            URLQueryItem(name: "rid", value: "MUSIC_" + rid)
        ]
        guard let url = comp.url else { throw ListenError.badData }
        let data = try await get(url)
        let text = (String(data: data, encoding: .utf8) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.hasPrefix("http"), let playURL = URL(string: text) else { throw ListenError.noStream }
        return playURL
    }

    // MARK: - 小工具

    static func timeText(_ seconds: Int) -> String {
        let m = seconds / 60
        let s = seconds % 60
        return String(format: "%d:%02d", m, s)
    }

    private func clean(_ raw: String) -> String {
        var t = raw
        for (k, v) in ["&nbsp;": " ", "&amp;": "&", "&quot;": "\"", "&#39;": "'", "&lt;": "<", "&gt;": ">"] {
            t = t.replacingOccurrences(of: k, with: v)
        }
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func coverURL(from it: [String: Any]) -> String {
        guard let p = it["web_albumpic_short"] as? String, !p.isEmpty else { return "" }
        if p.hasPrefix("http") { return p }
        return "https://img2.kuwo.cn/star/albumcover/" + p
    }

    private func get(_ url: URL) async throws -> Data {
        var req = URLRequest(url: url)
        req.setValue(ua, forHTTPHeaderField: "User-Agent")
        req.setValue("https://www.kuwo.cn/", forHTTPHeaderField: "Referer")
        req.timeoutInterval = 15
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw ListenError.badData
        }
        return data
    }
}
