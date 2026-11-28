import SwiftUI
import UIKit

/// 刷新结果提示：整页共用一条。
/// 「正在刷新」由系统原生下拉控件自己转圈，这里只报结果，不再自己画「下拉刷新/松手刷新」。
final class RefreshFeedback: ObservableObject {
    static let shared = RefreshFeedback()

    @Published private(set) var text = ""
    private var token = UUID()

    /// 只在主线程被调用（下拉回调、定时收尾都在主线程）
    func show(_ t: String, seconds: Double = 1.6) {
        let k = UUID()
        token = k
        text = t
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            guard let self = self, self.token == k else { return }
            self.text = ""
        }
    }
}

/// 下拉触发之后的收尾：发请求 → 等列表忙完 → 收起系统转圈 → 报一句结果。
/// 手势和转圈都由系统控件负责，这里不读任何位移，不会再出现「没拉就自己刷新」。
final class RefreshCoordinator: NSObject {
    var onRefresh: @MainActor () -> Void = {}
    var isBusy: @MainActor () -> Bool = { false }
    var failed: @MainActor () -> Bool = { false }

    private weak var control: UIRefreshControl?
    private var startedAt = Date()
    private var sawBusy = false
    private var quietAt: Date?

    @objc func fired(_ sender: UIRefreshControl) {
        control = sender
        startedAt = Date()
        sawBusy = false
        quietAt = nil
        let act = onRefresh
        Task { @MainActor in act() }
        poll()
    }

    private func poll() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            Task { @MainActor in self?.tick() }
        }
    }

    @MainActor private func tick() {
        guard let c = control, c.isRefreshing else { return }

        if isBusy() {
            sawBusy = true
            quietAt = nil
        } else if sawBusy && quietAt == nil {
            // 忙完之后的第一次安静：再等 0.6 秒，避开榜单那种 500ms 一块的排队间隙
            quietAt = Date()
        }

        let elapsed = Date().timeIntervalSince(startedAt)

        if let q = quietAt, Date().timeIntervalSince(q) > 0.6 {
            finish(c)
            return
        }
        // 一直没忙过（命中当天缓存 / 本机数据）：1.5 秒收尾，别让转圈一直转
        if !sawBusy && elapsed > 1.5 {
            finish(c)
            return
        }
        if elapsed > 8 {
            finish(c)
            return
        }
        poll()
    }

    @MainActor private func finish(_ c: UIRefreshControl) {
        c.endRefreshing()
        RefreshFeedback.shared.show(failed() ? "没取到，稍后再试" : "已刷新")
    }
}

/// 把系统原生的 `UIRefreshControl` 挂到列表底层真正的 `UIScrollView` 上。
/// 视图层级是 SwiftUI 生成的，可能还没挂好，所以隔一小会儿再试几次。
enum RefreshInstaller {
    /// 从内容里的子视图往上找，第一个 `UIScrollView` 就是这张列表的滚动视图
    static func enclosingScrollView(from view: UIView) -> UIScrollView? {
        var p: UIView? = view.superview
        while let cur = p {
            if let sv = cur as? UIScrollView { return sv }
            p = cur.superview
        }
        return nil
    }

    static func attach(from view: UIView, coordinator: RefreshCoordinator, attempt: Int = 0) {
        DispatchQueue.main.async {
            guard let sv = enclosingScrollView(from: view) else {
                guard attempt < 3 else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    attach(from: view, coordinator: coordinator, attempt: attempt + 1)
                }
                return
            }
            install(on: sv, coordinator: coordinator)
        }
    }

    static func install(on sv: UIScrollView, coordinator: RefreshCoordinator) {
        // 内容不满一屏时也要能拉下来
        if !sv.alwaysBounceVertical { sv.alwaysBounceVertical = true }

        if let c = sv.refreshControl {
            // 已经有控件：只换回调，避免重复挂
            c.removeTarget(nil, action: nil, for: .valueChanged)
            c.addTarget(coordinator, action: #selector(RefreshCoordinator.fired(_:)), for: .valueChanged)
            return
        }
        let c = UIRefreshControl()
        c.tintColor = UIColor.white
        c.addTarget(coordinator, action: #selector(RefreshCoordinator.fired(_:)), for: .valueChanged)
        sv.refreshControl = c
    }
}

private struct NativeRefreshInstaller: UIViewRepresentable {
    let onRefresh: @MainActor () -> Void
    let isBusy: @MainActor () -> Bool
    let failed: @MainActor () -> Bool

    func makeCoordinator() -> RefreshCoordinator { RefreshCoordinator() }

    func makeUIView(context: Context) -> UIView {
        let v = UIView()
        v.backgroundColor = .clear
        v.isUserInteractionEnabled = false
        return v
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        // 每次更新都换成当前闭包：换关键词、换数据源也不会用到旧的
        context.coordinator.onRefresh = onRefresh
        context.coordinator.isBusy = isBusy
        context.coordinator.failed = failed
        RefreshInstaller.attach(from: uiView, coordinator: context.coordinator)
    }
}

/// 放在列表内容最上面：不占高度，只负责把原生下拉刷新接到这张列表上
struct PullRefreshAnchor: View {
    let isBusy: @MainActor () -> Bool
    let failed: @MainActor () -> Bool
    let onRefresh: @MainActor () -> Void

    var body: some View {
        Color.clear
            .frame(height: 0)
            .background(NativeRefreshInstaller(onRefresh: onRefresh, isBusy: isBusy, failed: failed))
    }
}

/// 下拉结束后那一条「已刷新 / 没取到」
struct RefreshBadgeModifier: ViewModifier {
    @ObservedObject private var feedback = RefreshFeedback.shared

    func body(content: Content) -> some View {
        content.overlay(alignment: .top) {
            if !feedback.text.isEmpty {
                Text(feedback.text)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(.white.opacity(0.92))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(Capsule().fill(Color.black.opacity(0.62)))
                    .padding(.top, 10)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
        }
    }
}

extension View {
    func pullRefreshBadge() -> some View {
        modifier(RefreshBadgeModifier())
    }
}
