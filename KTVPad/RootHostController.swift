import SwiftUI
import UIKit

// MARK: - 场景入口

/// 自己创建窗口，根视图控制器换成我们自己的 KTVRootController。
/// 系统的键盘避让只对“它自己造的根视图”生效，这里不再是它的东西。
final class KTVSceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene,
               willConnectTo session: UISceneSession,
               options connectionOptions: UIScene.ConnectionOptions) {
        guard let ws = scene as? UIWindowScene else { return }
        let win = UIWindow(windowScene: ws)
        win.overrideUserInterfaceStyle = .dark
        win.backgroundColor = .black
        win.rootViewController = KTVRootController()
        self.window = win
        win.makeKeyAndVisible()
    }
}

// MARK: - 根视图控制器

/// 只做一件事：把 SwiftUI 内容钉死在窗口的物理边界上。
///
/// 根视图控制器的 view 本来就不参与键盘避让（UIKit 只对 opt-in 的控制器做避让），
/// 子控制器（UIHostingController）的 view 也由我们自己摆位置：
/// 每轮布局、每次安全区变化、每次键盘变化之后，都把它重新钉回 (0,0) + 窗口尺寸。
/// 即使 SwiftUI 内部再想挪，挪完立刻被拉回来，屏幕上不会有位移。
final class KTVRootController: UIViewController {
    private let store = QueueStore()
    private let host = UIHostingController(rootView: AnyView(EmptyView()))
    private var observers: [NSObjectProtocol] = []

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black

        host.view.backgroundColor = .clear
        host.view.autoresizingMask = []
        host.view.translatesAutoresizingMaskIntoConstraints = true
        host.view.insetsLayoutMarginsFromSafeArea = false
        host.view.frame = view.bounds
        addChild(host)
        view.addSubview(host.view)
        host.didMove(toParent: self)

        host.rootView = AnyView(
            RootView()
                .environmentObject(store)
                .environmentObject(LibraryStore.shared)
        )

        // 键盘一起一落，等系统的布局动作跑完再钉一遍（动画结束后再钉一遍兜底）
        let center = NotificationCenter.default
        let repin: (Notification) -> Void = { [weak self] _ in
            guard let self = self else { return }
            DispatchQueue.main.async { self.pinHost() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { self.pinHost() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { self.pinHost() }
        }
        observers.append(center.addObserver(forName: UIResponder.keyboardWillChangeFrameNotification,
                                            object: nil, queue: .main, using: repin))
        observers.append(center.addObserver(forName: UIResponder.keyboardWillHideNotification,
                                            object: nil, queue: .main, using: repin))
    }

    deinit {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        pinHost()
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        pinHost()
    }

    /// 把内容钉回窗口的物理边界：左上角 (0,0)，尺寸就是窗口尺寸。
    private func pinHost() {
        let target = view.window?.bounds ?? view.bounds
        guard target.width > 0, target.height > 0 else { return }
        if host.view.frame != target {
            host.view.frame = target
        }
    }
}
