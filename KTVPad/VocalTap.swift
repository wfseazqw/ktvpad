import AVFoundation
import MediaToolbox

/// 人声消除的状态（挂在 MTAudioProcessingTap 上，跟着音频回调线程用）
final class VocalTapContext {
    var enabled = false
    var alpha: Float = 0.02
    var lowpass: Float = 0
    var isFloat = true
    var isSigned = true
    var nonInterleaved = false
    var channels = 2
}

// MARK: - C 回调（必须是文件级函数，闭包会“captures context”编译不过）

private func vocalTapInit(_ tap: MTAudioProcessingTap,
                          _ clientInfo: UnsafeMutableRawPointer?,
                          _ storage: UnsafeMutablePointer<UnsafeMutableRawPointer?>) {
    storage.pointee = clientInfo
}

private func vocalTapFinalize(_ tap: MTAudioProcessingTap) {
    Unmanaged<VocalTapContext>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).release()
}

private func vocalTapPrepare(_ tap: MTAudioProcessingTap,
                             _ maxFrames: CMItemCount,
                             _ format: UnsafePointer<AudioStreamBasicDescription>) {
    let ctx = Unmanaged<VocalTapContext>
        .fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
    let asbd = format.pointee
    ctx.isFloat = (asbd.mFormatFlags & kAudioFormatFlagIsFloat) != 0
    ctx.isSigned = (asbd.mFormatFlags & kAudioFormatFlagIsSignedInteger) != 0
    ctx.nonInterleaved = (asbd.mFormatFlags & kAudioFormatFlagIsNonInterleaved) != 0
    ctx.channels = Int(asbd.mChannelsPerFrame)
    if asbd.mSampleRate > 0 {
        ctx.alpha = 1 - expf(-2 * Float.pi * VocalTap.cutoffHz / Float(asbd.mSampleRate))
    }
    ctx.lowpass = 0
}

private func vocalTapUnprepare(_ tap: MTAudioProcessingTap) {}

private func vocalTapProcess(_ tap: MTAudioProcessingTap,
                             _ numberFrames: CMItemCount,
                             _ flags: MTAudioProcessingTapFlags,
                             _ bufferListInOut: UnsafeMutablePointer<AudioBufferList>,
                             _ numberFramesOut: UnsafeMutablePointer<CMItemCount>,
                             _ flagsOut: UnsafeMutablePointer<MTAudioProcessingTapFlags>) {
    let status = MTAudioProcessingTapGetSourceAudio(tap, numberFrames,
                                                   bufferListInOut, flagsOut,
                                                   nil, numberFramesOut)
    guard status == noErr else { return }
    let ctx = Unmanaged<VocalTapContext>
        .fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
    guard ctx.enabled else { return }
    let frames = Int(numberFramesOut.pointee)
    guard frames > 0 else { return }
    VocalTap.apply(bufferListInOut, frames: frames, state: ctx)
}

/// 人声消除：左右声道相减，正中间（人声）互相抵消；再把低频补回去，免得声音发薄
enum VocalTap {
    static let cutoffHz: Float = 150

    static func make(context: VocalTapContext) -> MTAudioProcessingTap? {
        let raw = UnsafeMutableRawPointer(Unmanaged.passRetained(context).toOpaque())
        var callbacks = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0,
            clientInfo: raw,
            init: vocalTapInit,
            finalize: vocalTapFinalize,
            prepare: vocalTapPrepare,
            unprepare: vocalTapUnprepare,
            process: vocalTapProcess
        )

        // iOS 26 SDK 起这个出参的类型变成了 MTAudioProcessingTap?（不再是 Unmanaged 包装）
        var tap: MTAudioProcessingTap?
        let flags: MTAudioProcessingTapCreationFlags = 1 << 1 // postEffects
        let status = MTAudioProcessingTapCreate(kCFAllocatorDefault, &callbacks, flags, &tap)
        guard status == noErr else { return nil }
        return tap
    }

    /// 逐帧算：中置分量（人声）被抵消，低频用单声道低通补回来
    @inline(__always)
    static func mix(_ l: Float, _ r: Float, state: VocalTapContext) -> Float {
        let mid = (l + r) * 0.5
        state.lowpass += state.alpha * (mid - state.lowpass)
        return (l - r) * 0.5 + state.lowpass
    }

    static func apply(_ list: UnsafeMutablePointer<AudioBufferList>, frames: Int,
                      state: VocalTapContext) {
        let bufs = UnsafeMutableAudioBufferListPointer(list)
        guard bufs.count >= 1 else { return }

        if state.nonInterleaved, bufs.count >= 2,
           let lRaw = bufs[0].mData, let rRaw = bufs[1].mData {
            if state.isFloat {
                let l = lRaw.assumingMemoryBound(to: Float32.self)
                let r = rRaw.assumingMemoryBound(to: Float32.self)
                for i in 0..<frames {
                    let v = mix(l[i], r[i], state: state)
                    l[i] = v
                    r[i] = v
                }
            } else if state.isSigned {
                let l = lRaw.assumingMemoryBound(to: Int16.self)
                let r = rRaw.assumingMemoryBound(to: Int16.self)
                for i in 0..<frames {
                    let v = mix(Float(l[i]) / 32768, Float(r[i]) / 32768, state: state)
                    let iv = Int16(max(-1, min(1, v)) * 32767)
                    l[i] = iv
                    r[i] = iv
                }
            }
        } else if let raw = bufs[0].mData {
            let ch = state.channels >= 2 ? state.channels
                                         : max(2, Int(bufs[0].mDataByteSize / UInt32(max(1, frames) * 4)))
            if state.isFloat {
                let p = raw.assumingMemoryBound(to: Float32.self)
                for i in 0..<frames {
                    let base = i * ch
                    let v = mix(p[base], p[base + 1], state: state)
                    p[base] = v
                    p[base + 1] = v
                }
            } else if state.isSigned {
                let p = raw.assumingMemoryBound(to: Int16.self)
                for i in 0..<frames {
                    let base = i * ch
                    let v = mix(Float(p[base]) / 32768, Float(p[base + 1]) / 32768, state: state)
                    let iv = Int16(max(-1, min(1, v)) * 32767)
                    p[base] = iv
                    p[base + 1] = iv
                }
            }
        }
    }
}
