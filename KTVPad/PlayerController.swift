import AVFoundation
import Combine

/// 只管播，不管取地址
final class PlayerController: ObservableObject {
    let player = AVPlayer()

    @Published var isPlaying = false
    @Published var isMuted = false
    @Published var progress: Double = 0
    @Published var duration: Double = 0
    @Published var failure: String?
    @Published var volume: Double = 0.7

    /// 一首放完
    var onFinish: (() -> Void)?
    /// 播放出错（用于自动跳下一首）
    var onFailure: (() -> Void)?

    private var timeObserver: Any?
    private var observers: [NSObjectProtocol] = []
    private var failureReported = false

    init() {
        player.actionAtItemEnd = .pause
        player.allowsExternalPlayback = false

        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.5, preferredTimescale: 600),
            queue: .main
        ) { [weak self] time in
            guard let self = self else { return }
            if time.seconds.isFinite { self.progress = max(0, time.seconds) }
            if let d = self.player.currentItem?.duration.seconds, d.isFinite, d > 0 {
                self.duration = d
            }
            if let item = self.player.currentItem, item.status == .failed, !self.failureReported {
                self.failureReported = true
                self.failure = item.error?.localizedDescription ?? "播放失败"
                self.onFailure?()
            }
        }

        let endName = NSNotification.Name("AVPlayerItemDidPlayToEndTimeNotification")
        observers.append(NotificationCenter.default.addObserver(forName: endName, object: nil, queue: .main) { [weak self] _ in
            guard let self = self else { return }
            self.isPlaying = false
            self.onFinish?()
        })

        let failName = NSNotification.Name("AVPlayerItemFailedToPlayToEndTimeNotification")
        observers.append(NotificationCenter.default.addObserver(forName: failName, object: nil, queue: .main) { [weak self] note in
            guard let self = self else { return }
            let err = note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
            self.failure = err?.localizedDescription ?? "播放中断"
        })
    }

    deinit {
        if let t = timeObserver { player.removeTimeObserver(t) }
        for o in observers { NotificationCenter.default.removeObserver(o) }
    }

    /// 载入直链。B 站 CDN 要 Referer，所以塞进 AVURLAsset 的请求头
    func load(url: URL, referer: String) {
        failure = nil
        failureReported = false
        progress = 0
        duration = 0

        let headers: [String: String] = [
            "Referer": referer,
            "User-Agent": BiliService.userAgent
        ]
        let asset = AVURLAsset(url: url, options: ["AVURLAssetHTTPHeaderFieldsKey": headers])
        let item = AVPlayerItem(asset: asset)
        item.preferredForwardBufferDuration = 5
        player.replaceCurrentItem(with: item)
        player.volume = Float(volume)
        player.play()
        isPlaying = true
    }

    func setVolume(_ v: Double) {
        volume = min(1, max(0, v))
        player.volume = Float(volume)
    }

    func volumeUp() { setVolume(volume + 0.08) }
    func volumeDown() { setVolume(volume - 0.08) }

    func toggle() {
        if isPlaying {
            player.pause()
            isPlaying = false
        } else if player.currentItem != nil {
            player.play()
            isPlaying = true
        }
    }

    func pause() {
        player.pause()
        isPlaying = false
    }

    /// 重唱：回到开头接着唱
    func restart() {
        guard player.currentItem != nil else { return }
        player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
        player.play()
        isPlaying = true
    }

    func toggleMute() {
        isMuted.toggle()
        player.isMuted = isMuted
    }

    func stop() {
        player.pause()
        player.replaceCurrentItem(with: nil)
        isPlaying = false
        progress = 0
        duration = 0
    }

    func seek(to seconds: Double) {
        guard seconds.isFinite else { return }
        let t = CMTime(seconds: seconds, preferredTimescale: 600)
        player.seek(to: t, toleranceBefore: .zero, toleranceAfter: .zero)
    }
}
