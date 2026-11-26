import Foundation
import Darwin

/// 极简诊断日志：同步写 Documents/KTVLog.txt，超过 300KB 滚到 KTVLog.old.txt。
/// 同步写是为了崩溃前最后一行一定已经落盘，专门用来定位闪退点。
enum KTVLog {
    private static let path: String = FileManager.default
        .urls(for: .documentDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("KTVLog.txt").path
    private static let lock = NSLock()

    /// 崩溃处理器要读“最后一行”，所以常驻一块静态缓冲，不碰堆
    static let lastLinePtr = UnsafeMutablePointer<CChar>.allocate(capacity: 400)

    static func add(_ msg: String) {
        let full = String(format: "%.1f ", Date().timeIntervalSince1970) + msg
        _ = full.withCString { strlcpy(lastLinePtr, $0, 400) }
        lock.lock()
        defer { lock.unlock() }
        let fm = FileManager.default
        if !fm.fileExists(atPath: path) { fm.createFile(atPath: path, contents: nil) }
        guard let fh = FileHandle(forWritingAtPath: path) else { return }
        let size = (try? fh.seekToEndOfFile()) ?? 0
        if size > 300_000 {
            try? fh.close()
            let old = path.replacingOccurrences(of: "KTVLog.txt", with: "KTVLog.old.txt")
            try? fm.removeItem(atPath: old)
            try? fm.moveItem(atPath: path, toPath: old)
            fm.createFile(atPath: path, contents: nil)
            if let fh2 = FileHandle(forWritingAtPath: path) {
                fh2.write(Data((full + "\n").utf8))
                try? fh2.close()
            }
            return
        }
        fh.write(Data((full + "\n").utf8))
        try? fh.close()
    }

    /// 每次启动记一行：版本 / 系统 / 内存，方便对着日志查
    static func launchHeader() {
        let info = Bundle.main.infoDictionary
        let ver = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        let os = ProcessInfo.processInfo.operatingSystemVersionString
        let ram = ProcessInfo.processInfo.physicalMemory / 1_048_576
        let cpu = ProcessInfo.processInfo.processorCount
        add("== launch v\(ver)(\(build)) \(os) cpu=\(cpu) ram=\(ram)MB")
    }
}
