import Foundation
import AVFoundation
import SherpaOnnx
#if canImport(sherpa_onnx)
import sherpa_onnx
#endif

/// 本机人声分离：把 B 站原唱音轨拆成“人声 / 伴奏”，伴奏单独存成 wav 反复用。
/// 模型（UVR MDX-Net KARA，约 28MB）第一次用时下载，之后完全离线。
/// 为了不让整首歌一次性算死，按 20 秒一段切开算，边算边报进度，单段太慢会直接放弃。
final class VocalSeparator {
    static let shared = VocalSeparator()

    enum SepError: LocalizedError {
        case modelDownload
        case noAudioTrack
        case decodeFailed
        case modelLoadFailed
        case separateFailed
        case cancelled
        case tooSlow

        var errorDescription: String? {
            switch self {
            case .modelDownload: return "分离模型没下下来（检查一下网络）"
            case .noAudioTrack: return "这版读不到音轨"
            case .decodeFailed: return "音轨解码失败"
            case .modelLoadFailed: return "分离模型加载失败"
            case .separateFailed: return "人声分离没跑起来"
            case .cancelled: return "分离已取消"
            case .tooSlow: return "这台机器跑这个模型太慢（5 秒音频算了 2 分半以上），先换回消音模式"
            }
        }
    }

    private let work = DispatchQueue(label: "com.wfseazqw.ktv.separator", qos: .userInitiated)
    private var engine: OpaquePointer?
    private var engineModelPath: String?
    private var modelPathC: UnsafeMutablePointer<CChar>?
    private var cancelFlag = false

    static let modelFileName = "UVR_MDXNET_KARA.onnx"
    static let modelDownloadURL = URL(string:
        "https://github.com/k2-fsa/sherpa-onnx/releases/download/source-separation-models/UVR_MDXNET_KARA.onnx")!

