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

        // 键盘一起一落，等系统的布局动作跑完再钉一遍（动画过程中多钉几次，动画结束后再钉一遍兜底）
        let center = NotificationCenter.default
        let repin: (Notification) -> Void = { [weak self] _ in
            guard let self = self else { return }
            self.pinHost()
            self.logState("kb-start")
            self.logLayers("kb-start")
            for t in [0.02, 0.06, 0.12, 0.2, 0.32, 0.45] {
                DispatchQueue.main.asyncAfter(deadline: .now() + t) {
                    self.pinHost()
                    if t == 0.45 {
                        self.logState("kb+0.45")
                        self.logLayers("kb+0.45", resetTranslation: true)
                    }
                }
            }
        }
        observers.append(center.addObserver(forName: UIResponder.keyboardWillChangeFrameNotification,
                                            object: nil, queue: .main, using: repin))
        observers.append(center.addObserver(forName: UIResponder.keyboardWillHideNotification,
                                            object: nil, queue: .main, using: repin))
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // 转屏后（尤其是横屏启动/横屏打开）看一眼静态状态：这时没有键盘干扰
        for t in [0.5, 1.5, 2.5] {
            DispatchQueue.main.asyncAfter(deadline: .now() + t) {
                self.pinHost()
                self.logState("static+\(t)")
                self.logLayers("static+\(t)")
            }
        }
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

    /// 把内容钉回窗口的物理边界：左上角 (0,0) 尺寸就是窗口尺寸，
    /// 位移（transform/center/bounds）也一并清零，防止系统用变换而不是改 frame 来挪它。
    private func pinHost() {
        let target = view.window?.bounds ?? view.bounds
        guard target.width > 0, target.height > 0 else { return }
        // 根控制器自己的 view 也要归零：万一系统用变换挪的是这一层
        if view.transform != .identity {
            view.transform = .identity
        }
        if !CATransform3DEqualToTransform(view.layer.transform, CATransform3DIdentity) {
            view.layer.transform = CATransform3DIdentity
        }
        if host.view.transform != .identity {
            host.view.transform = .identity
        }
        if !CATransform3DEqualToTransform(host.view.layer.transform, CATransform3DIdentity) {
            host.view.layer.transform = CATransform3DIdentity
        }
        if host.view.bounds != CGRect(origin: .zero, size: target.size) {
            host.view.bounds = CGRect(origin: .zero, size: target.size)
        }
        if host.view.frame != target {
            host.view.frame = target
        }
    }

    /// 把这一刻的关键坐标记到 Documents/KTVLog.txt，用来判断位移发生在哪一层
    private func logState(_ tag: String) {
        guard KTVDiag.on else { return }
        let win = view.window?.bounds ?? .zero
        let f = host.view.frame
        let b = host.view.bounds
        let t = host.view.transform
        let sa = host.view.safeAreaInsets
        // 根控制器自己这一层、以及它的父视图（窗口里的容器），也要看有没有被挪
        let vf = view.frame
        let vt = view.transform
        let sf = view.superview?.frame ?? .zero
        let st = view.superview?.transform ?? .identity
        let msg = String(format: "%@ win=(%.0f,%.0f,%.0f,%.0f) f=(%.0f,%.0f,%.0f,%.0f) b=(%.0f,%.0f,%.0f,%.0f) t=(%.2f,%.2f) sa=(%.0f,%.0f,%.0f,%.0f) vf=(%.0f,%.0f,%.0f,%.0f) vt=(%.2f,%.2f) sf=(%.0f,%.0f,%.0f,%.0f) st=(%.2f,%.2f)",
                         tag, win.origin.x, win.origin.y, win.width, win.height,
                         f.origin.x, f.origin.y, f.width, f.height,
                         b.origin.x, b.origin.y, b.width, b.height,
                         t.tx, t.ty, sa.top, sa.left, sa.bottom, sa.right,
                         vf.origin.x, vf.origin.y, vf.width, vf.height,
                         vt.tx, vt.ty,
                         sf.origin.x, sf.origin.y, sf.width, sf.height,
                         st.tx, st.ty)
        KTVLog.add("DIAG " + msg)
    }

    /// 把 SwiftUI 内容里真正的渲染层（CALayer 树）也过一遍：
    /// 前面的量点全都稳定，说明位移不在视图的坐标/变换上，那就只能在这一层里。
    /// 若真发现某层带着横向/纵向位移，当场把它清零（并记一行 RESET），
    /// 这样这一版既能拿到证据，也有机会直接把画面钉住。
    private func logLayers(_ tag: String, resetTranslation: Bool = false) {
        guard KTVDiag.on else { return }
        var lines = 0
        func walk(_ layer: CALayer, _ depth: Int) {
            guard depth <= 5, lines < 30 else { return }
            let t = layer.transform
            let p = layer.position
            let b = layer.bounds
            let tx = t.m41
            let ty = t.m42
            let moved = abs(tx) > 0.5 || abs(ty) > 0.5
            // bounds.origin 是另一条看不见的位移通道：位置不变、画的内容整体偏了
            let shiftedBounds = abs(b.origin.x) > 0.5 || abs(b.origin.y) > 0.5
            if moved || shiftedBounds || depth <= 2 {
                lines += 1
                KTVLog.add(String(format: "LAYER %@ d%d %@ pos=(%.1f,%.1f) b=(%.1f,%.1f) bo=(%.1f,%.1f) t=(%.1f,%.1f)",
                                  tag, depth, String(describing: type(of: layer)),
                                  p.x, p.y, b.width, b.height,
                                  b.origin.x, b.origin.y, tx, ty))
            }
            if moved, resetTranslation {
                layer.transform = CATransform3DIdentity
                KTVLog.add(String(format: "RESET %@ d%d %@ t=(%.1f,%.1f) -> 0",
                                  tag, depth, String(describing: type(of: layer)), tx, ty))
            }
            layer.sublayers?.forEach { walk($0, depth + 1) }
        }
        let rootLayer = view.window?.layer ?? view.layer
        KTVLog.add(String(format: "LAYER %@ root=%@ sublayerTransform=(%.1f,%.1f)", tag,
                          String(describing: type(of: rootLayer)),
                          rootLayer.sublayerTransform.m41, rootLayer.sublayerTransform.m42))
        walk(rootLayer, 0)
    }
}

/// 诊断开关：只在排这个键盘位移问题时打开，定死原因后关掉
enum KTVDiag {
    static let on = true
}
