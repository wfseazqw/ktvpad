import SwiftUI
import UIKit

// MARK: - 横幅坐标 / 窗口触摸探针

/// 跨文件共享的横幅坐标：横幅视图每次布局把自身的窗口矩形写到这里。
/// 窗口级手势闸门和触摸探针都靠它判断“这一下到底有没有落在横幅上”。
enum KTVProbe {
    static var pagerRect: CGRect = .zero
}

/// 带触摸落点探针的窗口。
///
/// 挂在这一层的手势一定能收到整屏的触摸（窗口是所有视图的祖先，触摸必然经过它），
/// 跟 SwiftUI 内部算出来的命中矩形对不对无关。这也是绕开“SwiftUI 命中矩形只有顶上一条”
/// 唯一的办法：命中区域我们自己按窗口坐标算，自己判断。
final class KTVProbeWindow: UIWindow {
    override func sendEvent(_ event: UIEvent) {
        if KTVDiag.on, event.type == .touches,
           let t = event.allTouches?.first, t.phase == .began {
            let p = t.location(in: self)
            var chain: [String] = []
            var v = hitTest(p, with: event)
            while let cur = v, chain.count < 4 {
                let full = NSStringFromClass(type(of: cur))
                let short: String
                if let dot = full.lastIndex(of: ".") {
                    short = String(full[full.index(after: dot)...])
                } else {
                    short = full
                }
                chain.append(short.count > 46 ? String(short.prefix(46)) : short)
                v = cur.superview
            }
            KTVLog.add(String(format: "TOUCH p=(%.0f,%.0f) inPager=%d hit=%@",
                              p.x, p.y, KTVProbe.pagerRect.contains(p) ? 1 : 0,
                              chain.joined(separator: "<")))
        }
        super.sendEvent(event)
    }
}

// MARK: - 场景入口

