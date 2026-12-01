import Foundation

/// 一句歌词：时间点 + 原文 + 译文（没译文就是空串）
struct LyricLine: Identifiable, Codable, Hashable {
    var id: Int
    var time: Double
    var text: String
    var trans: String
}

/// 听歌的歌词：有现成歌词接口的源直接取（网易），没有的（酷我 / B 站）
/// 就拿「歌名 + 歌手」去网易搜一首，用那首的歌词——总比空白强，也对得上歌。
///
/// 接口回的是一段 LRC 文本，原文在 lrc.lyric，翻译在 tlyric.lyric。
/// 解析成「时间 + 原文 + 译文」之后按时间排序；作词作曲那一类信息行直接丢掉，只留正文。
/// 抓到的歌词落在 Caches/ktv.lyric/<bvid 换成下划线>.json，同一首第二次打开不再联网。
final class ListenLyric {
    static let shared = ListenLyric()

    /// 网易偶尔把同一条接口挂掉，隔一天再试就行；这里只做内存级去重，不做失败重试
    private var memory: [String: [LyricLine]] = [:]
    private var inflight: [String: Task<[LyricLine], Never>] = [:]
    private let lock = NSLock()

    /// bvid 里带冒号（ne: / kw:），落盘时换成下划线
    /// 后缀 v2：旧文件里存的是"酷我歌借来的网易歌词"，改成本源歌词后要让旧缓存失效
    private static func fileKey(_ bvid: String) -> String {
        bvid.replacingOccurrences(of: ":", with: "_") + "_v2"
    }

    /// 内存里已解析好的
    func cached(_ bvid: String) -> [LyricLine]? {
        let key = ListenLyric.fileKey(bvid)
        lock.lock(); defer { lock.unlock() }
        if let m = memory[key] { return m }
        if let disk = readDisk(key), !disk.isEmpty {
            memory[key] = disk
            return disk
        }
        return nil
    }

    /// 拿歌词（同一首歌并发只会发一次请求）；拿不到返回空数组，调用方显示“没有歌词”
    func load(song: Song) async -> [LyricLine] {
        let key = ListenLyric.fileKey(song.bvid)
        if let c = cached(song.bvid) { return c }
        let task: Task<[LyricLine], Never> = {
            lock.lock()
            if let t = inflight[key] { lock.unlock(); return t }
            let t = Task<[LyricLine], Never> { [weak self] in
                guard let self = self else { return [] }
                let out = (try? await self.fetch(song)) ?? []
                if !out.isEmpty { self.remember(key, out) }
                return out
            }
            inflight[key] = t
            lock.unlock()
            return t
        }()
        let lines = await task.value
        lock.lock(); inflight[key] = nil; lock.unlock()
        return lines
    }

    private func remember(_ rid: String, _ lines: [LyricLine]) {
        lock.lock(); memory[rid] = lines; lock.unlock()
        writeDisk(rid, lines)
    }

    // MARK: - 网络

    private func fetch(_ song: Song) async throws -> [LyricLine] {
        switch ListenSource.shared.kind(of: song.bvid) {
        case .netease:
            guard let id = ListenSource.shared.rid(of: song.bvid) else { return [] }
            return try await neteaseLyric(id)
        case .kuwo:
            // 酷我源先用酷我自己的歌词（整秒精度）；取不到再拿歌名 + 歌手去网易借
            guard let id = ListenSource.shared.rid(of: song.bvid) else { return [] }
            let own = try await kuwoLyric(id)
            if !own.isEmpty { return own }
            guard let nid = try await neteaseID(title: song.title, artist: song.author) else { return [] }
            return try await neteaseLyric(nid)
        case .bili:
            // B 站没有可用的歌词接口（字幕要 cid + 登录 Cookie，多数音乐视频也没有字幕）
            // author 是 UP 主不是歌手，带上去反而搜不准，只用歌名
            guard let id = try await neteaseID(title: song.title, artist: "") else { return [] }
            return try await neteaseLyric(id)
        }
    }

