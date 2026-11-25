import Foundation

enum BiliError: LocalizedError {
    case network(String)
    case api(String)
    case badData

    var errorDescription: String? {
        switch self {
        case .network(let m): return "网络错误：\(m)"
        case .api(let m): return m
        case .badData: return "接口返回内容异常"
        }
    }
}

/// B 站接口封装：搜索 → 取 cid → 取 360P 的 mp4 直链
final class BiliService {
    static let shared = BiliService()

    static let userAgent = "Mozilla/5.0 (iPad; CPU OS 15_7 like Mac OS X) AppleWebKit/605.1.15 "
        + "(KHTML, like Gecko) Version/15.0 Mobile/15E148 Safari/604.1"

    private let session: URLSession
    private let lock = NSLock()
    private var cookieReady = false
    /// cid 缓存：同一首歌反复取地址时省一次请求
    private var cidCache: [String: Int] = [:]

    private init() {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 20
        cfg.timeoutIntervalForResource = 90
        cfg.httpAdditionalHeaders = ["User-Agent": BiliService.userAgent]
        session = URLSession(configuration: cfg)
    }

    // MARK: - Cookie（匿名 buvid，缺了搜索会被风控返回空）

    func prepareCookies() async {
        lock.lock()
        let ready = cookieReady
        lock.unlock()
        if ready { return }

        var req = URLRequest(url: URL(string: "https://api.bilibili.com/x/frontend/finger/spi")!)
        req.setValue("https://www.bilibili.com/", forHTTPHeaderField: "Referer")
        if let (data, _) = try? await session.data(for: req),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let d = json["data"] as? [String: Any] {
            setCookie(name: "buvid3", value: d["b_3"] as? String)
            setCookie(name: "buvid4", value: d["b_4"] as? String)
        }
        setCookie(name: "b_nut", value: String(Int(Date().timeIntervalSince1970)))

        lock.lock()
        cookieReady = true
        lock.unlock()
    }

    private func setCookie(name: String, value: String?) {
        guard let value = value, !value.isEmpty else { return }
        let props: [HTTPCookiePropertyKey: Any] = [
            .domain: ".bilibili.com",
            .path: "/",
            .name: name,
            .value: value,
            .secure: "TRUE",
            .discard: "FALSE"
        ]
        if let cookie = HTTPCookie(properties: props) {
            HTTPCookieStorage.shared.setCookie(cookie)
        }
    }

    // MARK: - 搜索