/// 自己创建窗口，根视图控制器换成我们自己的 KTVRootController。
/// 系统的键盘避让只对“它自己造的根视图”生效，这里不再是它的东西。
final class KTVSceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene,
               willConnectTo session: UISceneSession,
               options connectionOptions: UIScene.ConnectionOptions) {
        guard let ws = scene as? UIWindowScene else { return }
        let win = KTVProbeWindow(windowScene: ws)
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

    /// 方向白名单跟着当前模式走：听歌只竖屏，K 歌横竖屏都行
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        KTVOrientation.mask
    }

    override var shouldAutorotate: Bool { true }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black

        // 启动先停在入口页选模式，这时先不锁方向；选定之后 listenMode 的 didSet 会设锁
        KTVOrientation.portraitOnly = false

        host.view.backgroundColor = .clear
        host.view.autoresizingMask = []
        host.view.translatesAutoresizingMaskIntoConstraints = true
        host.view.insetsLayoutMarginsFromSafeArea = false
        host.view.frame = view.bounds

        // 根治键盘避让：UIHostingController 从 iOS 14 起就把“键盘占据的区域”当成自己视图的安全区加进去，
        // 所以 RootView 里视图级别的 .ignoresSafeArea(.keyboard) 压不住它（全网公认的老坑）。
        // iOS 16.4 起苹果给了官方开关 safeAreaRegions：清空它，SwiftUI 的布局系统里就不存在任何安全区，
        // 键盘弹起时也就没有“被压小再挪”的事。
        // 连 .container 一起去掉：布局已经完全由我们自己接管（pinHost 把 host.view 钉满窗口），
        // RootView 里的 fixedTop/Bottom/Left/Right 是从 UIKit 窗口安全区自己算的，不依赖 SwiftUI 的 container 区。
        if #available(iOS 16.4, *) {
            host.safeAreaRegions = []
        }
        addChild(host)
        view.addSubview(host.view)
        host.didMove(toParent: self)

        host.rootView = AnyView(
            AppRootView()
                .environmentObject(store)
                .environmentObject(LibraryStore.shared)
        )

        // 锁屏 / 车机蓝牙的按键和“正在播放”信息要挂在这个 store 上
        NowPlaying.shared.install(queue: store)

        // 键盘一起一落，等系统的布局动作跑完再钉一遍（动画过程中多钉几次，动画结束后再钉一遍兜底）
        let center = NotificationCenter.default
        let repin: (Notification) -> Void = { [weak self] _ in
            guard let self = self else { return }
            self.pinHost()
            self.logState("kb-start")
            for t in [0.02, 0.06, 0.12, 0.2, 0.32, 0.45] {
                DispatchQueue.main.asyncAfter(deadline: .now() + t) {
                    self.pinHost()
                    if t == 0.45 {
                        self.logState("kb+0.45")
                        self.probeTree("kb+0.45")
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
        sampleStatic("static")
    }

    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        sampleStatic("rot")
    }

    /// 静止状态下连续采样 6 秒（每秒一次）：横屏“一直偏上”这种不会自己消失的偏移，
    /// 只有在这个窗口里才抓得到；键盘事件那一刻是抓不到的
    private func sampleStatic(_ tag: String) {
        for i in 0..<6 {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(i) + 0.3) {
                self.pinHost()
                self.logState("\(tag)+\(i)s")
                self.probeTree("\(tag)+\(i)s", full: (i == 0 || i == 5))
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
        // 窗口自己有没有被搬走/缩放：这一层以前从来没量过。
        // 窗口一挪，里面所有东西“相对窗口”都还是 0，但屏幕上整片都偏了。
        if let w = view.window {
            KTVLog.add(String(format: "WIN %@ frame=(%.1f,%.1f,%.1f,%.1f) center=(%.1f,%.1f) t=(%.2f,%.2f) bo=(%.1f,%.1f) level=%.1f hidden=%d",
                              tag, w.frame.origin.x, w.frame.origin.y, w.frame.width, w.frame.height,
                              w.center.x, w.center.y, w.transform.tx, w.transform.ty,
                              w.bounds.origin.x, w.bounds.origin.y, Double(w.windowLevel.rawValue), w.isHidden ? 1 : 0))
            KTVLog.add(String(format: "SCREEN %@ bounds=(%.1f,%.1f,%.1f,%.1f) scale=%.2f",
                              tag, UIScreen.main.bounds.origin.x, UIScreen.main.bounds.origin.y,
                              UIScreen.main.bounds.width, UIScreen.main.bounds.height,
                              UIScreen.main.scale))
        }
    }

    /// 整棵图层树（不限深度）走一遍，并且每个层同时读“模型值”和“真正被合成的渲染值”。
    /// 模型层归零、画面却偏着 —— 只可能是渲染值和模型值不一样。
    private func probeTree(_ tag: String, full: Bool = true) {
        guard KTVDiag.on else { return }
        var treeLines = 0
        var diffs = 0
        var visited = 0
        func walk(_ layer: CALayer, _ depth: Int) {
            guard depth <= 20, visited < 3000 else { return }
            visited += 1
            let cls = String(String(describing: type(of: layer)).prefix(18))
            let b = layer.bounds
            let p = layer.position
            let t = layer.transform
            if full, depth <= 10, treeLines < 70 {
                treeLines += 1
                KTVLog.add(String(format: "TREE %@ d%d %@ pos=(%.1f,%.1f) b=(%.1f,%.1f) bo=(%.1f,%.1f) t=(%.1f,%.1f) sub=%.1f",
                                  tag, depth, cls,
                                  p.x, p.y, b.width, b.height, b.origin.x, b.origin.y,
                                  t.m41, t.m42, layer.sublayerTransform.m42))
            }
            // 还挂着没跑完/没被移除的动画：模型值归零、画面偏着，最常见的来源就是它
            if let keys = layer.animationKeys(), !keys.isEmpty, diffs < 25 {
                diffs += 1
                KTVLog.add("ANIM \(tag) d\(depth) \(cls) n=\(keys.count) keys=\(keys.prefix(4).joined(separator: ","))")
            }
            // 渲染值：真正被合成的那个数（模型层归零时，这里要是偏的，就是它）
            if let pres = layer.presentation(), diffs < 25 {
                let pb = pres.bounds
                let pp = pres.position
                let pt = pres.transform
                let dx = abs(pp.x - p.x)
                let dy = abs(pp.y - p.y)
                let dbo = abs(pb.origin.y - b.origin.y)
                let dt = abs(pt.m42 - t.m42)
                if dx > 0.5 || dy > 0.5 || dbo > 0.5 || dt > 0.5 {
                    diffs += 1
                    KTVLog.add(String(format: "PDIFF %@ d%d %@ model pos=(%.1f,%.1f) bo=(%.1f,%.1f) t=(%.1f,%.1f) | pres pos=(%.1f,%.1f) bo=(%.1f,%.1f) t=(%.1f,%.1f)",
                                      tag, depth, cls,
                                      p.x, p.y, b.origin.x, b.origin.y, t.m41, t.m42,
                                      pp.x, pp.y, pb.origin.x, pb.origin.y, pt.m41, pt.m42))
                }
            }
            layer.sublayers?.forEach { walk($0, depth + 1) }
        }
        let rootLayer = view.window?.layer ?? view.layer
        walk(rootLayer, 0)
    }
}

/// 诊断开关：只在排这个键盘位移问题时打开，定死原因后关掉
enum KTVDiag {
    static let on = true
}
