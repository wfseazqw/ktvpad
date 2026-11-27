import Foundation
import AVFoundation

/// 听歌模式的数据与播放状态：自己的队列、自己的播放器、自己的最近播放。
///
/// 跟 K 歌那套（`QueueStore` + `PlayerController`）完全隔离：
/// 切模式时各自停掉自己的播放，谁也不去动对方的状态。
final class ListenStore: ObservableObject {
    static let shared = ListenStore()

    @Published var queue: [Song] = []
    @Published var index: Int = -1
    @Published var isPlaying: Bool = false
    @Published var progress: Double = 0
    @Published var duration: Double = 0
    @Published var status: String = ""
    @Published var loading: Bool = false
    @Published var recent: [Song] = []
    /// 收藏（点爱心加进来），存在 ktv.listen.favorites
    @Published var favorites: [Song] = []

    private let player = ListenPlayer()
    private let recentKey = "ktv.listen.recent"
    private let favKey = "ktv.listen.favorites"
    private var playToken = UUID()
    /// 这一首已经试过“回落本地音轨”了没有，避免来回重试
    private var fallbackTried = false

    var current: Song? {
        guard index >= 0, index < queue.count else { return nil }
        return queue[index]
    }

    init() {
        recent = ListenStore.loadRecent()
        favorites = ListenStore.loadFavorites()
        player.onProgress = { [weak self] cur, dur in
            guard let self = self else { return }
            self.progress = cur
            if dur > 0.5 { self.duration = dur }
        }
        player.onEnded = { [weak self] in self?.next() }
        player.onFailed = { [weak self] msg in self?.handlePlaybackFailure(msg) }
    }

    // MARK: - 播放

    /// 在某一份列表里点某一首：整份列表成为播放队列
    func play(_ song: Song, in list: [Song]? = nil) {
        if let list = list, let i = list.firstIndex(where: { $0.id == song.id }) {
            queue = list
            index = i
        } else if let i = queue.firstIndex(where: { $0.id == song.id }) {
            index = i
        } else {
            queue = [song]
            index = 0
        }
        playCurrent()
    }

    func playIndex(_ i: Int) {
        guard i >= 0, i < queue.count else { return }
        index = i
        playCurrent()
    }

    /// 最后一首之后回到第一首，跟 K 歌模式同一个规矩
    func next() {
        guard !queue.isEmpty else { return }
        index = (index + 1) % queue.count
        playCurrent()
    }

    func prev() {
        guard !queue.isEmpty else { return }
        index = index <= 0 ? queue.count - 1 : index - 1
        playCurrent()
    }

    func toggle() {
        guard player.hasItem else { return }
        if player.isPlaying {
            player.pause()
            isPlaying = false
        } else {
            player.play()
            isPlaying = true
        }
    }

    func seek(ratio: Double) {
        guard duration > 0 else { return }
        let target = min(max(ratio, 0), 1) * duration
        player.seek(to: target)
        progress = target
    }

    /// 切回 K 歌模式时调：立刻停声、清掉当前 item
    func stop() {
        playToken = UUID()
        player.stop()
        isPlaying = false
        loading = false
    }

    private func playCurrent() {
        guard let song = current else { return }
        let token = UUID()
        playToken = token
        fallbackTried = false
        progress = 0
        duration = Double(max(song.seconds, 1))
        loading = true
        isPlaying = false
        status = "正在取《\(song.title)》的音频地址…"
        record(song)
        KTVLog.add("listen: 取音频 \(song.bvid)")

        Task { @MainActor in
            do {
                let info = try await BiliService.shared.audioTrack(for: song.bvid)
                guard self.playToken == token else { return }
                self.player.load(url: info.url, referer: info.referer)
                self.player.play()
                self.isPlaying = true
                self.loading = false
                self.status = ""
                KTVLog.add("listen: 直连播放 \(song.bvid)")
            } catch {
                guard self.playToken == token else { return }
                self.loading = false
                self.isPlaying = false
                self.status = error.localizedDescription
                KTVLog.add("listen: 取音频失败 \(song.bvid) \(error.localizedDescription)")
            }
        }
    }

    /// 直连那条 DASH 音频放不动时，退一步：把音轨下到本地再播
    private func handlePlaybackFailure(_ msg: String) {
        guard let song = current, !fallbackTried else {
            loading = false
            isPlaying = false
            status = msg
            return
        }
        fallbackTried = true
        loading = true
        status = "直连放不动，改成先下这条音轨再播…"
        let token = playToken
        KTVLog.add("listen: 直连失败，回落本地音轨 \(song.bvid) \(msg)")

        Task { @MainActor in
            do {
                let file = try await BiliService.shared.audioFile(for: song.bvid)
                guard self.playToken == token else { return }
                self.player.loadLocal(file)
                self.player.play()
                self.isPlaying = true
                self.loading = false
                self.status = ""
                KTVLog.add("listen: 本地音轨播放 \(song.bvid)")
            } catch {
                guard self.playToken == token else { return }
                self.loading = false
                self.isPlaying = false
                self.status = "这条音轨播不了：\(error.localizedDescription)"
            }
        }
    }

    // MARK: - 最近播放

    private func record(_ song: Song) {
        recent.removeAll { $0.bvid == song.bvid }
        recent.insert(song, at: 0)
        if recent.count > 40 { recent = Array(recent.prefix(40)) }
        if let data = try? JSONEncoder().encode(recent) {
            UserDefaults.standard.set(data, forKey: recentKey)
        }
    }

    // MARK: - 收藏

    func isFavorite(_ song: Song) -> Bool {
        favorites.contains { $0.bvid == song.bvid }
    }

    func toggleFavorite(_ song: Song) {
        if favorites.contains(where: { $0.bvid == song.bvid }) {
            favorites.removeAll { $0.bvid == song.bvid }
        } else {
            favorites.insert(song, at: 0)
            if favorites.count > 200 { favorites = Array(favorites.prefix(200)) }
        }
        if let data = try? JSONEncoder().encode(favorites) {
            UserDefaults.standard.set(data, forKey: favKey)
        }
    }

    static func loadFavorites() -> [Song] {
        guard let data = UserDefaults.standard.data(forKey: "ktv.listen.favorites"),
              let songs = try? JSONDecoder().decode([Song].self, from: data) else { return [] }
        return songs
    }

    static func loadRecent() -> [Song] {
        guard let data = UserDefaults.standard.data(forKey: "ktv.listen.recent"),
              let songs = try? JSONDecoder().decode([Song].self, from: data) else { return [] }
        return songs
    }
}
