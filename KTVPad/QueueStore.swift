import Foundation
import Combine

/// 队列 + 播放调度 + 设置
@MainActor
final class QueueStore: ObservableObject {
    @Published var queue: [Song] = []
    @Published var currentIndex: Int = -1
    @Published var status: String = ""
    @Published var isFullscreenPlaying: Bool = false
    @Published var autoFullscreenSeconds: Int = 30 {
        didSet { UserDefaults.standard.set(autoFullscreenSeconds, forKey: "autoFullscreenSeconds") }
    }
    @Published var idlePlayEnabled: Bool = true {
        didSet { UserDefaults.standard.set(idlePlayEnabled, forKey: "idlePlayEnabled") }
    }
    @Published var promptEnabled: Bool = true {
        didSet { UserDefaults.standard.set(promptEnabled, forKey: "promptEnabled") }
    }
    @Published var promptSeconds: Int = 10 {
        didSet { UserDefaults.standard.set(promptSeconds, forKey: "promptSeconds") }
    }
    @Published var startVolume: Double = 0.7 {
        didSet {
            UserDefaults.standard.set(startVolume, forKey: "startVolume")
            player.setVolume(startVolume)
        }
    }
    @Published var defaultSourceType: Int = 0 {
        didSet { UserDefaults.standard.set(defaultSourceType, forKey: "defaultSourceType") }
    }

    let player = PlayerController()
    private let service = BiliService.shared
    private var playToken = UUID()
    private var bag = Set<AnyCancellable>()

    init() {
        let d = UserDefaults.standard
        if d.object(forKey: "autoFullscreenSeconds") != nil {
            autoFullscreenSeconds = d.integer(forKey: "autoFullscreenSeconds")
        }
        if d.object(forKey: "idlePlayEnabled") != nil {
            idlePlayEnabled = d.bool(forKey: "idlePlayEnabled")
        }
        if d.object(forKey: "promptEnabled") != nil {
            promptEnabled = d.bool(forKey: "promptEnabled")
        }
        if d.object(forKey: "promptSeconds") != nil {
            promptSeconds = d.integer(forKey: "promptSeconds")
        }
        if d.object(forKey: "startVolume") != nil {
            startVolume = d.double(forKey: "startVolume")
        }
        if d.object(forKey: "defaultSourceType") != nil {
            defaultSourceType = d.integer(forKey: "defaultSourceType")
        }
        player.setVolume(startVolume)
        // 播放器的进度/暂停/静音变化要能传到界面，转发一下
        player.objectWillChange
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
            .store(in: &bag)
        player.onFinish = { [weak self] in
            Task { @MainActor in self?.playNext(auto: true) }
        }
        player.onFailure = { [weak self] in
            Task { @MainActor in self?.playNext(auto: true) }
        }
    }

    var current: Song? {
        guard currentIndex >= 0, currentIndex < queue.count else { return nil }
        return queue[currentIndex]
    }

    var nextSong: Song? {
        let n = currentIndex + 1
        guard n >= 0, n < queue.count else { return nil }
        return queue[n]
    }

    // MARK: - 队列操作

    func enqueue(_ song: Song) {
        autoFillRounds = 0
        queue.append(unique(song))
        if currentIndex < 0 {
            playNext()
        } else {
            status = "已加入：\(song.title)"
        }
    }

    /// 同一首歌可以点两次，但 id 要岔开，不然列表会串
    private func unique(_ song: Song) -> Song {
        guard queue.contains(where: { $0.id == song.id }) else { return song }
        var copy = song
        copy.id = UUID()
        return copy
    }

    func remove(_ song: Song) {
        if song.id == current?.id {
            status = "正在唱的歌不能删，先点“下一首”"
            return
        }
        guard let idx = queue.firstIndex(where: { $0.id == song.id }) else { return }
        queue.remove(at: idx)
        if idx < currentIndex { currentIndex -= 1 }
    }

    func clearPending() {
        guard let keep = current else {
            queue.removeAll()
            currentIndex = -1
            player.stop()
            status = "已清空待唱列表"
            return
        }
        queue = [keep]
        currentIndex = 0
        status = "已清空待唱列表"
    }

    /// 顶歌：插到“下一首”的位置
    func topNext(_ song: Song) {
        guard currentIndex >= 0 else {
            enqueue(song)
            return
        }
        let idx = min(currentIndex + 1, queue.count)
        queue.insert(unique(song), at: idx)
        status = "顶歌：\(song.title) 排到下一首"
    }

    /// 把已点列表里的某首挪到“下一首”
    func moveToNext(_ song: Song) {
        guard let idx = queue.firstIndex(where: { $0.id == song.id }) else { return }
        if idx == currentIndex {
            status = "这首正在唱，不用顶"
            return
        }
        let s = queue.remove(at: idx)
        if idx < currentIndex { currentIndex -= 1 }
        let target = min(currentIndex + 1, queue.count)
        queue.insert(s, at: target)
        status = "已顶歌：\(s.title)"
    }

    func restart() {
        player.restart()
    }

    func toggleMute() {
        player.toggleMute()
    }

    // MARK: - 播放

    func playNext(auto: Bool = false) {
        guard !queue.isEmpty else {
            player.stop()
            currentIndex = -1
            status = "队列是空的，先点几首"
            return
        }
        let target = currentIndex + 1
        if target >= queue.count {
            if auto {
                if idlePlayEnabled {
                    continueWithRecommend()
                } else {
                    finishQueue()
                }
            } else {
                status = "已经是最后一首了"
            }
            return
        }
        currentIndex = target
        playCurrent()
    }

    /// 闲置播放：已点唱完后，自动从热门伴奏里续几首
    private var refilling = false
    /// 自动续歌最多来两轮，免得取流一直失败时死循环
    private var autoFillRounds = 0

    private func continueWithRecommend() {
        if refilling { return }
        if autoFillRounds >= 2 {
            finishQueue()
            return
        }
        autoFillRounds += 1
        refilling = true
        status = "已点唱完了，接几首推荐接着放…"
        Task { @MainActor in
            defer { self.refilling = false }
            do {
                let songs = try await self.service.search(keyword: "热门伴奏", page: 1)
                let usable = FeedModel.playable(songs)
                    .filter { s in !self.queue.contains(where: { $0.bvid == s.bvid }) }
                guard !usable.isEmpty else {
                    self.finishQueue()
                    return
                }
                let base = self.queue.count
                for s in usable.prefix(5) {
                    self.queue.append(self.unique(s))
                }
                self.currentIndex = base
                self.playCurrent()
            } catch {
                self.finishQueue()
            }
        }
    }

    private func finishQueue() {
        player.stop()
        queue.removeAll()
        currentIndex = -1
        isFullscreenPlaying = false
        status = "唱完了，再点几首吧"
    }

    func playCurrent() {
        guard let song = current else { return }
        let token = UUID()
        playToken = token
        status = "正在取《\(song.title)》的播放地址…"

        Task { @MainActor in
            do {
                let info = try await self.service.stream(for: song.bvid)
                guard self.playToken == token else { return }
                self.player.load(url: info.url, referer: info.referer)
                LibraryStore.shared.record(song)
                self.status = ""
            } catch {
                guard self.playToken == token else { return }
                self.status = error.localizedDescription
            }
        }
    }

    func togglePlay() {
        if player.player.currentItem == nil, current != nil {
            playCurrent()
            return
        }
        player.toggle()
    }
}
