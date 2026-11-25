import Foundation

/// 收藏 + 最近唱过，存本机
final class LibraryStore: ObservableObject {
    static let shared = LibraryStore()

    @Published var favorites: [Song] = []
    @Published var history: [Song] = []

    private let favKey = "ktv.favorites"
    private let hisKey = "ktv.history"

    private init() {
        favorites = LibraryStore.load(favKey)
        history = LibraryStore.load(hisKey)
    }

    func isFavorite(_ song: Song) -> Bool {
        return favorites.contains { $0.bvid == song.bvid }
    }

    func toggleFavorite(_ song: Song) {
        if let idx = favorites.firstIndex(where: { $0.bvid == song.bvid }) {
            favorites.remove(at: idx)
        } else {
            favorites.insert(song, at: 0)
        }
        save(favorites, favKey)
    }

    func record(_ song: Song) {
        history.removeAll { $0.bvid == song.bvid }
        // 换源那首歌会沿用队列里的 id；列表里若已有同 id，会换成新的，不然网格会空格
        var item = song
        if history.contains(where: { $0.id == item.id }) {
            item.id = UUID()
        }
        history.insert(item, at: 0)
        if history.count > 30 { history.removeLast(history.count - 30) }
        save(history, hisKey)
    }

    func clearHistory() {
        history = []
        save(history, hisKey)
    }

    func clearFavorites() {
        favorites = []
        save(favorites, favKey)
    }

    private func save(_ songs: [Song], _ key: String) {
        if let data = try? JSONEncoder().encode(songs) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    private static func load(_ key: String) -> [Song] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let songs = try? JSONDecoder().decode([Song].self, from: data) else { return [] }
        // 把以前存下来的重复 id 修掉（不然网格会空一格空一行）
        var seen: Set<UUID> = []
        var out: [Song] = []
        for var s in songs {
            if seen.contains(s.id) { s.id = UUID() }
            seen.insert(s.id)
            out.append(s)
        }
        return out
    }
}