    func search(keyword: String, page: Int) async throws -> [Song] {
        await prepareCookies()
        guard var comp = URLComponents(string: "https://api.bilibili.com/x/web-interface/search/type") else {
            throw BiliError.badData
        }
        comp.queryItems = [
            URLQueryItem(name: "search_type", value: "video"),
            URLQueryItem(name: "keyword", value: keyword),
            URLQueryItem(name: "page", value: String(page))
        ]
        guard let url = comp.url else { throw BiliError.badData }

        let data = try await get(url, referer: "https://search.bilibili.com/")
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw BiliError.badData
        }
        let code = json["code"] as? Int ?? -1
        if code != 0 {
            let msg = (json["message"] as? String) ?? "未知错误"
            throw BiliError.api("搜索失败（\(code)）：\(msg)")
        }
        guard let d = json["data"] as? [String: Any], let list = d["result"] as? [[String: Any]] else {
            return []
        }
        return list.compactMap { Song(json: $0) }
    }

    // MARK: - 取可播放地址

    struct StreamInfo {
        let url: URL
        let referer: String
    }

    private func cid(for bvid: String, referer: String) async throws -> Int {
        lock.lock()
        let cached = cidCache[bvid]
        lock.unlock()
        if let cached = cached { return cached }

        let viewURL = URL(string: "https://api.bilibili.com/x/web-interface/view?bvid=\(bvid)")!
        let viewData = try await get(viewURL, referer: referer)
        guard let viewJSON = try? JSONSerialization.jsonObject(with: viewData) as? [String: Any] else {
            throw BiliError.badData
        }
        let viewCode = viewJSON["code"] as? Int ?? -1
        if viewCode != 0 {
            throw BiliError.api("取视频信息失败（\(viewCode)）：\((viewJSON["message"] as? String) ?? "")")
        }
        guard let vd = viewJSON["data"] as? [String: Any],
              let pages = vd["pages"] as? [[String: Any]],
              let first = pages.first,
              let cid = first["cid"] as? Int else {
            throw BiliError.badData
        }
        lock.lock()
        cidCache[bvid] = cid
        lock.unlock()
        return cid
    }

    func stream(for bvid: String) async throws -> StreamInfo {
        await prepareCookies()
        let referer = "https://www.bilibili.com/video/\(bvid)"
        let cid = try await cid(for: bvid, referer: referer)

        // playurl 用 html5 平台，拿合并好的 mp4（360P），AVPlayer 可直接播
        guard var comp = URLComponents(string: "https://api.bilibili.com/x/player/playurl") else {
            throw BiliError.badData
        }
        comp.queryItems = [
            URLQueryItem(name: "bvid", value: bvid),
            URLQueryItem(name: "cid", value: String(cid)),
            URLQueryItem(name: "qn", value: "64"),
            URLQueryItem(name: "fnval", value: "0"),
            URLQueryItem(name: "fnver", value: "0"),
            URLQueryItem(name: "fourk", value: "0"),
            URLQueryItem(name: "platform", value: "html5"),
            URLQueryItem(name: "high_quality", value: "1")
        ]
        guard let playURL = comp.url else { throw BiliError.badData }

        let playData = try await get(playURL, referer: referer)
        guard let playJSON = try? JSONSerialization.jsonObject(with: playData) as? [String: Any] else {
            throw BiliError.badData
        }
        let playCode = playJSON["code"] as? Int ?? -1
        if playCode != 0 {
            throw BiliError.api("取播放地址失败（\(playCode)）：\((playJSON["message"] as? String) ?? "")")
        }
        guard let pd = playJSON["data"] as? [String: Any],
              let durl = pd["durl"] as? [[String: Any]],
              let firstURL = durl.first?["url"] as? String,
              let url = URL(string: firstURL) else {
            throw BiliError.api("这首歌没有可播放的地址（可能是付费或充电专属）")
        }
        return StreamInfo(url: url, referer: referer)
    }

    // MARK: - 音轨（变调用）

    /// 取一条纯音频地址：优先 DASH 里码率最低的那条（几十兆的音乐文件里，音频只有几兆）
    func audioTrack(for bvid: String) async throws -> StreamInfo {
        await prepareCookies()
        let referer = "https://www.bilibili.com/video/\(bvid)"
        let cid = try await cid(for: bvid, referer: referer)

        guard var comp = URLComponents(string: "https://api.bilibili.com/x/player/playurl") else {
            throw BiliError.badData
        }
        comp.queryItems = [
            URLQueryItem(name: "bvid", value: bvid),
            URLQueryItem(name: "cid", value: String(cid)),
            URLQueryItem(name: "qn", value: "64"),
            URLQueryItem(name: "fnval", value: "16"),
            URLQueryItem(name: "fnver", value: "0"),
            URLQueryItem(name: "fourk", value: "0"),
            URLQueryItem(name: "platform", value: "pc"),
            URLQueryItem(name: "high_quality", value: "1")
        ]
        guard let playURL = comp.url else { throw BiliError.badData }
        let playData = try await get(playURL, referer: referer)
        guard let playJSON = try? JSONSerialization.jsonObject(with: playData) as? [String: Any] else {
            throw BiliError.badData
        }
        let playCode = playJSON["code"] as? Int ?? -1
        if playCode != 0 {
            throw BiliError.api("取音轨失败（\(playCode)）：\((playJSON["message"] as? String) ?? "")")
        }
        guard let pd = playJSON["data"] as? [String: Any] else { throw BiliError.badData }

        // DASH 优先，挑带宽最小的一条，下载最快
        if let dash = pd["dash"] as? [String: Any],
           let list = dash["audio"] as? [[String: Any]],
           let best = list.min(by: { (($0["bandwidth"] as? Int) ?? 0) < (($1["bandwidth"] as? Int) ?? 0) }),
           let str = best["baseUrl"] as? String,
           let url = URL(string: str) {
            return StreamInfo(url: url, referer: referer)
        }

        // 兜底：还是用合并 mp4（整首下，比音频大，但路径一致）
        if let durl = pd["durl"] as? [[String: Any]],
           let firstURL = durl.first?["url"] as? String,
           let url = URL(string: firstURL) {
            return StreamInfo(url: url, referer: referer)
        }
        throw BiliError.api("这首歌没有可用的音轨")
    }

    /// 把音轨下到 Caches/ktv-audio 里，返回本地文件地址（同一个 bvid 只下一次）
    func audioFile(for bvid: String) async throws -> URL {
        let fm = FileManager.default
        let dir = fm.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ktv-audio", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let dst = dir.appendingPathComponent("\(bvid).mp4")
        if let attrs = try? fm.attributesOfItem(atPath: dst.path),
           let size = attrs[.size] as? Int, size > 4096 {
            return dst
        }

        let track = try await audioTrack(for: bvid)
        var req = URLRequest(url: track.url)
        req.setValue(track.referer, forHTTPHeaderField: "Referer")
        req.setValue(BiliService.userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("*/*", forHTTPHeaderField: "Accept")

        let (tmp, response) = try await session.download(for: req)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw BiliError.network("下载音轨 HTTP \(http.statusCode)")
        }
        let fileAttrs = try? fm.attributesOfItem(atPath: tmp.path)
        let bytes = (fileAttrs?[.size] as? Int) ?? 0
        if bytes < 4096 { throw BiliError.api("音轨文件是空的") }

        try? fm.removeItem(at: dst)
        try fm.moveItem(at: tmp, to: dst)
        return dst
    }

    // MARK: - 基础请求

    private func get(_ url: URL, referer: String) async throws -> Data {
        var req = URLRequest(url: url)
        req.setValue(referer, forHTTPHeaderField: "Referer")
        req.setValue(BiliService.userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
        do {
            let (data, response) = try await session.data(for: req)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode), http.statusCode != 412 {
                throw BiliError.network("HTTP \(http.statusCode)")
            }
            return data
        } catch let e as BiliError {
            throw e
        } catch {
            throw BiliError.network(error.localizedDescription)
        }
    }
}
