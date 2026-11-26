import Foundation
import UIKit
import Darwin

/// 当前内存占用（resident MB），日志里带上，用来判断是不是被系统按内存杀掉
enum KTVMem {
    static func residentMB() -> Int {
        var info = mach_task_basic_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info_data_t>.size / MemoryLayout<vm_size_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) { ptr -> kern_return_t in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { ip in
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), ip, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return -1 }
        return Int(info.resident_size / 1_048_576)
    }

    static func desc() -> String { "mem=\(residentMB())MB" }
}

/// 闪退兜底：信号（SIGABRT / SIGSEGV …）和 ObjC 异常都往 Documents/KTVCrash.txt 写一行，
/// 顺带记下最后一条日志。iOS 不给 .ips 的时候，靠这个知道崩在哪一步、是什么信号。
enum KTVCrash {
    private static var installed = false
    private static let crashPath: String = FileManager.default
        .urls(for: .documentDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("KTVCrash.txt").path
    private static var pathPtr: UnsafeMutablePointer<CChar>?
    private static let buf = UnsafeMutablePointer<CChar>.allocate(capacity: 600)
    private static let digits = UnsafeMutablePointer<CChar>.allocate(capacity: 16)

    static func install() {
        guard !installed else { return }
        installed = true

        let bytes = Array(crashPath.utf8)
        let p = UnsafeMutablePointer<CChar>.allocate(capacity: bytes.count + 1)
        for (i, b) in bytes.enumerated() { p[i] = CChar(bitPattern: b) }
        p[bytes.count] = 0
        pathPtr = p

        let handler: @convention(c) (Int32) -> Void = { sig in
            if let path = pathPtr {
                let fd = open(path, O_WRONLY | O_CREAT | O_APPEND, 0o644)
                if fd >= 0 {
                    buf[0] = 0
                    _ = strlcat(buf, "\nsig=", 600)
                    _ = strlcat(buf, numText(sig), 600)
                    _ = strlcat(buf, " last=", 600)
                    _ = strlcat(buf, KTVLog.lastLinePtr, 600)
                    _ = strlcat(buf, "\n", 600)
                    _ = write(fd, UnsafeRawPointer(buf), strlen(buf))
                    close(fd)
                }
            }
            _ = signal(sig, SIG_DFL)
            _ = raise(sig)
        }
        for s in [SIGABRT, SIGSEGV, SIGBUS, SIGILL, SIGFPE, SIGTRAP] {
            _ = signal(s, handler)
        }

        let excHandler: @convention(c) (NSException) -> Void = { exc in
            let text = "\nEXCEPTION \(exc.name.rawValue): \(exc.reason ?? "")\n"
                + exc.callStackSymbols.joined(separator: "\n") + "\n"
            appendRaw(text)
        }
        NSSetUncaughtExceptionHandler(excHandler)

        NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification,
                                              object: nil, queue: nil) { _ in
            KTVLog.add("mem warning from system " + KTVMem.desc())
        }
        NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification,
                                              object: nil, queue: nil) { _ in
            KTVLog.add("app entered background " + KTVMem.desc())
        }
        KTVLog.add("diag installed " + KTVMem.desc())
    }

    /// 信号里不能分配内存，数字手写在静态缓冲里
    private static func numText(_ v: Int32) -> UnsafePointer<CChar> {
        var i = 14
        digits[15] = 0
        var n = v
        if n == 0 {
            digits[14] = 48
            i = 13
        }
        while n > 0 {
            digits[i] = CChar(48 + Int(n % 10))
            n /= 10
            i -= 1
        }
        return UnsafePointer(digits + i + 1)
    }

    private static func appendRaw(_ text: String) {
        let fm = FileManager.default
        if !fm.fileExists(atPath: crashPath) { fm.createFile(atPath: crashPath, contents: nil) }
        guard let fh = FileHandle(forWritingAtPath: crashPath) else { return }
        fh.write(Data(text.utf8))
        try? fh.close()
    }
}
