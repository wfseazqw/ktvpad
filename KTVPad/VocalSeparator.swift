import Foundation
import AVFoundation
import SherpaOnnx

/// 本机人声分离：把 B 站原唱音轨拆成“人声 / 伴奏”，伴奏单独存成 wav 反复用。
/// 模型（UVR MDX-Net KARA，约 28MB）第一次用时下载，之后完全离线。
final class VocalSeparator {
    static let shared = VocalSeparator()

    enum SepError: LocalizedError {
        case modelDownload
        case noAudioTrack
        case decodeFailed
        case modelLoadFailed
        case separateFailed

        var errorDescription: String? {
            switch self {
            case .modelDownload: return "分离模型没下下来（检查一下网络）"
            case .noAudioTrack: return "这版读不到音轨"
            case .decodeFailed: return "音轨解码失败"
            case .modelLoadFailed: return "分离模型加载失败"
            case .separateFailed: return "人声分离没跑起来"
            }
        }
    }

    private let work = DispatchQueue(label: "com.wfseazqw.ktv.separator", qos: .userInitiated)
    private var engine: SourceSeparator?
    private var engineModelPath: String?

    static let modelFileName = "UVR_MDXNET_KARA.onnx"
    static let modelDownloadURL = URL(string:
        "https://github.com/k2-fsa/sherpa-onnx/releases/download/source-separation-models/UVR_MDXNET_KARA.onnx")!

    // MARK: - 路径