    /// 分段长度（采样点）：5 秒。KARA 模型原生段长约 5.9 秒，喂进去不超过这个长度，
    /// 内存就压在 1.2GB 不涨；喂 20 秒一段，每段要额外吃近 2GB，手机上直接被系统杀掉。
    private static let chunkFrames = 44100 * 5
    /// 段与段之间做 12ms 淡入淡出，避免接缝“咔”一声
    private static let fadeFrames = 512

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
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        // 文件在不算数：得能打开、长度像首歌。上次崩溃留下的半截文件直接扔掉重算
        if let af = try? AVAudioFile(forReading: url), af.length > 44100 * 10 {
            return url
        }
        KTVLog.add("cache: \(bvid) 的伴奏文件用不了，删掉重算")
        try? FileManager.default.removeItem(at: url)
        return nil
    }

    /// 叫停正在算的那首（换歌的时候调用）
    func cancel() { cancelFlag = true }

    // MARK: - 对外

    /// 分离一首歌，返回伴奏 wav。progress 用来往界面上写进度文字。
    func instrumental(for bvid: String,
                      progress: @escaping (String) -> Void) async throws -> URL {
        cancelFlag = false
        KTVLog.add("sep start \(bvid) " + KTVMem.desc())
        if let cached = cachedInstrumental(for: bvid) {
            KTVLog.add("sep use cache " + KTVMem.desc())
            return cached
        }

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

        KTVLog.add("sep decode ok \(source.left.count) frames " + KTVMem.desc())
        let out = cacheDirectory.appendingPathComponent("\(bvid)-inst.wav")
        progress("正在分离人声…")
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            work.async {
                do {
                    try self.separateChunked(left: source.left, right: source.right,
                                             output: out, progress: progress)
                    cont.resume(returning: ())
                } catch {
                    cont.resume(throwing: error)
                }
            }
        }
        if (try? AVAudioFile(forReading: out)) == nil {
            KTVLog.add("wav: AVAudioFile 打不开 \(out.lastPathComponent)")
            try? FileManager.default.removeItem(at: out)
            throw SepError.decodeFailed
        }
        KTVLog.add("wav: AVAudioFile 打开正常")
        trimCache()
        return out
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

        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 60
        cfg.timeoutIntervalForResource = 240
        let session = URLSession(configuration: cfg)
        defer { session.invalidateAndCancel() }

        var lastError: Error?
        let candidates: [URL?] = [
            Self.modelDownloadURL,
            URL(string: "https://gh-proxy.com/" + Self.modelDownloadURL.absoluteString)
        ]
        for url in candidates {
            guard let url = url else { continue }
            do {
                let (tmp, _) = try await session.download(from: url)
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
        guard let e = createEngine(modelPath: path) else {
            throw SepError.modelLoadFailed
        }
        engine = e
        engineModelPath = path
        KTVLog.add("sep engine created " + KTVMem.desc())
        return e
    }

    private func createEngine(modelPath: String) -> OpaquePointer? {
        var cfg = SherpaOnnxOfflineSourceSeparationConfig()
        if let old = modelPathC { free(old) }
        let cPath = strdup(modelPath)!
        modelPathC = cPath
        cfg.model.spleeter.vocals = nil
        cfg.model.spleeter.accompaniment = nil
        cfg.model.uvr.model = UnsafePointer(cPath)
        cfg.model.num_threads = 4
        cfg.model.debug = 0
        cfg.model.provider = nil
        return withUnsafePointer(to: &cfg) { ptr in
            SherpaOnnxCreateOfflineSourceSeparation(ptr)
        }
    }

    // MARK: - 分段分离

    private func separateChunked(left: [Float], right: [Float], output: URL,
                                 progress: @escaping (String) -> Void) throws {
        let engine = try makeEngine()
        let total = min(left.count, right.count)
        guard total > 0 else { throw SepError.decodeFailed }

        var outL = [Float](repeating: 0, count: total)
        var outR = [Float](repeating: 0, count: total)
        let chunk = Self.chunkFrames
        let fade = Self.fadeFrames
        let chunkCount = (total + chunk - 1) / chunk
        var offset = 0
        var index = 1

        while offset < total {
            if cancelFlag { throw SepError.cancelled }
            let len = min(chunk, total - offset)
            let t0 = Date()
            KTVLog.add("sep chunk \(index)/\(chunkCount) begin off=\(offset) len=\(len) " + KTVMem.desc())

            let outPtr: UnsafePointer<SherpaOnnxSourceSeparationOutput>? = left.withUnsafeBufferPointer { lb in
                right.withUnsafeBufferPointer { rb in
                    let chans: [UnsafePointer<Float>?] = [lb.baseAddress! + offset,
                                                         rb.baseAddress! + offset]
                    return chans.withUnsafeBufferPointer { cp in
                        SherpaOnnxOfflineSourceSeparationProcess(engine,
                                                                cp.baseAddress,
                                                                Int32(2),
                                                                Int32(len),
                                                                Int32(44100))
                    }
                }
            }
            guard let out = outPtr else {
                KTVLog.add("sep chunk \(index) process returned null " + KTVMem.desc())
                throw SepError.separateFailed
            }
            let numStems = Int(out.pointee.num_stems)
            KTVLog.add("sep chunk \(index)/\(chunkCount) proc \(String(format: "%.2f", Date().timeIntervalSince(t0)))s stems=\(numStems) " + KTVMem.desc())
            guard numStems >= 1 else {
                SherpaOnnxDestroySourceSeparationOutput(out)
                throw SepError.separateFailed
            }
            let stemIdx = numStems >= 2 ? 1 : 0
            let stem = out.pointee.stems[stemIdx]
            let channels = Int(stem.num_channels)
            let frames = min(len, Int(stem.n))
            guard frames > 0, let samples = stem.samples, let ch0 = samples[0] else {
                SherpaOnnxDestroySourceSeparationOutput(out)
                throw SepError.separateFailed
            }
            let ch1: UnsafeMutablePointer<Float>? = channels >= 2 ? samples[1] : nil

            for i in 0..<frames {
                let l = ch0[i]
                let r = ch1?[i] ?? ch0[i]
                outL[offset + i] = l
                outR[offset + i] = r
            }
            SherpaOnnxDestroySourceSeparationOutput(out)
            KTVLog.add("sep chunk \(index)/\(chunkCount) copied \(frames) frames " + KTVMem.desc())

            // 接缝淡入淡出
            if offset > 0 {
                for i in 0..<min(fade, frames) {
                    let g = Float(i) / Float(fade)
                    outL[offset + i] *= g
                    outR[offset + i] *= g
                }
            }
            if offset + frames < total {
                for i in 0..<min(fade, frames) {
                    let g = Float(i) / Float(fade)
                    outL[offset + frames - 1 - i] *= g
                    outR[offset + frames - 1 - i] *= g
                }
            }

            let elapsed = Date().timeIntervalSince(t0)
            if elapsed > 150 {
                throw SepError.tooSlow
            }

            offset += frames
            let pct = Int(Double(offset) / Double(total) * 100)
            progress("正在分离人声 \(pct)%（第 \(index)/\(chunkCount) 段，本段 \(Int(elapsed)) 秒）")
            index += 1
            if frames < len { break }
        }

        if cancelFlag { throw SepError.cancelled }
        KTVLog.add("sep: 分离算完 \(total) 帧 / \(chunkCount) 段，准备写 wav")
        writeWav(left: outL, right: outR, frames: total, to: output)
        KTVLog.add("sep wav written " + KTVMem.desc())
        KTVLog.add("sep: wav 写完 \(total) 帧")
    }

    private func writeWav(left: [Float], right: [Float], frames: Int, to url: URL) {
        let fm = FileManager.default
        if fm.fileExists(atPath: url.path) { try? fm.removeItem(at: url) }
        fm.createFile(atPath: url.path, contents: nil)
        guard let fh = FileHandle(forWritingAtPath: url.path) else {
            KTVLog.add("wav: 文件建不出来")
            return
        }
        defer { try? fh.close() }

        let dataBytes = frames * 2 * 2
        var header = Data()
        func append32(_ v: UInt32) {
            header.append(contentsOf: [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF), UInt8((v >> 16) & 0xFF), UInt8((v >> 24) & 0xFF)])
        }
        func append16(_ v: UInt16) {
            header.append(contentsOf: [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF)])
        }
        header.append(contentsOf: Array("RIFF".utf8))
        append32(UInt32(36 + dataBytes))
        header.append(contentsOf: Array("WAVEfmt ".utf8))
        append32(16)
        append16(1)
        append16(2)
        append32(44100)
        append32(UInt32(44100 * 2 * 2))
        append16(4)
        append16(16)
        header.append(contentsOf: Array("data".utf8))
        append32(UInt32(dataBytes))
        fh.write(header)

        // 边转 16bit 边写盘，一次只占 8192 帧（32KB）；
        // 之前是把整首转成 [Int16] 再拼一个 42MB 的 Data，写文件那一下要多占一百多兆
        var block = [Int16](repeating: 0, count: 8192 * 2)
        var i = 0
        while i < frames {
            let n = min(8192, frames - i)
            for k in 0..<n {
                let l = max(-1, min(1, left[i + k]))
                let r = max(-1, min(1, right[i + k]))
                block[k * 2] = Int16(l * 32767)
                block[k * 2 + 1] = Int16(r * 32767)
            }
            block.withUnsafeBufferPointer { buf in
                if let base = buf.baseAddress {
                    fh.write(Data(bytes: UnsafeRawPointer(base), count: n * 4))
                }
            }
            i += n
        }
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
