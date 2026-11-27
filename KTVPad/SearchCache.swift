import Foundation

/// 搜索结果的本地缓存：当天搜过的关键词直接给缓存，不再发请求；跨天自动失效。
/// 只有下拉刷新或手动刷新（force）才重新上网取。
final class SearchCache {
    static let shared = SearchCache()

    struct Entry: Codable {
        var day: String
        var at: Double
        var songs: [Song]
    }

    private let storeKey = "ktv.searchCache"
    private let limit = 60
    private var entries: [String: Entry] = [:]

    private init() {
        if let data = UserDefaults.standard.data(forKey: storeKey),
           let dict = try? JSONDecoder().decode([String: Entry].self, from: data) {
            entries = dict
        }
    }

    /// 今天这个关键词已经有缓存就返回，没有返回 nil
    func today(_ keyword: String) -> [Song]? {
        guard let e = entries[keyword], e.day == SearchCache.dayString(), !e.songs.isEmpty else { return nil }
        return e.songs
    }

    /// 存一份结果（存的是原始搜索结果，过滤/打标记由调用方各自做）
    func save(_ songs: [Song], for keyword: String) {
        guard !songs.isEmpty else { return }
        entries[keyword] = Entry(day: SearchCache.dayString(),
                                 at: Date().timeIntervalSince1970,
                                 songs: songs)
        if entries.count > limit {
            let sorted = entries.sorted { $0.value.at < $1.value.at }
            for (k, _) in sorted.prefix(entries.count - limit) {
                entries.removeValue(forKey: k)
            }
        }
        flush()
    }

    func clear() {
        entries.removeAll()
        flush()
    }

    private func flush() {
        if let data = try? JSONEncoder().encode(entries) {
            UserDefaults.standard.set(data, forKey: storeKey)
        }
    }

    /// 本机当天日期，用来判断缓存是不是今天的
    static func dayString() -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: Date())
    }
}
