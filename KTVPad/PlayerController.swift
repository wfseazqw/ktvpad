import AVFoundation
import Combine

/// 只管播，不管取地址
final class PlayerController: ObservableObject {
    let player = AVPlayer()
    private let pitchAudio = PitchAudioEngine()
    /// 分离出来的伴奏单独一路：本地 wav 用 AVPlayer 放，
    /// 不塞进 AVAudioEngine，避免音频引擎那条链路上出异常直接把 App 带走
    private let sepPlayer = AVPlayer()
    private var sepUsesPlayer = false
    private var sepURL: URL?
    private let service = BiliService.shared

    @Published var isPlaying = false
    @Published var isMuted = false
    @Published var progress: Double = 0
    @Published var duration: Double = 0
    @Published var failure: String?
    @Published var volume: Double = 0.7
    /// 当前升/降的半音数；0 = 原调（原调时不启用第二路音频）
    @Published var semitones: Int = 0
    /// 人声消除（消伴奏）：在本机把中置人声抵消，不换源、不联网
    @Published var vocalCut = false
    /// 正在放“本机分离出来的伴奏”（画面还在放，只是插了静音）
    @Published var sepMode = false

    /// 一首放完
    var onFinish: (() -> Void)?
    /// 播放出错（用于自动跳下一首）
    var onFailure: (() -> Void)?
    /// 变调那一路出错时回调（外面把调归零并提示）
    var onPitchError: ((String) -> Void)?
    /// 变调音轨正在准备（下载中），外面拿来显示提示
    var onPitchPreparing: ((String) -> Void)?

    private var timeObserver: Any?
    private var observers: [NSObjectProtocol] = []
    private var failureReported = false
    private var currentURL: URL?
    private var currentBVID = ""
    /// 当前这首歌的本地音轨文件（变调用；AVAssetReader 读不了远程地址）
    private var pitchFile: URL?
    private var preparingPitch = false
    /// 变调时画面等声音准备好再开
    private var autoStartPending = false
    /// 被别的 App 打断前是不是在放（回来要接着放）
    private var wasPlayingBeforeInterrupt = false

    /// 换源预加载
    private var swapToken = UUID()
    private var preloadItem: AVPlayerItem?
    private var preloadObs: NSKeyValueObservation?

    /// 人声消除：挂在 AVPlayerItem 上的音频 tap
    private var vocalContext: VocalTapContext?
    private var vocalTap: MTAudioProcessingTap?
    private var tapSettingUp = false
    /// 换源时记着当前是不是处在消人声状态，新源接上后恢复
    private var pendingCut = false

