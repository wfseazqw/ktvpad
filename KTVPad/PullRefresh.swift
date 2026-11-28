import SwiftUI

/// 下拉刷新的位移探针
struct PullRefreshOffsetKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

/// 放在 ScrollView 内容最上面，只用来读“被拉了多远”，不占高度。
/// 顺手把底层的 UIScrollView 设成“始终可回弹”：内容不满一屏时本来拉不动，下拉刷新就按不出来。
struct PullRefreshAnchor: View {
    let space: String

    var body: some View {
        GeometryReader { g in
            Color.clear
                .preference(key: PullRefreshOffsetKey.self,
                            value: g.frame(in: .named(space)).minY)
        }
        .frame(height: 0)
        .background(ScrollBounceEnabler())
    }
}

/// 找到自己所在的 UIScrollView，打开 alwaysBounceVertical。
/// 视图层级是 SwiftUI 生成的，可能还没挂好，所以隔一小会儿再试两次。
private struct ScrollBounceEnabler: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView {
        let v = UIView()
        v.backgroundColor = .clear
        v.isUserInteractionEnabled = false
        return v
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        enable(from: uiView, attempt: 0)
    }

    private func enable(from view: UIView, attempt: Int) {
        DispatchQueue.main.async {
            var p: UIView? = view.superview
            while let cur = p {
                if let sv = cur as? UIScrollView {
                    if !sv.alwaysBounceVertical { sv.alwaysBounceVertical = true }
                    return
                }
                p = cur.superview
            }
            guard attempt < 3 else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                enable(from: view, attempt: attempt + 1)
            }
        }
    }
}

/// 下拉刷新的状态机：拉到阈值就触发一次，然后盯着列表忙不忙，忙完给一句「已刷新」
@MainActor
final class PullRefresher: ObservableObject {
    enum Phase: Equatable { case idle, pull, ready, refreshing, done }

    @Published private(set) var phase: Phase = .idle

    private var armed = true
    private var action: @MainActor () -> Void = {}
    private var busy: @MainActor () -> Bool = { false }
    private var startedAt = Date()
    private var sawBusy = false
    private var quietAt: Date?

    func pulled(_ y: CGFloat,
                action: @MainActor @escaping () -> Void,
                busy: @MainActor @escaping () -> Bool) {
        self.action = action
        self.busy = busy

        // 正在刷 / 刚刷完：这会儿的位移不参与判断
        if phase == .refreshing || phase == .done { return }

        if y < 8 { armed = true }

        if y > 60 {
            if armed {
                armed = false
                start()
            } else {
                phase = .ready
            }
        } else if y > 8 {
            phase = .pull
        } else {
            phase = .idle
        }
    }

    private func start() {
        phase = .refreshing
        startedAt = Date()
        sawBusy = false
        quietAt = nil
        action()
        poll()
    }

    private func poll() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            Task { @MainActor in self?.tick() }
        }
    }

    private func tick() {
        guard phase == .refreshing else { return }

        if busy() {
            sawBusy = true
            quietAt = nil
        } else if sawBusy && quietAt == nil {
            quietAt = Date()
        }

        let elapsed = Date().timeIntervalSince(startedAt)

        // 忙过、又连续安静 0.6 秒就算刷完（0.6 秒是留给榜单那种 500ms 一块的排队间隙）
        if let q = quietAt, Date().timeIntervalSince(q) > 0.6 {
            finish()
            return
        }
        // 一直没忙过（命中缓存之类）：1.4 秒后收尾，别一直挂着
        if !sawBusy && elapsed > 1.4 {
            finish()
            return
        }
        if elapsed > 8 {
            finish()
            return
        }
        poll()
    }

    private func finish() {
        phase = .done
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.3) { [weak self] in
            Task { @MainActor in
                guard let self = self, self.phase == .done else { return }
                self.phase = .idle
            }
        }
    }
}

/// 给 ScrollView 加下拉刷新：往下拉超过 60 触发一次，松回去才重新上膛（不重复触发），
/// 顶部浮一个小提示：下拉刷新 / 松手刷新 / 正在刷新… / 已刷新
@MainActor
struct PullToRefreshModifier: ViewModifier {
    let space: String
    let onRefresh: @MainActor () -> Void
    let isBusy: @MainActor () -> Bool

    @StateObject private var refresher = PullRefresher()

    func body(content: Content) -> some View {
        content
            .coordinateSpace(name: space)
            .onPreferenceChange(PullRefreshOffsetKey.self) { y in
                refresher.pulled(y, action: onRefresh, busy: isBusy)
            }
            .overlay(alignment: .top) {
                badge
            }
    }

    @ViewBuilder private var badge: some View {
        switch refresher.phase {
        case .idle:
            EmptyView()
        case .pull:
            pill(icon: "arrow.down", text: "下拉刷新", spinning: false)
        case .ready:
            pill(icon: "arrow.up", text: "松手刷新", spinning: false)
        case .refreshing:
            pill(icon: nil, text: "正在刷新…", spinning: true)
        case .done:
            pill(icon: "checkmark.circle.fill", text: "已刷新", spinning: false)
        }
    }

    private func pill(icon: String?, text: String, spinning: Bool) -> some View {
        HStack(spacing: 6) {
            if spinning {
                ProgressView()
                    .progressViewStyle(CircularProgressViewStyle(tint: .white))
                    .scaleEffect(0.6)
                    .frame(width: 14, height: 14)
            } else if let icon = icon {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
            }
            Text(text)
                .font(.system(size: 12, weight: .medium))
        }
        .foregroundColor(.white.opacity(0.92))
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(Capsule().fill(Color.black.opacity(0.55)))
        .padding(.top, 8)
        .allowsHitTesting(false)
    }
}

extension View {
    func pullToRefresh(space: String,
                       isBusy: @escaping @MainActor () -> Bool,
                       action: @escaping @MainActor () -> Void) -> some View {
        modifier(PullToRefreshModifier(space: space, onRefresh: action, isBusy: isBusy))
    }
}