    private var modelDirectory: URL {
        let fm = FileManager.default
        let base = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("KTVModels", isDirectory: true)
        if !fm.fileExists(atPath: dir.path) {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    private var modelURL: URL { modelDirectory.appendingPathComponent(Self.modelFileName) }

    private var cacheDirectory: URL {
        let fm = FileManager.default
        let base = fm.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("KTVSep", isDirectory: true)
        if !fm.fileExists(atPath: dir.path) {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    /// 已经分离好的伴奏（没有就返回 nil）
    func cachedInstrumental(for bvid: String) -> URL? {
        guard !bvid.isEmpty else { return nil }
        let url = cacheDirectory.appendingPathComponent("\(bvid)-inst.wav")
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    // MARK: - 对外

    /// 分离一首歌，返回伴奏 wav。progress 用来往界面上写进度文字。
    func instrumental(for bvid: String,
                      progress: @escaping (String) -> Void) async throws -> URL {
        if let cached = cachedInstrumental(for: bvid) { return cached }

        try await ensureModel(progress: progress)

        progress("正在下载音轨…")
        let audio = try await BiliService.shared.audioFile(for: bvid)

        progress("正在解码音轨…")
        let sourceWav = try await withCheckedThrowingContinuation { (cont: CheckedContinuation<URL, Error>) in
            work.async {
                do {
                    let out = self.cacheDirectory.appendingPathComponent("\(bvid)-src.wav")
                    try Self.decodeToWav(audio, output: out)
                    cont.resume(returning: out)
                } catch {
                    cont.resume(throwing: error)
                }
            }
        }

        progress("正在分离人声，这首歌要等一会儿…")
        let instrumental = try await withCheckedThrowingContinuation { (cont: CheckedContinuation<URL, Error>) in
            work.async {
                do {
                    let out = self.cacheDirectory.appendingPathComponent("\(bvid)-inst.wav")
                    try self.separate(source: sourceWav, output: out)
                    try? FileManager.default.removeItem(at: sourceWav)
                    cont.resume(returning: out)
                } catch {
                    cont.resume(throwing: error)
                }
            }
        }
        trimCache()
        return instrumental
    }

    /// 清掉某一首的分离缓存（暂时不用，留着给以后“重算”用）
    func clearCache(for bvid: String) {
        let fm = FileManager.default
        for name in ["\(bvid)-inst.wav", "\(bvid)-src.wav"] {
            try? fm.removeItem(at: cacheDirectory.appendingPathComponent(name))
        }
    }

    // MARK: - 模型

    private func ensureModel(progress: @escaping (String) -> Void) async throws {
        let fm = FileManager.default
        let path = modelURL
        if fm.fileExists(atPath: path.path) {
            let attrs = try? fm.attributesOfItem(atPath: path.path)
            let size = (attrs?[.size] as? Int) ?? 0
            if size > 1_000_000 { return }
        }
        progress("第一次用要下分离模型（约 28MB），下完以后就不用再下了…")
        var lastError: Error?
        for url in [Self.modelDownloadURL,
                    URL(string: "https://gh-proxy.com/" + Self.modelDownloadURL.absoluteString)] {
            guard let url = url else { continue }
            do {
                let (tmp, _) = try await URLSession.shared.download(from: url)
                let size = (try? fm.attributesOfItem(atPath: tmp.path)[.size] as? Int) ?? 0
                guard size > 1_000_000 else { throw SepError.modelDownload }
                if fm.fileExists(atPath: path.path) { try? fm.removeItem(at: path) }
                try fm.moveItem(at: tmp, to: path)
                return
            } catch {
                lastError = error
            }
        }
        throw lastError ?? SepError.modelDownload
    }

    private func makeEngine() throws -> SourceSeparator {
        let path = modelURL.path
        if let e = engine, engineModelPath == path { return e }
        let config = SourceSeparationConfig(
            uvr: SourceSeparationConfig.Uvr(model: path),
            numThreads: 2,
            debug: false,
            provider: "cpu"
        )
        guard let e = SourceSeparator(config: config) else { throw SepError.modelLoadFailed }
        engine = e
        engineModelPath = path
        return e
    }

    private func separate(source: URL, output: URL) throws {
        guard let audio = AudioData(filename: source.path) else { throw SepError.decodeFailed }
        let separator = try makeEngine()
        guard let stems = separator.process(buffer: audio), !stems.isEmpty else {
            throw SepError.separateFailed
        }
        // 0 = 人声，1 = 伴奏（非人声）；只有一个 stem 时就用它
        let inst = stems.count >= 2 ? stems[1] : stems[0]
        if FileManager.default.fileExists(atPath: output.path) {
            try? FileManager.default.removeItem(at: output)
        }
        guard inst.save(to: output.path) else { throw SepError.separateFailed }
    }

    /// 只留最近 6 首的伴奏，别把手机塞满
    private func trimCache() {
        let fm = FileManager.default
        let files = (try? fm.contentsOfDirectory(at: cacheDirectory,
                                                includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        let insts = files.filter { $0.pathExtension == "wav" && $0.lastPathComponent.hasSuffix("-inst.wav") }
        guard insts.count > 6 else { return }
        let sorted = insts.sorted {
            let a = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let b = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return a > b
        }
        for old in sorted.dropFirst(6) { try? fm.removeItem(at: old) }
    }

    // MARK: - 解码

    /// 把 m4a/aac 解成 44.1kHz 双声道 16bit wav（分离模型只吃这个格式）
    private static func decodeToWav(_ input: URL, output: URL) throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: output.path) { try? fm.removeItem(at: output) }

        let asset = AVURLAsset(url: input)
        var track: AVAssetTrack?
        let sem = DispatchSemaphore(value: 0)
        asset.loadTracks(withMediaType: .audio) { tracks, _ in
            track = tracks?.first
            sem.signal()
        }
        _ = sem.wait(timeout: .now() + 30)
        guard let t = track else { throw SepError.noAudioTrack }

        let reader = try AVAssetReader(asset: asset)
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatLinearPCM),
            AVSampleRateKey: 44100.0,
            AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: true
        ]
        let out = AVAssetReaderTrackOutput(track: t, outputSettings: settings)
        out.alwaysCopiesSampleData = false
        guard reader.canAdd(out) else { throw SepError.decodeFailed }
        reader.add(out)
        guard reader.startReading() else { throw SepError.decodeFailed }

        let fileSettings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatLinearPCM),
            AVSampleRateKey: 44100.0,
            AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ]
        let writer = try AVAudioFile(forWriting: output, settings: fileSettings)

        let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2)!
        while let sb = out.copyNextSampleBuffer() {
            guard let buf = makeBuffer(sb, format: format) else { continue }
            try writer.write(from: buf)
        }
        if reader.status == .failed { throw SepError.decodeFailed }
    }

    private static func makeBuffer(_ sb: CMSampleBuffer, format: AVAudioFormat) -> AVAudioPCMBuffer? {
        guard let fd = CMSampleBufferGetFormatDescription(sb),
              let asbdPtr = CMAudioFormatDescriptionGetStreamBasicDescription(fd) else { return nil }
        let asbd = asbdPtr.pointee
        guard (asbd.mFormatFlags & kAudioFormatFlagIsFloat) != 0,
              asbd.mChannelsPerFrame == format.channelCount else { return nil }
        let frames = CMSampleBufferGetNumSamples(sb)
        guard frames > 0,
              let buf = AVAudioPCMBuffer(pcmFormat: format,
                                         frameCapacity: AVAudioFrameCount(frames)) else { return nil }
        buf.frameLength = AVAudioFrameCount(frames)

        let listSize = AudioBufferList.sizeInBytes(maximumBuffers: Int(format.channelCount))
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
        return buf
    }
}
