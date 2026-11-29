import Foundation

/// 板块列表数据的常驻登记处。
/// 切板块时 SwiftUI 会把子视图拆掉重建，但这里的数据留着：
/// 不触发刷新就不重搜、也不再把数据重灌一遍，只有下拉刷新 / 刷新键（force）才重新取。
@MainActor
final class FeedRegistry {
    static let shared = FeedRegistry()

    private var models: [String: FeedModel] = [:]

    func model(_ key: String) -> FeedModel {
        if let m = models[key] { return m }
        let m = FeedModel()
        models[key] = m
        return m
    }

    /// 这几个键里还有没有正在取数据的（下拉刷新的「正在刷新」状态靠它收尾）
    func anyLoading(_ keys: [String]) -> Bool {
        keys.contains { models[$0]?.isLoading == true }
    }

    /// 这几个键里有没有取失败的（下拉结束时报「没取到」用）
    func anyFailed(_ keys: [String]) -> Bool {
        keys.contains { models[$0]?.errorText != nil }
    }

    /// 推荐页那 6 个榜单按顺序强制重搜：交给 RankGate 排队，避免一起发请求被风控
    func refreshAll(_ keys: [String]) {
        for key in keys {
            guard let m = models[key], m.hasRun else { continue }
            RankGate.schedule {
                // RankGate 的闭包不是主线程隔离的，跳一下再动 FeedModel
                Task { @MainActor in m.refresh() }
            }
        }
    }
}

/// 分类页当前选中的分类：切板块回来还是原来那个，不重置成第一个
final class CategoryState {
    static let shared = CategoryState()
    var selected: String = CategoryData.items[0].title
}

/// 听歌模式「歌曲列表」页当天结果的常驻副本：
/// 同一个关键词当天再打开直接给这份，不重搜也不读磁盘；下拉刷新才重新取。
/// 键里带音源，切源以后同一个关键词不会拿到旧源的歌。
final class ListenListCache {
    static let shared = ListenListCache()

    private var map: [String: (day: String, at: Double, songs: [Song])] = [:]
    private let limit = 60

    private func key(_ keyword: String) -> String {
        ListenSource.current.rawValue + "|" + keyword
    }

    func today(_ keyword: String) -> [Song]? {
        guard let e = map[key(keyword)], e.day == SearchCache.dayString(), !e.songs.isEmpty else { return nil }
        return e.songs
    }

    func save(_ keyword: String, _ songs: [Song]) {
        guard !songs.isEmpty else { return }
        map[key(keyword)] = (SearchCache.dayString(), Date().timeIntervalSince1970, songs)
        if map.count > limit {
            let sorted = map.sorted { $0.value.at < $1.value.at }
            for (k, _) in sorted.prefix(map.count - limit) {
                map.removeValue(forKey: k)
            }
        }
    }

    /// 切源时清空：首页歌单卡片、搜索页都重新按新源取
    func clear() {
        map.removeAll()
    }
}
