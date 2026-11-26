import SwiftUI
import AVFoundation

@main
struct KTVPadApp: App {
    @StateObject private var store = QueueStore()

    init() {
        // 唱歌 App：静音拨片/锁屏不该掐声音，升降调那一路也要能起引擎
        // 先装诊断：闪退时留下信号/最后一条日志，页面启动信息也记一笔
        KTVCrash.install()
        KTVLog.launchHeader()

        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default, options: [])
        try? session.setActive(true)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .environmentObject(LibraryStore.shared)
                .preferredColorScheme(.dark)
        }
    }
}