    /// 按「歌名 歌手」在网易找最像的那一首
    private func neteaseID(title: String, artist: String) async throws -> String? {
        let q = (artist.isEmpty ? title : title + " " + artist)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty,
              var comp = URLComponents(string: "https://music.163.com/api/cloudsearch/pc") else { return nil }
        comp.queryItems = [
            URLQueryItem(name: "s", value: q),
            URLQueryItem(name: "type", value: "1"),
            URLQueryItem(name: "limit", value: "8"),
            URLQueryItem(name: "offset", value: "0")
        ]
        guard let url = comp.url else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = 15
        req.setValue(ListenSource.userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue(ListenSource.referer, forHTTPHeaderField: "Referer")
        let (data, _) = try await URLSession.shared.data(for: req)
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let result = obj["result"] as? [String: Any],
              let items = result["songs"] as? [[String: Any]] else { return nil }

        // 先找名字能对上的；都对不上就取第一条（歌名+歌手搜出来的第一条一般就是它）
        let norm = ListenLyric.normalizeTitle(title)
        for it in items {
            let name = ListenLyric.normalizeTitle((it["name"] as? String) ?? "")
            if name == norm, let id = it["id"] as? NSNumber, id.intValue > 0 {
                return String(id.intValue)
            }
        }
        for it in items {
            let name = ListenLyric.normalizeTitle((it["name"] as? String) ?? "")
            if !norm.isEmpty, name.contains(norm) || norm.contains(name),
               let id = it["id"] as? NSNumber, id.intValue > 0 {
                return String(id.intValue)
            }
        }
        if let id = items.first?["id"] as? NSNumber, id.intValue > 0 { return String(id.intValue) }
        return nil
    }

    /// 去掉现场版标记、标点和空格，只留能比对的字
    private static func normalizeTitle(_ raw: String) -> String {
        var t = raw.lowercased()
        for k in ["（live）", "(live)", "（live版）", "(live版)", " live", "（官方版）", "（伴奏）"] {
            t = t.replacingOccurrences(of: k, with: "")
        }
        let drop = CharacterSet(charactersIn: " ()（）[]【】·.,，、!！?？~-—《》<>\"'").union(.whitespaces)
        return String(t.unicodeScalars.filter { !drop.contains($0) })
    }

    private func neteaseLyric(_ rid: String) async throws -> [LyricLine] {
        guard var comp = URLComponents(string: "https://music.163.com/api/song/lyric") else { return [] }
        comp.queryItems = [
            URLQueryItem(name: "os", value: "pc"),
            URLQueryItem(name: "id", value: rid),
            URLQueryItem(name: "lv", value: "-1"),
            URLQueryItem(name: "kv", value: "-1"),
            URLQueryItem(name: "tv", value: "-1")
        ]
        guard let url = comp.url else { return [] }
        var req = URLRequest(url: url)
        req.timeoutInterval = 15
        req.setValue(ListenSource.userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue(ListenSource.referer, forHTTPHeaderField: "Referer")

        let (data, _) = try await URLSession.shared.data(for: req)
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [] }
        let raw = ((obj["lrc"] as? [String: Any])?["lyric"] as? String) ?? ""
        let rawTrans = ((obj["tlyric"] as? [String: Any])?["lyric"] as? String) ?? ""

        let main = ListenLyric.parse(raw).filter { !ListenLyric.isMeta($0.text) }
        let trans = ListenLyric.parse(rawTrans)
        guard !main.isEmpty else { return [] }

        var out: [LyricLine] = []
        out.reserveCapacity(main.count)
        for (i, item) in main.enumerated() {
            var tr = ""
            for t in trans where abs(t.time - item.time) <= 0.35 {
                tr = t.text
                break
            }
            // 原文和译文一模一样（中文歌有时会重复填一遍）就不重复显示
            if tr == item.text { tr = "" }
            out.append(LyricLine(id: i, time: item.time, text: item.text, trans: tr))
        }
        return out
    }

    /// 酷我歌词：m.kuwo.cn 的 lrc 接口，time 是秒，没有翻译
    private func kuwoLyric(_ rid: String) async throws -> [LyricLine] {
        guard var comp = URLComponents(string: "https://m.kuwo.cn/newh5/singles/songinfoandlrc") else { return [] }
        comp.queryItems = [URLQueryItem(name: "musicId", value: rid)]
        guard let url = comp.url else { return [] }
        var req = URLRequest(url: url)
        req.timeoutInterval = 15
        req.setValue(ListenSource.userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("https://www.kuwo.cn/", forHTTPHeaderField: "Referer")
        let (data, _) = try await URLSession.shared.data(for: req)
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let d = obj["data"] as? [String: Any],
              let list = d["lrclist"] as? [[String: Any]] else { return [] }

        var out: [LyricLine] = []
        for it in list {
            var t = -1.0
            if let n = it["time"] as? NSNumber { t = n.doubleValue }
            else if let s = it["time"] as? String { t = Double(s) ?? -1 }
            let text = ((it["lineLyric"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard t >= 0, !text.isEmpty, !ListenLyric.isMeta(text) else { continue }
            out.append(LyricLine(id: 0, time: floor(t), text: text, trans: ""))
        }
        out.sort { $0.time < $1.time }
        var uniq: [LyricLine] = []
        for var l in out {
            if let last = uniq.last, abs(last.time - l.time) < 0.02, last.text == l.text { continue }
            l.id = uniq.count
            uniq.append(l)
        }
        return uniq
    }

    // MARK: - LRC 解析

    /// 一行可能是 [00:12.34][01:20.11] 两个时间戳共用一句，要拆开
    private static func parse(_ raw: String) -> [(time: Double, text: String)] {
        guard !raw.isEmpty else { return [] }
        var out: [(Double, String)] = []
        for line in raw.split(separator: "\n", omittingEmptySubsequences: false) {
            let s = String(line)
            var cursor = s.startIndex
            var stamps: [Double] = []
            while cursor < s.endIndex, s[cursor] == "[" {
                guard let close = s[cursor...].firstIndex(of: "]") else { break }
                let inside = String(s[s.index(after: cursor)..<close])
                guard let t = stamp(inside) else { break }
                stamps.append(t)
                cursor = s.index(after: close)
            }
            let text = String(s[cursor...]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !stamps.isEmpty, !text.isEmpty else { continue }
            for t in stamps { out.append((t, text)) }
        }
        out.sort { $0.0 < $1.0 }
        // 同一时间点重复的句子只留一条
        var uniq: [(Double, String)] = []
        for item in out {
            if let last = uniq.last, abs(last.0 - item.0) < 0.02, last.1 == item.1 { continue }
            uniq.append(item)
        }
        return uniq.map { (time: $0.0, text: $0.1) }
    }

    /// "mm:ss.xxx" / "mm:ss:xx" / "mm:ss"
    private static func stamp(_ x: String) -> Double? {
        let parts = x.replacingOccurrences(of: ":", with: ".").split(separator: ".")
        guard parts.count >= 2 else { return nil }
        guard let m = Double(parts[0]), let s = Double(parts[1]) else { return nil }
        var frac = 0.0
        if parts.count >= 3, let f = Double(parts[2]) {
            frac = f / pow(10, Double(parts[2].count))
        }
        return m * 60 + s + frac
    }

    /// 作词、作曲、编曲、制作人、版权、出品这一串信息行，不往歌词列表里放
    private static func isMeta(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return true }
        let head = t.prefix(14)
        let keys = ["作词", "作曲", "编曲", "制作人", "监制", "出品", "录音", "混音", "母带",
                    "吉他", "贝斯", "鼓", "键盘", "弦乐", "和声", "企划", "统筹", "发行",
                    "版权", "词版权", "曲版权", "联合出品", "OP", "SP",
                    "Lyrics by", "Composed by", "Written by", "Arranged by", "Produced by",
                    "Producer", "Mixed by", "Mastered by"]
        for k in keys where head.lowercased().hasPrefix(k.lowercased()) { return true }
        // “词：xxx”“曲：xxx”这种简称
        if head.hasPrefix("词：") || head.hasPrefix("曲：") { return true }
        return false
    }

    // MARK: - 磁盘缓存

    private var dir: URL? {
        guard let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return nil }
        let d = base.appendingPathComponent("ktv.lyric", isDirectory: true)
        if !FileManager.default.fileExists(atPath: d.path) {
            try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        }
        return d
    }

    private func readDisk(_ rid: String) -> [LyricLine]? {
        guard let f = dir?.appendingPathComponent("\(rid).json"),
              let data = try? Data(contentsOf: f) else { return nil }
        return try? JSONDecoder().decode([LyricLine].self, from: data)
    }

    private func writeDisk(_ rid: String, _ lines: [LyricLine]) {
        guard let f = dir?.appendingPathComponent("\(rid).json"),
              let data = try? JSONEncoder().encode(lines) else { return }
        try? data.write(to: f, options: .atomic)
    }
}

