import Foundation
import AVFoundation
import SherpaOnnx
#if canImport(sherpa_onnx)
import sherpa_onnx
#endif

/// 本机人声分离：把 B 站原唱音轨拆成“人声 / 伴奏”，伴奏单独存成 wav 反复用。
/// 模型（UVR MDX-Net KARA，约 28MB）第一次用时下载，之后完全离线。
/// 底层直接用 sherpa-onnx 的 C 接口（Swift 包装类在 SPM 包里不是 public）。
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
    private var engine: OpaquePointer?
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
        let source = try await withCheckedThrowingContinuation { (cont: CheckedContinuation<(left: [Float], right: [Float]), Error>) in
            work.async {
                do {
                    let samples = try Self.decodeToStereo(audio)
                    cont.resume(returning: samples)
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
                    try self.separate(left: source.left, right: source.right, output: out)
                    cont.resume(returning: out)
                } catch {
                    cont.resume(throwing: error)
                }
            }
        }
        trimCache()
        return instrumental
    }

    /// 清掉某一首的分离缓存
    func clearCache(for bvid: String) {
        let fm = FileManager.default
        try? fm.removeItem(at: cacheDirectory.appendingPathComponent("\(bvid)-inst.wav"))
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
        let candidates: [URL?] = [
            Self.modelDownloadURL,
            URL(string: "https://gh-proxy.com/" + Self.modelDownloadURL.absoluteString)
        ]
        for url in candidates {
            guard let url = url else { continue }
            do {
                let (tmp, _) = try await URLSession.shared.download(from: url)
                let attrs = try? fm.attributesOfItem(atPath: tmp.path)
                let size = (attrs?[.size] as? Int) ?? 0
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

    private func makeEngine() throws -> OpaquePointer {
        let path = modelURL.path
        if let e = engine, engineModelPath == path { return e }
        guard let e = Self.createEngine(modelPath: path) else { throw SepError.modelLoadFailed }
        engine = e
        engineModelPath = path
        return e
    }

    private static func createEngine(modelPath: String) -> OpaquePointer? {
        var cfg = SherpaOnnxOfflineSourceSeparationConfig()
        let cPath = strdup(modelPath)!
        defer { free(cPath) }
        cfg.model.spleeter.vocals = nil
        cfg.model.spleeter.accompaniment = nil
        cfg.model.uvr.model = UnsafePointer(cPath)
        cfg.model.num_threads = 2
        cfg.model.debug = 0
        cfg.model.provider = nil
        return withUnsafePointer(to: &cfg) { ptr in
            SherpaOnnxCreateOfflineSourceSeparation(ptr)
        }
    }

    private func separate(left: [Float], right: [Float], output: URL) throws {
        let engine = try makeEngine()
        let n = min(left.count, right.count)
        guard n > 0 else { throw SepError.decodeFailed }

        var l = left
        var r = right
        let outPtr: UnsafePointer<SherpaOnnxSourceSeparationOutput>? = l.withUnsafeBufferPointer { lb in
            r.withUnsafeBufferPointer { rb in
                let chans: [UnsafePointer<Float>?] = [lb.baseAddress, rb.baseAddress]
                return chans.withUnsafeBufferPointer { cp in
                    SherpaOnnxOfflineSourceSeparationProcess(engine,
                                                            cp.baseAddress,
                                                            Int32(2),
                                                            Int32(n),
                                                            Int32(44100))
                }
            }
        }
        guard let out = outPtr else { throw SepError.separateFailed }
        defer { SherpaOnnxDestroySourceSeparationOutput(out) }

        let numStems = Int(out.pointee.num_stems)
        guard numStems >= 1 else { throw SepError.separateFailed }
        // 0 = 人声，1 = 伴奏（非人声）；只有一个 stem 时就用它
        let stemIndex = numStems >= 2 ? 1 : 0
        let stem = out.pointee.stems[stemIndex]
        let channels = Int(stem.num_channels)
        let frames = Int(stem.n)
        guard channels >= 1, frames > 0, let ch0 = stem.samples?[0] else {
            throw SepError.separateFailed
        }
        let ch1 = channels >= 2 ? stem.samples?[1] : nil

        var interleaved = [Int16](repeating: 0, count: frames * 2)
        for i in 0..<frames {
            let lv = max(-1, min(1, ch0[i]))
            let rv = max(-1, min(1, ch1?[i] ?? ch0[i]))
            interleaved[i * 2] = Int16(lv * 32767)
            interleaved[i * 2 + 1] = Int16(rv * 32767)
        }

        writeWav(interleaved: interleaved, frames: frames, to: output)
    }

    private func writeWav(interleaved: [Int16], frames: Int, to url: URL) {
        let fm = FileManager.default
        if fm.fileExists(atPath: url.path) { try? fm.removeItem(at: url) }
        var data = Data()
        let dataBytes = frames * 2 * 2
        func append32(_ v: UInt32) { data.append(contentsOf: [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF), UInt8((v >> 16) & 0xFF), UInt8((v >> 24) & 0xFF)]) }
        func append16(_ v: UInt16) { data.append(contentsOf: [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF)]) }
        data.append(contentsOf: Array("RIFF".utf8))
        append32(UInt32(36 + dataBytes))
        data.append(contentsOf: Array("WAVEfmt ".utf8))
        append32(16)
        append16(1)
        append16(2)
        append32(44100)
        append32(UInt32(44100 * 2 * 2))
        append16(4)
        append16(16)
        data.append(contentsOf: Array("data".utf8))
        append32(UInt32(dataBytes))
        interleaved.withUnsafeBufferPointer { buf in
            if let base = buf.baseAddress {
                data.append(contentsOf: UnsafeBufferPointer(start: UnsafeRawPointer(base).assumingMemoryBound(to: UInt8.self),
                                                           count: dataBytes))
            }
        }
        try? data.write(to: url, options: .atomic)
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

    /// 把 m4a/aac 解成 44.1kHz 双声道浮点样本（分离模型只吃 44.1k 立体声）
    private static func decodeToStereo(_ input: URL) throws -> (left: [Float], right: [Float]) {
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

        let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2)!
        var left: [Float] = []
        var right: [Float] = []
        while let sb = out.copyNextSampleBuffer() {
            guard let buf = makeBuffer(sb, format: format),
                  let ch0 = buf.floatChannelData?[0],
                  let ch1 = buf.floatChannelData?[1] else { continue }
            let frames = Int(buf.frameLength)
            left.append(contentsOf: UnsafeBufferPointer(start: ch0, count: frames))
            right.append(contentsOf: UnsafeBufferPointer(start: ch1, count: frames))
        }
        if reader.status == .failed { throw SepError.decodeFailed }
        guard !left.isEmpty else { throw SepError.decodeFailed }
        return (left, right)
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
