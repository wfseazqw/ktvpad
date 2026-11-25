import AVFoundation

/// 第二路音频：升降调时才启用。
/// 做法：AVPlayer 只出画面（静音），这条管线从同一个 B 站地址读音频轨，
/// 走 AVAudioEngine + AVAudioUnitTimePitch，按半音改音高（不改时长）。
/// semitones == 0 时整条管线是关的，声音还是走 AVPlayer，避免多一路出声。
final class PitchAudioEngine {
    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private let timePitch = AVAudioUnitTimePitch()
    private let work = DispatchQueue(label: "com.wfseazqw.ktv.pitch", qos: .userInitiated)
    private let pcmFormat = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2)!

    private var asset: AVURLAsset?
    private var reader: AVAssetReader?
    private var output: AVAssetReaderTrackOutput?
    private var generation = 0
    private var playing = false
    private var primed = 0
    private var inFlight = 0
    private let maxInFlight = 8

    /// 出声失败（没有音轨、读不出来、引擎起不来）
    var onError: ((String) -> Void)?
    /// 第一次真正出声（每次 start 只回调一次）；用来让画面等声音，别让字幕跑到人声前面
    var onReady: (() -> Void)?

    /// 人声消除：变调那一路也照样消（画面静音，声音全在这条管线里）
    var vocalCut = false {
        didSet { if vocalCut { cutLowpass = 0 } }
    }
    private var cutLowpass: Float = 0
    private let cutAlpha: Float = 1 - expf(-2 * Float.pi * 150 / 44100)

    private var readyNotified = false
    /// 本地伴奏（真分离出来的 wav）：走 AVAudioFile + scheduleSegment，
    /// 比一边 AVAssetReader 抽帧一边塞 buffer 稳，少一堆线程和内存来回倒
    private var localURL: URL?
    private var localFile: AVAudioFile?
    private var engineFailed = false

    var volume: Double = 0.7 {
        didSet { engine.mainMixerNode.outputVolume = Float(max(0, min(1, volume))) }
    }

    init() {
        engine.attach(node)
        engine.attach(timePitch)
        engine.connect(node, to: timePitch, format: pcmFormat)
        engine.connect(timePitch, to: engine.mainMixerNode, format: pcmFormat)
        engine.prepare()
        engine.mainMixerNode.outputVolume = Float(volume)
    }

    // MARK: - 对外

    func start(at seconds: Double, semitones: Int, url: URL, referer: String) {
        let gen = nextGeneration()
        playing = true
        primed = 0
        inFlight = 0
        readyNotified = false
        timePitch.pitch = Float(max(-12, min(12, semitones))) * 100
        engine.mainMixerNode.outputVolume = Float(max(0, min(1, volume)))
        KTVLog.add("pitch: start \(url.lastPathComponent) @\(Int(max(0, seconds)))s semi=\(semitones)")

        work.async { [weak self] in
            guard let self = self, gen == self.generation else { return }
            let headers: [String: String] = [
                "Referer": referer,
                "User-Agent": BiliService.userAgent
            ]
            // 本地文件不走请求头；万一以后传的是远程地址，也还能用
            let isRemote = (url.scheme == "http" || url.scheme == "https")
            let a = AVURLAsset(url: url,
                               options: isRemote ? ["AVURLAssetHTTPHeaderFieldsKey": headers] : nil)
            self.asset = a

            var track: AVAssetTrack?
            let sem = DispatchSemaphore(value: 0)
            a.loadTracks(withMediaType: .audio) { tracks, _ in
                track = tracks?.first
                sem.signal()
            }
            _ = sem.wait(timeout: .now() + 20)
            guard gen == self.generation else { return }
            guard let t = track else {
                KTVLog.add("pitch: 没有音轨")
                self.report("这首歌没有音轨，只能看画面")
                return
            }
            KTVLog.add("pitch: 音轨取到")
            guard self.startReader(track: t, at: seconds, gen: gen) else {
                KTVLog.add("pitch: reader 起不来")
                self.report("调音音轨读不出来")
                return
            }
            KTVLog.add("pitch: reader 起来了")
            self.fill(gen: gen)
        }
    }

    /// 播本地 wav 伴奏。整首直接交给 playerNode 按文件流送，不走 AVAssetReader
    func startLocalFile(at seconds: Double, semitones: Int, file: URL) {
        let gen = nextGeneration()
        playing = true
        readyNotified = false
        engineFailed = false
        timePitch.pitch = Float(max(-12, min(12, semitones))) * 100
        engine.mainMixerNode.outputVolume = Float(max(0, min(1, volume)))
        localURL = file
        localFile = nil
        asset = nil
        KTVLog.add("pitch: startLocal \(file.lastPathComponent) @\(Int(max(0, seconds)))s")
        work.async { [weak self] in
            guard let self = self, gen == self.generation else { return }
            do {
                let af = try AVAudioFile(forReading: file,
                                         commonFormat: .pcmFormatFloat32,
                                         interleaved: false)
                guard abs(af.processingFormat.sampleRate - 44100) < 1 else {
                    KTVLog.add("pitch: 伴奏采样率不对 \(af.processingFormat.sampleRate)")
                    self.report("伴奏文件采样率不对")
                    return
                }
                self.localFile = af
                KTVLog.add("pitch: 伴奏打开，\(af.length) 帧")
                self.playLocal(from: seconds, gen: gen)
            } catch {
                KTVLog.add("pitch: 伴奏打不开 \(error.localizedDescription)")
                self.report("伴奏文件读不出来")
            }
        }
    }

    private func playLocal(from seconds: Double, gen: Int) {
        guard gen == generation, let f = localFile else { return }
        let sr = f.processingFormat.sampleRate
        var startFrame = AVAudioFramePosition(max(0, seconds) * sr)
        if startFrame >= f.length - 1 { startFrame = 0 }
        let remain = AVAudioFrameCount(max(0, f.length - startFrame))
        node.stop()
        do {
            if !engine.isRunning { try engine.start() }
        } catch {
            KTVLog.add("pitch: 引擎起不来 \(error.localizedDescription)")
            report("伴奏放不出来（音频引擎没起来）")
            return
        }
        node.scheduleSegment(f, startingFrame: startFrame, frameCount: remain, at: nil, completionHandler: nil)
        if playing {
            node.play()
            if !readyNotified {
                readyNotified = true
                KTVLog.add("pitch: 第一声出来了")
                DispatchQueue.main.async { [weak self] in self?.onReady?() }
            }
        } else {
            node.pause()
        }
        KTVLog.add("pitch: 本地伴奏开播 from \(startFrame) 余 \(remain) 帧")
    }

    func seek(to seconds: Double, playing shouldPlay: Bool) {
        if localURL != nil, localFile != nil {
            let gen = nextGeneration()
            self.playing = shouldPlay
            work.async { [weak self] in
                guard let self = self, gen == self.generation else { return }
                self.playLocal(from: seconds, gen: gen)
            }
            return
        }
        guard let a = asset else { return }
        let gen = nextGeneration()
        playing = shouldPlay
        primed = 0
        inFlight = 0
        work.async { [weak self] in
            guard let self = self, gen == self.generation else { return }
            var track: AVAssetTrack?
            let sem = DispatchSemaphore(value: 0)
            a.loadTracks(withMediaType: .audio) { tracks, _ in
                track = tracks?.first
                sem.signal()
            }
            _ = sem.wait(timeout: .now() + 20)
            guard gen == self.generation, let t = track else { return }
            guard self.startReader(track: t, at: seconds, gen: gen) else { return }
            self.fill(gen: gen)
        }
    }

    func pause() {
        playing = false
        node.pause()
    }

    /// 已经在这条管线上时，直接改音高（不用重开，手感是即时的）
    func setPitch(_ semitones: Int) {
        timePitch.pitch = Float(max(-12, min(12, semitones))) * 100
    }

    func resume() {
        if localURL != nil, localFile != nil {
            playing = true
            do {
                if !engine.isRunning { try engine.start() }
            } catch {
                KTVLog.add("pitch: resume 引擎起不来")
                return
            }
            if !node.isPlaying { node.play() }
            return
        }
        guard reader != nil else { return }
        playing = true
        if !node.isPlaying {
            if !engine.isRunning { try? engine.start() }
            node.play()
        }
        let gen = generation
        work.async { [weak self] in
            self?.fill(gen: gen)
        }
    }

    func stop() {
        nextGeneration()
        playing = false
        primed = 0
        inFlight = 0
        localURL = nil
        localFile = nil
        if engine.isRunning { engine.stop() }
    }

    // MARK: - 内部

    @discardableResult
    private func nextGeneration() -> Int {
        generation += 1
        let gen = generation
        reader?.cancelReading()
        reader = nil
        output = nil
        // node 的停放在读线程上做，避免和正在 scheduleBuffer 的线程抢
        work.async { [weak self] in
            guard let self = self, gen == self.generation else { return }
            self.node.stop()
        }
        return gen
    }

    private func startReader(track: AVAssetTrack, at seconds: Double, gen: Int) -> Bool {
        guard let a = asset else { return false }
        guard let r = try? AVAssetReader(asset: a) else { return false }
        let start = CMTime(seconds: max(0, seconds), preferredTimescale: 600)
        r.timeRange = CMTimeRange(start: start,
                                  duration: CMTime(seconds: 4 * 3600, preferredTimescale: 600))

        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatLinearPCM),
            AVSampleRateKey: 44100.0,
            AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: true
        ]
        let out = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
        out.alwaysCopiesSampleData = false
        guard r.canAdd(out) else { return false }
        r.add(out)
        guard r.startReading() else { return false }
        reader = r
        output = out
        return true
    }

    /// 一边读一边塞进 playerNode；同时最多排 8 个 buffer，防止把整首歌都读进内存
    private func fill(gen: Int) {
        guard gen == generation, playing else { return }
        guard let out = output, let r = reader, r.status == .reading else { return }

        while inFlight < maxInFlight {
            guard let sb = out.copyNextSampleBuffer(), let buf = self.makeBuffer(sb) else { break }
            inFlight += 1
            node.scheduleBuffer(buf) { [weak self] in
                guard let self = self else { return }
                self.work.async {
                    self.inFlight = max(0, self.inFlight - 1)
                    self.fill(gen: gen)
                }
            }
            primed += 1
            if !node.isPlaying && primed >= 6 {
                if !engine.isRunning {
                    do {
                        try engine.start()
                    } catch {
                        if !engineFailed {
                            engineFailed = true
                            KTVLog.add("pitch: 引擎起不来 \(error.localizedDescription)")
                            report("伴奏放不出来（音频引擎没起来）")
                        }
                        return
                    }
                }
                guard engine.isRunning else {
                    if !engineFailed {
                        engineFailed = true
                        KTVLog.add("pitch: 引擎没在跑，先不硬 play")
                        report("伴奏放不出来（音频引擎没起来）")
                    }
                    return
                }
                node.play()
                if !readyNotified {
                    KTVLog.add("pitch: 第一声出来了")
                    readyNotified = true
                    DispatchQueue.main.async { [weak self] in self?.onReady?() }
                }
            }
        }
    }

    private func makeBuffer(_ sb: CMSampleBuffer) -> AVAudioPCMBuffer? {
        guard let fd = CMSampleBufferGetFormatDescription(sb),
              let asbdPtr = CMAudioFormatDescriptionGetStreamBasicDescription(fd) else { return nil }
        let asbd = asbdPtr.pointee
        guard (asbd.mFormatFlags & kAudioFormatFlagIsFloat) != 0,
              asbd.mChannelsPerFrame == pcmFormat.channelCount else { return nil }

        let frames = CMSampleBufferGetNumSamples(sb)
        guard frames > 0, let buf = AVAudioPCMBuffer(pcmFormat: pcmFormat,
                                                     frameCapacity: AVAudioFrameCount(frames)) else { return nil }
        buf.frameLength = AVAudioFrameCount(frames)

        let listSize = AudioBufferList.sizeInBytes(maximumBuffers: Int(pcmFormat.channelCount))
        let raw = UnsafeMutableRawPointer.allocate(byteCount: listSize,
                                                   alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        let ablPtr = raw.assumingMemoryBound(to: AudioBufferList.self)
        let srcList = UnsafeMutableAudioBufferListPointer(ablPtr)

        var block: CMBlockBuffer?
        let status = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sb,
            bufferListSizeNeededOut: nil,
            bufferListOut: ablPtr,
            bufferListSize: listSize,
            blockBufferAllocator: nil,
            blockBufferMemoryAllocator: nil,
            flags: 0,
            blockBufferOut: &block
        )
        guard status == noErr else { return nil }

        let dstList = UnsafeMutableAudioBufferListPointer(buf.mutableAudioBufferList)
        guard dstList.count == srcList.count else { return nil }
        for i in 0..<srcList.count {
            guard let src = srcList[i].mData, let dst = dstList[i].mData else { return nil }
            let n = Int(min(srcList[i].mDataByteSize, dstList[i].mDataByteSize))
            memcpy(dst, src, n)
            dstList[i].mDataByteSize = UInt32(n)
        }

        // 人声消除：左右相减抵消中置人声，低频补回来
        if vocalCut, let ch0 = buf.floatChannelData?[0], let ch1 = buf.floatChannelData?[1] {
            let frames = Int(buf.frameLength)
            for i in 0..<frames {
                let mid = (ch0[i] + ch1[i]) * 0.5
                cutLowpass += cutAlpha * (mid - cutLowpass)
                let v = (ch0[i] - ch1[i]) * 0.5 + cutLowpass
                ch0[i] = v
                ch1[i] = v
            }
        }
        return buf
    }

    private func report(_ msg: String) {
        KTVLog.add("pitch: 报错 " + msg)
        DispatchQueue.main.async { [weak self] in
            self?.onError?(msg)
        }
    }
}
