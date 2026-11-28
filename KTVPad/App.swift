import SwiftUI
import UIKit
import AVFoundation

/// App 入口：自己接管窗口和根视图控制器。
///
/// 以前用 SwiftUI 的 WindowGroup，窗口和根视图是系统替我们造的，
/// 键盘一出现系统就按“让输入框露出来”的规则把根视图重新摆一遍，
/// 整页会被顶走 —— 我们在页面内部怎么锁都锁不住，因为被搬的是外面那层。
/// 现在根视图控制器由我们自己当（见 RootHostController.swift），
/// 内容钉在窗口的物理边界上，键盘避让没有作用对象。
@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    static func main() {
        UIApplicationMain(CommandLine.argc, CommandLine.unsafeArgv, nil, NSStringFromClass(AppDelegate.self))
    }

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        // 唱歌 App：静音拨片/锁屏不该掐声音，升降调那一路也要能起引擎
        // 先装诊断：闪退时留下信号/最后一条日志，页面启动信息也记一笔
        KTVCrash.install()
        KTVLog.launchHeader()

        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default, options: [])
        try? session.setActive(true)
        return true
    }

    /// 听歌模式锁竖屏，K 歌模式横竖屏随便转（判据在 KTVOrientation）
    func application(_ application: UIApplication,
                     supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        KTVOrientation.mask
    }
}
