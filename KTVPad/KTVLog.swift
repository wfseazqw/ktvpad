import Foundation

/// 极简诊断日志：写到 Documents/KTVLog.txt，超过 200KB 就清空重来。
/// 只为了查“分离算完 / 开始播伴奏那一下到底闪在哪”，不参与任何功能。
enum KTVLog {
    private static let queue = DispatchQueue(label: "com.wfseazqw.ktv.log", qos: .utility)

    private static var fileURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("KTVLog.txt")
    }

    static func add(_ msg: String) {
        let line = String(format: "%.1f ", Date().timeIntervalSince1970) + msg + "\n"
        queue.async {
            let fm = FileManager.default
            let url = fileURL
            let attrs = try? fm.attributesOfItem(atPath: url.path)
            let size = (attrs?[.size] as? Int) ?? 0
            if size > 200_000 { try? fm.removeItem(at: url) }
            if !fm.fileExists(atPath: url.path) { fm.createFile(atPath: url.path, contents: nil) }
            guard let fh = FileHandle(forWritingAtPath: url.path) else { return }
            fh.seekToEndOfFile()
            fh.write(Data(line.utf8))
            try? fh.close()
        }
    }
}
