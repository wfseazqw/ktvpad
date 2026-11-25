import AVFoundation
import Combine

/// 只管播，不管取地址
final class PlayerController: ObservableObject {
    let player = AVPlayer()
    private let pitchAudio = PitchAudioEngine()

    @Published var isPlaying = false
    @Published var isMuted = false
    @Published var progress: Double = 0
    @Published var duration: Double = 0
    @Published var failure: String?
    @Published var volume: Double = 0.7
    /// 当前升/降的半音数；0 = 原调（原调时不启用第二路音频）
    @Published var semitones: Int = 0

    /// 一首放完
    var onFinish: (() -> Void)?
    /// 播放出错（用于自动跳下一首）
    var onFailure: (() -> Void)?
    /// 升降调那一路读不出音频时回调（外面把调归零并提示）
    var onPitchError: ((String) -> Void)?

    private var timeObserver: Any?
    private var observers: [NSObjectProtocol] = []
    private var failureReported = false
    private var currentURL: URL?
    private var currentReferer = ""
    /// 升降调时画面等声音准备好再开（autoStartPending）
    private var autoStartPending = false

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

        pitchAudio.onReady = { [weak self] in
            guard let self = self, self.autoStartPending else { return }
            self.autoStartPending = false
            self.player.play()
            self.isPlaying = true
        }

        pitchAudio.onError = { [weak self] msg in
            guard let self = self else { return }
            let wasPending = self.autoStartPending
            self.autoStartPending = false
            self.semitones = 0
            self.pitchAudio.stop()
            self.player.isMuted = self.isMuted
            if wasPending, self.player.currentItem != nil {
                self.player.play()
                self.isPlaying = true
            }
            self.onPitchError?(msg)
        }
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
        currentURL = url
        currentReferer = referer

        let headers: [String: String] = [
            "Referer": referer,
            "User-Agent": BiliService.userAgent
        ]
        let asset = AVURLAsset(url: url, options: ["AVURLAssetHTTPHeaderFieldsKey": headers])
        let item = AVPlayerItem(asset: asset)
        item.preferredForwardBufferDuration = 5
        player.replaceCurrentItem(with: item)
        player.volume = Float(volume)
        // 升降调时画面照放、声音交给第二路
        player.isMuted = isMuted || semitones != 0

        if semitones != 0 {
            // 先把第二路音频垫起来，出声后再开画面，免得字幕抢在人声前面
            autoStartPending = true
            isPlaying = false
            startPitch(at: 0)
            // 兜底：6 秒还没出声就按原调放，不能一直卡着
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in
                guard let self = self, self.autoStartPending else { return }
                self.autoStartPending = false
                self.semitones = 0
                self.pitchAudio.stop()
                self.player.isMuted = self.isMuted
                self.player.play()
                self.isPlaying = true
                self.onPitchError?("调音没准备好")
            }
        } else {
            pitchAudio.stop()
            player.play()
            isPlaying = true
        }
    }

    // MARK: - 升降调

    /// 设置半音数（-6…+6）。非 0 时：AVPlayer 静音，改用 AVAudioEngine 那条管线出声
    func setSemitones(_ n: Int) {
        let v = max(-6, min(6, n))
        let wasOnPitchPipe = semitones != 0
        semitones = v
        player.isMuted = isMuted || v != 0

        guard player.currentItem != nil else {
            pitchAudio.stop()
            return
        }
        if v == 0 {
            pitchAudio.stop()
            if autoStartPending {
                autoStartPending = false
                player.play()
                isPlaying = true
            }
        } else if wasOnPitchPipe {
            // 已经在第二路上了：直接改音高，不重开音轨，按一下马上生效
            pitchAudio.setPitch(v)
        } else {
            startPitch(at: progress)
            if !isPlaying { pitchAudio.pause() }
        }
    }

    private func startPitch(at seconds: Double) {
        guard let url = currentURL else { return }
        pitchAudio.volume = isMuted ? 0 : volume
        pitchAudio.start(at: seconds, semitones: semitones, url: url, referer: currentReferer)
    }

    func setVolume(_ v: Double) {
        volume = min(1, max(0, v))
        player.volume = Float(volume)
        pitchAudio.volume = isMuted ? 0 : volume
    }

    func volumeUp() { setVolume(volume + 0.08) }
    func volumeDown() { setVolume(volume - 0.08) }

    func toggle() {
        if isPlaying {
            player.pause()
            pitchAudio.pause()
            isPlaying = false
        } else if player.currentItem != nil {
            player.play()
            isPlaying = true
            if semitones != 0 { pitchAudio.resume() }
        }
    }

    func pause() {
        player.pause()
        pitchAudio.pause()
        isPlaying = false
    }

    /// 重唱：回到开头接着唱
    func restart() {
        guard player.currentItem != nil else { return }
        player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
        if semitones != 0 { pitchAudio.seek(to: 0, playing: true) }
        player.play()
        isPlaying = true
    }

    func toggleMute() {
        isMuted.toggle()
        player.isMuted = isMuted || semitones != 0
        pitchAudio.volume = isMuted ? 0 : volume
    }

    func stop() {
        player.pause()
        player.replaceCurrentItem(with: nil)
        pitchAudio.stop()
        autoStartPending = false
        isPlaying = false
        progress = 0
        duration = 0
        currentURL = nil
    }

    func seek(to seconds: Double) {
        guard seconds.isFinite else { return }
        let t = CMTime(seconds: seconds, preferredTimescale: 600)
        player.seek(to: t, toleranceBefore: .zero, toleranceAfter: .zero)
        if semitones != 0 { pitchAudio.seek(to: seconds, playing: isPlaying) }
    }
}
