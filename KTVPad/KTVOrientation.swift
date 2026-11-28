import SwiftUI
import UIKit

/// 屏幕方向开关：听歌模式锁竖屏（不管怎么转手机都保持竖屏），K 歌模式照常横竖屏切换。
///
/// 真正生效的地方有三处，缺一处都会被系统按旧方向转：
/// 1. AppDelegate 的 application(_:supportedInterfaceOrientationsFor:) —— 应用级白名单；
/// 2. 根视图控制器 KTVRootController 的 supportedInterfaceOrientations —— 控制器级白名单；
/// 3. 切进听歌那一刻如果正横着，得主动请求转回竖屏（否则界面还横着，只是转不动了）。
enum KTVOrientation {
    /// 当前是否只允许竖屏（听歌模式为 true）
    static var portraitOnly = false

    static var mask: UIInterfaceOrientationMask {
        portraitOnly ? .portrait : .allButUpsideDown
    }

    /// 换了方向策略之后：通知系统重算白名单，需要时把界面转回竖屏
    static func refresh(forcePortrait: Bool) {
        guard let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive })
            ?? UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first
        else { return }

        let root = scene.keyWindow?.rootViewController ?? scene.windows.first?.rootViewController
        if #available(iOS 16.0, *) {
            root?.setNeedsUpdateOfSupportedInterfaceOrientations()
        }

        guard forcePortrait else { return }
        if #available(iOS 16.0, *) {
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: .portrait))
        } else {
            UIDevice.current.setValue(UIInterfaceOrientation.portrait.rawValue, forKey: "orientation")
            UIViewController.attemptRotationToDeviceOrientation()
        }
    }
}
