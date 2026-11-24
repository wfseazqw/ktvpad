import Foundation

/// 一次“按关键词取歌”的会话：搜索页、榜单块、歌手页、分类页都用它
@MainActor
final class FeedModel: ObservableObject {
    @Published var keyword: String = ""
    @Published var songs: [Song] = []
    @Published var isLoading = false
    @Published var errorText: String?
    @Published var hasRun = false

    private var page = 1
    private var token = UUID()
    private var loadingMore = false

    /// type: 0 伴奏 / 1 原唱 / 2 不限
    func run(_ kw: String, type: Int = 0) {
        let base = kw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !base.isEmpty else { return }

        let full: String
        switch type {
        case 1: full = base + " 原唱"
        case 2: full = base
        default: full = base + " 伴奏"
        }

        keyword = full
        page = 1
        songs = []
        errorText = nil
        hasRun = true
        isLoading = true
        loadingMore = false

        let t = UUID()
        token = t

        Task { @MainActor in
            do {
                let list = try await BiliService.shared.search(keyword: full, page: 1)
                guard self.token == t else { return }
                self.songs = list
                if list.isEmpty { self.errorText = "没搜到，换个关键词试试" }
                self.isLoading = false
            } catch {
                guard self.token == t else { return }
                self.errorText = error.localizedDescription
                self.isLoading = false
            }
        }
    }

    func loadMore() {
        guard hasRun, !isLoading, !loadingMore, !songs.isEmpty, page < 5 else { return }
        loadingMore = true
        page += 1
        let kw = keyword
        let t = token

        Task { @MainActor in
            do {
                let list = try await BiliService.shared.search(keyword: kw, page: self.page)
                guard self.token == t else { return }
                let exists = Set(self.songs.map { $0.bvid })
                self.songs.append(contentsOf: list.filter { !exists.contains($0.bvid) })
                self.loadingMore = false
            } catch {
                guard self.token == t else { return }
                self.loadingMore = false
                self.page = max(1, self.page - 1)
            }
        }
    }

    func clear() {
        keyword = ""
        songs = []
        errorText = nil
        hasRun = false
        isLoading = false
        loadingMore = false
        page = 1
        token = UUID()
    }
}