    init() {
        player.actionAtItemEnd = .pause
        player.allowsExternalPlayback = false
        sepPlayer.actionAtItemEnd = .pause
        sepPlayer.allowsExternalPlayback = false

        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.5, preferredTimescale: 600),
            queue: .main
        ) { [weak self] time in
            guard let self = self else { return }
            if time.seconds.isFinite { self.progress = max(0, time.seconds) }
            if let d = self.player.currentItem?.duration.seconds, d.isFinite, d > 0 {
                self.duration = d
            }
            // 伴奏单走一路 AVPlayer 时对一下时间，差得多了拉回来，免得越走越偏
            if self.sepMode, self.sepUsesPlayer, self.isPlaying {
                let sub = self.sepPlayer.currentTime().seconds
                if sub.isFinite, abs(sub - time.seconds) > 0.35 {
                    self.sepPlayer.seek(to: CMTime(seconds: time.seconds, preferredTimescale: 600),
                                        toleranceBefore: .zero, toleranceAfter: .zero)
                }
            }
            if let item = self.player.currentItem, item.status == .failed, !self.failureReported {
                self.failureReported = true
                self.failure = item.error?.localizedDescription ?? "播放失败"
                self.onFailure?()
            }
        }

        let endName = NSNotification.Name("AVPlayerItemDidPlayToEndTimeNotification")
        observers.append(NotificationCenter.default.addObserver(forName: endName, object: nil, queue: .main) { [weak self] note in
            guard let self = self else { return }
            // 这条通知是全进程共享的：听歌模式那条 AVPlayer 放完一首也会发过来。
            // 以前没认对象，听歌一面放完，K 歌这边就以为自己的歌完了、自动接下一首，两个声音一起响。
            guard let item = note.object as? AVPlayerItem, item === self.player.currentItem else { return }
            self.isPlaying = false
            if self.sepUsesPlayer { self.sepPlayer.pause() }
            self.onFinish?()
        })

        let failName = NSNotification.Name("AVPlayerItemFailedToPlayToEndTimeNotification")
        observers.append(NotificationCenter.default.addObserver(forName: failName, object: nil, queue: .main) { [weak self] note in
            guard let self = self else { return }
            guard let item = note.object as? AVPlayerItem, item === self.player.currentItem else { return }
            let err = note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
            self.failure = err?.localizedDescription ?? "播放中断"
        })

        // 别的 App 抢占音频（来电、别家播放器出声）：被打断就停，回来重新激活会话接着放，
        // 否则会话一直是失效的，回来以后没声音，音量/静音按了也不灵
        observers.append(NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] note in
            guard let self = self,
                  let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
            if type == .began {
                self.wasPlayingBeforeInterrupt = self.isPlaying
                self.pause()
                KTVLog.add("audio: 被别的 App 打断，暂停")
            } else {
                try? AVAudioSession.sharedInstance().setActive(true)
                self.applyVolume()
                let resume = self.wasPlayingBeforeInterrupt
                self.wasPlayingBeforeInterrupt = false
                if resume, self.player.currentItem != nil { self.toggle() }
                KTVLog.add("audio: 打断结束，恢复=\(resume)")
            }
        })

        // 插拔耳机/换输出设备：换完之后重新激活会话，免得没声音
        observers.append(NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] note in
            guard let self = self,
                  let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  let reason = AVAudioSession.RouteChangeReason(rawValue: raw) else { return }
            if reason == .oldDeviceUnavailable {
                if self.isPlaying { self.pause() }
            } else {
                try? AVAudioSession.sharedInstance().setActive(true)
                self.applyVolume()
            }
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
        preloadObs?.invalidate()
    }

    // MARK: - 人声消除

    /// 切伴奏/还原人声：同一路音频里做，按下就生效，不联网
    @discardableResult
    func toggleVocalCut() -> Bool {
        guard player.currentItem != nil else { return vocalCut }
        vocalCut.toggle()
        pitchAudio.vocalCut = vocalCut
        if let ctx = vocalContext {
            ctx.enabled = vocalCut
        } else if vocalCut {
            setupVocalTap()
        }
        return vocalCut
    }

    private func setupVocalTap() {
        guard !tapSettingUp, let item = player.currentItem else { return }
        tapSettingUp = true
        item.asset.loadTracks(withMediaType: .audio) { [weak self] tracks, _ in
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.tapSettingUp = false
                guard item === self.player.currentItem else { return }
                guard let track = tracks?.first else {
                    self.vocalCut = false
                    self.pitchAudio.vocalCut = false
                    self.onPitchError?("这版没有音轨，消不了人声")
                    return
                }
                let ctx = VocalTapContext()
                ctx.enabled = self.vocalCut
                guard let tap = VocalTap.make(context: ctx) else {
                    self.vocalCut = false
                    self.pitchAudio.vocalCut = false
                    self.onPitchError?("人声消除没起来，先按原声放")
                    return
                }
                let params = AVMutableAudioMixInputParameters(track: track)
                params.audioTapProcessor = tap
                let mix = AVMutableAudioMix()
                mix.inputParameters = [params]
                item.audioMix = mix
                self.vocalContext = ctx
                self.vocalTap = tap
            }
        }
    }

    private func resetVocalCut() {
        vocalCut = false
        pitchAudio.vocalCut = false
        vocalContext = nil
        vocalTap = nil
        tapSettingUp = false
    }

    // MARK: - 本机分离出来的伴奏

    /// 切到“真分离”的伴奏：画面照常放（静音），声音改走分离出来的 wav，升降调和音量都还生效
    func startSeparation(file: URL, at seconds: Double) {
        guard player.currentItem != nil else { return }
        KTVLog.add("player: 开始播分离伴奏 \(file.lastPathComponent) @\(Int(max(0, seconds)))s")
        sepMode = true
        sepURL = file
        pitchAudio.vocalCut = false
        player.isMuted = true

        if semitones == 0 {
            // 原调：伴奏交给独立 AVPlayer，完全不碰音频引擎
            player.pause()
            startSepPlayer(at: max(0, seconds))
            player.play()
            isPlaying = true
            autoStartPending = false
        } else {
            // 正在变调才用音频引擎这条（它本来就负责改音高）
            player.pause()
            isPlaying = false
            autoStartPending = true
            pitchAudio.volume = isMuted ? 0 : volume
            pitchAudio.startLocalFile(at: max(0, seconds), semitones: semitones, file: file)
        }
    }

    /// 伴奏单走一路 AVPlayer（本地 wav）
    private func startSepPlayer(at seconds: Double) {
        guard let file = sepURL else { return }
        sepUsesPlayer = true
        sepPlayer.replaceCurrentItem(with: AVPlayerItem(url: file))
        sepPlayer.volume = Float(isMuted ? 0 : volume)
        sepPlayer.seek(to: CMTime(seconds: max(0, seconds), preferredTimescale: 600),
                       toleranceBefore: .zero, toleranceAfter: .zero)
        sepPlayer.play()
        KTVLog.add("player: 伴奏走 AVPlayer @\(Int(max(0, seconds)))s")
    }

    private func stopSepPlayer() {
        sepUsesPlayer = false
        sepPlayer.pause()
        sepPlayer.replaceCurrentItem(with: nil)
        sepURL = nil
    }

    /// 还回原唱：停掉伴奏那一路，原唱声音直接接上（画面一直在走，位置是齐的）
    func stopSeparation() {
        guard sepMode else { return }
        KTVLog.add("player: 停分离伴奏")
        sepMode = false
        stopSepPlayer()
        pitchAudio.stop()
        player.isMuted = isMuted || semitones != 0
        autoStartPending = false
        player.play()
        isPlaying = true
    }

    // MARK: - 载入

    /// 载入直链。B 站 CDN 要 Referer，所以塞进 AVURLAsset 的请求头
    func load(url: URL, referer: String, bvid: String) {
        cancelSwap()
        resetVocalCut()
        sepMode = false
        stopSepPlayer()
        failure = nil
        failureReported = false
        progress = 0
        duration = 0
        currentURL = url
        currentBVID = bvid
        pitchFile = nil
        preparingPitch = false

        let headers: [String: String] = [
            "Referer": referer,
            "User-Agent": BiliService.userAgent
        ]
        let asset = AVURLAsset(url: url, options: ["AVURLAssetHTTPHeaderFieldsKey": headers])
        let item = AVPlayerItem(asset: asset)
        item.preferredForwardBufferDuration = 5
        player.replaceCurrentItem(with: item)
        player.volume = Float(isMuted ? 0 : volume)
        player.isMuted = isMuted || semitones != 0

        if semitones != 0 {
            // 先把第二路音频垫起来，出声后再开画面，免得字幕抢在人声前面
            autoStartPending = true
            isPlaying = false
            beginPitch(semitones)
        } else {
            pitchAudio.stop()
            player.play()
            isPlaying = true
        }
    }

    /// 换源（切原唱/伴奏）：旧歌继续放着，新直链准备好再换，避免黑屏卡顿
    func swap(to url: URL, referer: String, bvid: String, startAt: Double) {
        cancelSwap()
        pendingCut = vocalCut
        resetVocalCut()
        sepMode = false
        stopSepPlayer()
        let token = UUID()
        swapToken = token
        failure = nil
        failureReported = false
        currentURL = url
        currentBVID = bvid
        pitchFile = nil
        preparingPitch = false

        let headers: [String: String] = [
            "Referer": referer,
            "User-Agent": BiliService.userAgent
        ]
        let asset = AVURLAsset(url: url, options: ["AVURLAssetHTTPHeaderFieldsKey": headers])
        let item = AVPlayerItem(asset: asset)
        item.preferredForwardBufferDuration = 5
        preloadItem = item

        // 6 秒还没就绪就直接换，别一直吊着
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in
            guard let self = self, self.swapToken == token, self.preloadItem === item else { return }
            self.commitSwap(token: token, item: item, startAt: startAt)
        }

        preloadObs = item.observe(\.status, options: [.initial, .new]) { [weak self] it, _ in
            guard it.status == .readyToPlay else { return }
            DispatchQueue.main.async {
                guard let self = self, self.swapToken == token else { return }
                self.commitSwap(token: token, item: it, startAt: startAt)
            }
        }
    }

    private func commitSwap(token: UUID, item: AVPlayerItem, startAt: Double) {
        guard swapToken == token else { return }
        preloadObs?.invalidate()
        preloadObs = nil
        preloadItem = nil
        player.replaceCurrentItem(with: item)
        player.volume = Float(isMuted ? 0 : volume)
        player.isMuted = isMuted || semitones != 0
        if pendingCut {
            pendingCut = false
            vocalCut = true
            pitchAudio.vocalCut = true
            setupVocalTap()
        }
        if startAt > 1 {
            player.seek(to: CMTime(seconds: startAt, preferredTimescale: 600),
                        toleranceBefore: .positiveInfinity,
                        toleranceAfter: .positiveInfinity)
        }
        player.play()
        isPlaying = true
        duration = 0
    }

    private func cancelSwap() {
        swapToken = UUID()
        preloadObs?.invalidate()
        preloadObs = nil
        preloadItem = nil
    }

    // MARK: - 升降调

    /// 设置半音数（-6…+6）。非 0 时：AVPlayer 静音，改用 AVAudioEngine 那条管线出声
    func setSemitones(_ n: Int) {
        let v = max(-6, min(6, n))
        let wasOnPitchPipe = semitones != 0
        semitones = v

        guard player.currentItem != nil else {
            semitones = 0
            pitchAudio.stop()
            return
        }

        // 正在放分离出来的伴奏
        if sepMode {
            guard let file = sepURL else { return }
            if v == 0 {
                // 回到原调：能走 AVPlayer 就走 AVPlayer
                if !sepUsesPlayer {
                    pitchAudio.stop()
                    startSepPlayer(at: preciseTime)
                }
                return
            }
            if sepUsesPlayer {
                // 要变调：先从 AVPlayer 切到音频引擎这条
                sepPlayer.pause()
                sepUsesPlayer = false
                pitchAudio.volume = isMuted ? 0 : volume
                pitchAudio.startLocalFile(at: preciseTime, semitones: v, file: file)
            } else {
                pitchAudio.setPitch(v)
            }
            return
        }

        if v == 0 {
            pitchAudio.stop()
            player.isMuted = isMuted
            preparingPitch = false
            if autoStartPending {
                autoStartPending = false
                player.play()
                isPlaying = true
            }
            return
        }

        player.isMuted = true
        if wasOnPitchPipe {
            // 已经在第二路上了：直接改音高，按一下马上生效
            pitchAudio.setPitch(v)
        } else {
            beginPitch(v)
        }
    }

    /// 启动变调管线。第一次要先把音轨下到本地（远程 mp4 没法用 AVAssetReader 读）
    private func beginPitch(_ v: Int) {
        if let file = pitchFile {
            startPitchPipe(at: preciseTime, file: file)
            return
        }
        guard !preparingPitch else { return }
        guard !currentBVID.isEmpty else {
            semitones = 0
            player.isMuted = isMuted
            onPitchError?("还不知道这首歌的地址")
            return
        }
        preparingPitch = true
        onPitchPreparing?("正在准备变调音轨…")
        let bvid = currentBVID
        Task { @MainActor in
            defer { self.preparingPitch = false }
            do {
                let file = try await self.service.audioFile(for: bvid)
                guard self.currentBVID == bvid, self.semitones != 0 else { return }
                self.pitchFile = file
                self.startPitchPipe(at: self.preciseTime, file: file)
            } catch {
                self.semitones = 0
                self.player.isMuted = self.isMuted
                self.onPitchError?("音轨没取下来（\(error.localizedDescription)）")
            }
        }
    }

    /// 播放器的真实位置（progress 是 0.5 秒刷一次，取它会有半秒误差）
    private var preciseTime: Double {
        let t = player.currentTime().seconds
        return t.isFinite ? max(0, t) : progress
    }

    private func startPitchPipe(at seconds: Double, file: URL) {
        // 让画面等声音：先停画面，出声后一起走，免得字幕跑在人声前面
        onPitchPreparing?("")
        player.pause()
        isPlaying = false
        autoStartPending = true
        player.isMuted = true
        pitchAudio.volume = isMuted ? 0 : volume
        pitchAudio.start(at: seconds, semitones: semitones, url: file, referer: "")
    }

    func setVolume(_ v: Double) {
        volume = min(1, max(0, v))
        applyVolume()
    }

    /// 所有出声的链路一起给增益：静音时直接置 0，不靠 AVPlayer.isMuted 一个开关
    private func applyVolume() {
        let g = Float(isMuted ? 0 : volume)
        player.volume = g
        sepPlayer.volume = g
        pitchAudio.volume = isMuted ? 0 : volume
    }

    func volumeUp() { setVolume(volume + 0.1) }
    func volumeDown() { setVolume(volume - 0.1) }

    func toggle() {
        if isPlaying {
            player.pause()
            pitchAudio.pause()
            if sepUsesPlayer { sepPlayer.pause() }
            isPlaying = false
        } else if player.currentItem != nil {
            player.play()
            isPlaying = true
            if sepUsesPlayer {
                sepPlayer.play()
            } else if semitones != 0 || sepMode {
                pitchAudio.resume()
            }
        }
    }

    func pause() {
        player.pause()
        pitchAudio.pause()
        if sepUsesPlayer { sepPlayer.pause() }
        isPlaying = false
    }

    /// 重唱：回到开头接着唱
    func restart() {
        guard player.currentItem != nil else { return }
        player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
        if sepUsesPlayer {
            sepPlayer.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
            sepPlayer.play()
        } else if semitones != 0 || sepMode {
            pitchAudio.seek(to: 0, playing: true)
        }
        player.play()
        isPlaying = true
    }

    func toggleMute() {
        isMuted.toggle()
        player.isMuted = isMuted || semitones != 0 || sepMode
        applyVolume()
        KTVLog.add("player: 静音=\(isMuted) vol=\(player.volume) sep=\(sepPlayer.volume) pitch=\(pitchAudio.volume)")
    }

    func stop() {
        cancelSwap()
        resetVocalCut()
        sepMode = false
        stopSepPlayer()
        player.pause()
        player.replaceCurrentItem(with: nil)
        pitchAudio.stop()
        autoStartPending = false
        preparingPitch = false
        pitchFile = nil
        currentBVID = ""
        isPlaying = false
        progress = 0
        duration = 0
        currentURL = nil
    }

    func seek(to seconds: Double) {
        guard seconds.isFinite else { return }
        let t = CMTime(seconds: seconds, preferredTimescale: 600)
        player.seek(to: t, toleranceBefore: .zero, toleranceAfter: .zero)
        if sepUsesPlayer {
            sepPlayer.seek(to: t, toleranceBefore: .zero, toleranceAfter: .zero)
        } else if semitones != 0 || sepMode {
            pitchAudio.seek(to: seconds, playing: isPlaying)
        }
    }
}
