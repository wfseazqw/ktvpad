import SwiftUI

/// 下拉刷新的位移探针
struct PullRefreshOffsetKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

/// 放在 ScrollView 内容最上面，只用来读“被拉了多远”，不占高度
struct PullRefreshAnchor: View {
    let space: String

    var body: some View {
        GeometryReader { g in
            Color.clear
                .preference(key: PullRefreshOffsetKey.self,
                            value: g.frame(in: .named(space)).minY)
        }
        .frame(height: 0)
    }
}

/// 给 ScrollView 加下拉刷新：往下拉超过 60 触发一次，松回去才重新上膛（不重复触发）
struct PullToRefreshModifier: ViewModifier {
    let space: String
    let onRefresh: () -> Void

    @State private var armed = true

    func body(content: Content) -> some View {
        content
            .coordinateSpace(name: space)
            .onPreferenceChange(PullRefreshOffsetKey.self) { y in
                if y < 8 { armed = true }
                if y > 60 && armed {
                    armed = false
                    onRefresh()
                }
            }
    }
}

extension View {
    func pullToRefresh(space: String, action: @escaping () -> Void) -> some View {
        modifier(PullToRefreshModifier(space: space, onRefresh: action))
    }
}
