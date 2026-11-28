import AVFoundation

/// 听歌模式专用的小播放器：只播一条音频，负责进度、暂停、拖动。
///
/// 故意不复用 K 歌那套 `PlayerController`：那条路挂着人声消除 tap、升降调引擎、
/// 伴奏分离的双播放器，听歌一样都用不上，混在一起只会互相打架。
final class ListenPlayer {
    private let player = AVPlayer()
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var statusObs: NSKeyValueObservation?

    var onProgress: ((Double, Double) -> Void)?
    var onEnded: (() -> Void)?
    var onFailed: ((String) -> Void)?

    var hasItem: Bool { player.currentItem != nil }
    var isPlaying: Bool { player.timeControlStatus == .playing }

    init() {
        player.actionAtItemEnd = .pause
        // 每 0.4 秒报一次进度，够进度条跟手，也不至于每帧都刷
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.4, preferredTimescale: 600),
            queue: .main) { [weak self] t in
            guard let self = self else { return }
            let cur = CMTimeGetSeconds(t)
            let rawDur = self.player.currentItem?.duration ?? .invalid
            let dur = CMTimeGetSeconds(rawDur)
            self.onProgress?(cur.isFinite && cur > 0 ? cur : 0,
                             dur.isFinite && dur > 0 ? dur : 0)
        }
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime, object: nil, queue: .main) { [weak self] note in
            guard let self = self,
                  let item = note.object as? AVPlayerItem,
                  item === self.player.currentItem else { return }
            self.onEnded?()
        }
    }

    deinit {
        if let t = timeObserver { player.removeTimeObserver(t) }
        if let o = endObserver { NotificationCenter.default.removeObserver(o) }
        statusObs?.invalidate()
    }

    /// 直连播：需要 Referer 的源（B 站）把 Referer / UA 塞进 asset；
    /// 2 号楼自己的歌源不需要 Referer，referer 传空就不带这个头
    func load(url: URL, referer: String) {
        var headers = ["User-Agent": referer.isEmpty ? ListenSource.userAgent : BiliService.userAgent]
        if !referer.isEmpty {
            headers["Referer"] = referer
        }
        let asset = AVURLAsset(url: url, options: ["AVURLAssetHTTPHeaderFieldsKey": headers])
        install(AVPlayerItem(asset: asset))
    }

    /// 兜底播本地文件：直连那条播不动时，先把音轨下到 Caches 再放
    func loadLocal(_ url: URL) {
        install(AVPlayerItem(url: url))
    }

    private func install(_ item: AVPlayerItem) {
        item.preferredForwardBufferDuration = 10
        statusObs?.invalidate()
        statusObs = item.observe(\.status, options: [.new]) { [weak self] it, _ in
            guard it.status == .failed else { return }
            let msg = it.error?.localizedDescription ?? "原因不明"
            DispatchQueue.main.async {
                self?.onFailed?("这条音轨放不出来：\(msg)")
            }
        }
        player.replaceCurrentItem(with: item)
    }

    func play() { player.play() }
    func pause() { player.pause() }

    func seek(to seconds: Double) {
        guard seconds.isFinite, seconds >= 0 else { return }
        player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600),
                    toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func stop() {
        player.pause()
        player.replaceCurrentItem(with: nil)
    }
}
