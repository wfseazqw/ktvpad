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

    let player = PlayerController()
    private let service = BiliService.shared
    private var playToken = UUID()

    init() {
        if UserDefaults.standard.object(forKey: "autoFullscreenSeconds") != nil {
            autoFullscreenSeconds = UserDefaults.standard.integer(forKey: "autoFullscreenSeconds")
        }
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
        queue.append(song)
        if currentIndex < 0 {
            playNext()
        } else {
            status = "已加入：\(song.title)"
        }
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
            return
        }
        queue = [keep]
        currentIndex = 0
        status = "已清空待唱列表"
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
                player.stop()
                queue.removeAll()
                currentIndex = -1
                isFullscreenPlaying = false
                status = "唱完了，再点几首吧"
            } else {
                status = "已经是最后一首了"
            }
            return
        }
        currentIndex = target
        playCurrent()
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
