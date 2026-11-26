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

// MARK: - 崩溃兜底（全部用文件级全局 + 全局函数：@convention(c) 里不能捕获类型上下文）

let ktvCrashLogPath: String = FileManager.default
    .urls(for: .documentDirectory, in: .userDomainMask)[0]
    .appendingPathComponent("KTVCrash.txt").path

private var ktvCrashPathC: UnsafeMutablePointer<CChar>?
private let ktvCrashBuf = UnsafeMutablePointer<CChar>.allocate(capacity: 600)
private let ktvCrashDigits = UnsafeMutablePointer<CChar>.allocate(capacity: 16)

/// 信号处理里不能分配内存，数字手写在静态缓冲里
private func ktvNumText(_ v: Int32) -> UnsafePointer<CChar> {
    var i = 14
    ktvCrashDigits[15] = 0
    var n = v
    if n == 0 {
        ktvCrashDigits[14] = 48
        i = 13
    }
    while n > 0 {
        ktvCrashDigits[i] = CChar(48 + Int(n % 10))
        n /= 10
        i -= 1
    }
    return UnsafePointer(ktvCrashDigits + i + 1)
}

private func ktvAppendRaw(_ text: String) {
    let fm = FileManager.default
    if !fm.fileExists(atPath: ktvCrashLogPath) { fm.createFile(atPath: ktvCrashLogPath, contents: nil) }
    guard let fh = FileHandle(forWritingAtPath: ktvCrashLogPath) else { return }
    fh.write(Data(text.utf8))
    try? fh.close()
}

/// 收到致命信号时：把“信号号 + 最后一条日志”追加到 KTVCrash.txt，再按系统默认方式退出
private func ktvSignalHandler(_ sig: Int32) {
    if let path = ktvCrashPathC {
        let fd = open(path, O_WRONLY | O_CREAT | O_APPEND, 0o644)
        if fd >= 0 {
            ktvCrashBuf[0] = 0
            _ = strlcat(ktvCrashBuf, "\nsig=", 600)
            _ = strlcat(ktvCrashBuf, ktvNumText(sig), 600)
            _ = strlcat(ktvCrashBuf, " last=", 600)
            _ = strlcat(ktvCrashBuf, ktvLastLinePtr, 600)
            _ = strlcat(ktvCrashBuf, "\n", 600)
            _ = write(fd, UnsafeRawPointer(ktvCrashBuf), strlen(ktvCrashBuf))
            close(fd)
        }
    }
    _ = signal(sig, SIG_DFL)
    _ = raise(sig)
}

private func ktvExceptionHandler(_ exc: NSException) {
    let text = "\nEXCEPTION \(exc.name.rawValue): \(exc.reason ?? "")\n"
        + exc.callStackSymbols.joined(separator: "\n") + "\n"
    ktvAppendRaw(text)
}

/// 装一次就够：信号 + ObjC 异常 + 内存警告/进后台都留痕
enum KTVCrash {
    private static var installed = false

    static func install() {
        guard !installed else { return }
        installed = true

        let bytes = Array(ktvCrashLogPath.utf8)
        let p = UnsafeMutablePointer<CChar>.allocate(capacity: bytes.count + 1)
        for (i, b) in bytes.enumerated() { p[i] = CChar(bitPattern: b) }
        p[bytes.count] = 0
        ktvCrashPathC = p

        for s in [SIGABRT, SIGSEGV, SIGBUS, SIGILL, SIGFPE, SIGTRAP] {
            _ = signal(s, ktvSignalHandler)
        }
        NSSetUncaughtExceptionHandler(ktvExceptionHandler)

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
}
