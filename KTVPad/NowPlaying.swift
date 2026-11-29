import Foundation
import MediaPlayer
import UIKit
import Combine

/// 锁屏 / 车机蓝牙（AVRCP）的媒体按键与「正在播放」信息。
///
/// 以前整个工程没有接这一套：系统不知道这个 App 在放什么，"现在播放中"的那个 App
/// 不是它，方向盘上的上一曲 / 下一曲就没有接收对象——按了等于没按。
/// 这里做两件事：
/// 1. 接 MPRemoteCommandCenter 的播放 / 暂停 / 上一曲 / 下一曲 / 拖进度；
/// 2. 把歌名、歌手、时长、进度、播放速率、封面交出去，锁屏和车机才显示得出来。
///
/// 按键按当前模式分发：听歌走 ListenStore.shared，K 歌走 QueueStore。
@MainActor
final class NowPlaying {
    static let shared = NowPlaying()

    /// K 歌那套的总控（听歌是单例，直接取 ListenStore.shared）
    private weak var queue: QueueStore?
    private var installed = false
    private var ticker: Timer?
    private var cancellables: Set<AnyCancellable> = []
    private var artworkKey = ""
    private var artwork: MPMediaItemArtwork?

    private var listen: ListenStore { ListenStore.shared }

    /// KTVRootController 建好 store 之后调一次
    func install(queue: QueueStore) {
        self.queue = queue
        guard !installed else { return }
        installed = true

        let center = MPRemoteCommandCenter.shared()
        // 车里只用得上这几个，其余关掉，免得系统另外弹一格
        center.skipForwardCommand.isEnabled = false
        center.skipBackwardCommand.isEnabled = false
        center.playCommand.isEnabled = true
        center.pauseCommand.isEnabled = true
        center.togglePlayPauseCommand.isEnabled = true
        center.nextTrackCommand.isEnabled = true
        center.previousTrackCommand.isEnabled = true
        center.changePlaybackPositionCommand.isEnabled = true

        _ = center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.play() }
            return .success
        }
        _ = center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.pause() }
            return .success
        }
        _ = center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.togglePlayPause() }
            return .success
        }
        _ = center.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.nextTrack() }
            return .success
        }
        _ = center.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.previousTrack() }
            return .success
        }
        _ = center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let e = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let target = e.positionTime
            Task { @MainActor in self?.seek(to: target) }
            return .success
        }

        // 切歌 / 播放暂停 / 换模式，都要立刻把新信息推出去
        queue.$currentIndex.dropFirst()
            .sink { [weak self] _ in Task { @MainActor in self?.refresh() } }
            .store(in: &cancellables)
        queue.player.$isPlaying.dropFirst()
            .sink { [weak self] _ in Task { @MainActor in self?.refresh() } }
            .store(in: &cancellables)
        queue.$listenMode.dropFirst()
            .sink { [weak self] _ in Task { @MainActor in self?.refresh() } }
            .store(in: &cancellables)
        listen.$index.dropFirst()
            .sink { [weak self] _ in Task { @MainActor in self?.refresh() } }
            .store(in: &cancellables)
        listen.$isPlaying.dropFirst()
            .sink { [weak self] _ in Task { @MainActor in self?.refresh() } }
            .store(in: &cancellables)

        // 进度：一秒推一次。后台时系统会按我们给的速率自己往前推，不会有偏差
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        RunLoop.main.add(t, forMode: .common)
        ticker = t

        refresh()
    }

    // MARK: - 按键

    private func isListenMode() -> Bool { queue?.listenMode ?? false }

    private func playing() -> Bool {
        if isListenMode() { return listen.isPlaying }
        return queue?.player.isPlaying ?? false
    }

    private func play() {
        guard !playing() else { return }
        togglePlayPause()
    }

    private func pause() {
        guard playing() else { return }
        togglePlayPause()
    }

    private func togglePlayPause() {
        if isListenMode() {
            listen.toggle()
        } else {
            queue?.togglePlay()
        }
        // toggle 里切歌 / 取流是异步的，稍等一拍再读一次状态
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 300_000_000)
            self.refresh()
        }
    }

    private func nextTrack() {
        if isListenMode() {
            listen.next()
        } else {
            queue?.playNext()
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 200_000_000)
            self.refresh()
        }
    }

    private func previousTrack() {
        if isListenMode() {
            listen.prev()
        } else {
            queue?.playPrev()
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 200_000_000)
            self.refresh()
        }
    }

    private func seek(to seconds: Double) {
        if isListenMode() {
            let dur = listen.duration
            guard dur > 0 else { return }
            listen.seek(ratio: min(max(seconds / dur, 0), 1))
        } else {
            queue?.player.seek(to: seconds)
        }
        refresh()
    }

    // MARK: - 正在播放信息

    private func refresh() {
        guard let queue = queue else { return }
        let isListen = queue.listenMode
        let song = isListen ? listen.current : queue.current
        let duration = isListen ? listen.duration : queue.player.duration
        let elapsed = isListen ? listen.progress : queue.player.progress
        let rate = playing() ? 1.0 : 0.0

        var info: [String: Any] = [
            MPMediaItemPropertyTitle: song?.title ?? "",
            MPMediaItemPropertyArtist: song?.author ?? "",
            MPMediaItemPropertyAlbumTitle: "随心K",
            MPMediaItemPropertyPlaybackDuration: duration > 0 ? duration : 0,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: elapsed,
            MPNowPlayingInfoPropertyPlaybackRate: rate,
            MPNowPlayingInfoPropertyExternalContentIdentifier: "com.wfseazqw.ktvpad"
        ]
        if let art = artwork, artworkKey == (song?.cover ?? "") {
            info[MPMediaItemPropertyArtwork] = art
        } else if let cover = song?.cover, !cover.isEmpty, artworkKey != cover {
            loadArtwork(cover)
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    /// 封面：异步取一次，取到再推一遍信息
    private func loadArtwork(_ cover: String) {
        var s = cover
        if s.hasPrefix("http://") { s = "https://" + s.dropFirst(7) }
        guard let url = URL(string: s) else { return }
        artworkKey = cover
        artwork = nil
        URLSession.shared.dataTask(with: url) { data, _, _ in
            guard let data = data, let img = UIImage(data: data) else { return }
            let art = MPMediaItemArtwork(boundsSize: img.size) { _ in img }
            Task { @MainActor in
                // 回来的时候可能已经切歌了，对一下还是不是那张
                self.artwork = art
                self.refresh()
            }
        }.resume()
    }
}
