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
    /// 翻到没有新歌了：之后不再往后请求
    private var noMore = false
    /// 这一轮是按伴奏/原唱/不限 哪个搜的，翻页时给结果打同样的标记
    private var lastType = 2
    /// 没加“伴奏/原唱”后缀的原始关键词，下拉刷新重搜时用
    private var baseKeyword = ""

    /// type: 0 伴奏 / 1 原唱 / 2 不限；force = 不管缓存，强制上网重搜
    func run(_ kw: String, type: Int = 0, force: Bool = false) {
        let base = kw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !base.isEmpty else { return }

        let full: String
        switch type {
        case 1: full = base + " 原唱"
        case 2: full = base
        default: full = base + " 伴奏"
        }

        baseKeyword = base
        keyword = full
        lastType = type
        page = 1
        songs = []
        errorText = nil
        hasRun = true
        loadingMore = false
        noMore = false
        isLoading = false

        // 当天已经搜过这个关键词：直接用本机缓存，不再发请求
        if !force, let cached = SearchCache.shared.today(full) {
            let usable = FeedModel.tagged(FeedModel.playable(cached), type: type)
            songs = usable
            if usable.isEmpty { errorText = "没搜到能当单曲唱的结果，换个关键词试试" }
            return
        }

        isLoading = true
        let t = UUID()
        token = t

        Task { @MainActor in
            do {
                let list = try await BiliService.shared.search(keyword: full, page: 1)
                guard self.token == t else { return }
                SearchCache.shared.save(list, for: full)
                let usable = FeedModel.tagged(FeedModel.playable(list), type: type)
                self.songs = usable
                if usable.isEmpty { self.errorText = "没搜到能当单曲唱的结果，换个关键词试试" }
                self.isLoading = false
            } catch {
                guard self.token == t else { return }
                self.errorText = error.localizedDescription
                self.isLoading = false
            }
        }
    }

    /// 搜出来的东西里夹着几小时长的合集视频，点唱会唱仨小时，过滤掉
    static func playable(_ list: [Song]) -> [Song] {
        return list.filter { s in
            if s.seconds == 0 { return true }
            return s.seconds >= 40 && s.seconds <= 900
        }
    }

    /// 按搜索类型给结果打“伴奏/原唱”标记（不限就不打，播放时按标题猜）
    static func tagged(_ list: [Song], type: Int) -> [Song] {
        guard type == 0 || type == 1 else { return list }
        return list.map { s in
            var copy = s
            copy.kind = type
            return copy
        }
    }

    func loadMore() {
        guard hasRun, !isLoading, !loadingMore, !songs.isEmpty, !noMore else { return }
        loadingMore = true
        let next = page + 1
        let kw = keyword
        let t = token

        Task { @MainActor in
            do {
                let list = try await BiliService.shared.search(keyword: kw, page: next)
                guard self.token == t else { return }
                let exists = Set(self.songs.map { $0.bvid })
                let more = FeedModel.tagged(FeedModel.playable(list), type: self.lastType)
                    .filter { !exists.contains($0.bvid) }
                if more.isEmpty {
                    // 这一页是空的、或者全是前面已加载的重复：到底了
                    self.noMore = true
                } else {
                    self.songs.append(contentsOf: more)
                    self.page = next
                }
                self.loadingMore = false
            } catch {
                guard self.token == t else { return }
                self.loadingMore = false
            }
        }
    }

    /// 下拉刷新：强制重搜当前这一份
    func refresh() {
        guard hasRun, !baseKeyword.isEmpty else { return }
        run(baseKeyword, type: lastType, force: true)
    }

    func clear() {
        keyword = ""
        baseKeyword = ""
        songs = []
        errorText = nil
        hasRun = false
        isLoading = false
        loadingMore = false
        page = 1
        token = UUID()
    }
}
