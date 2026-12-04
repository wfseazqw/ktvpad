import SwiftUI
import UIKit

// MARK: - 根视图分流

/// 打开 App 先选进哪个模式：K 歌 / 听歌。
/// 选定之后才进对应的视图树；进去以后在板块顶部也能切到另一个模式。
/// 两个模式各有各的播放器，切过去时另一边的声音由 QueueStore.listenMode 负责停掉。
struct AppRootView: View {
    @EnvironmentObject var store: QueueStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 本次启动有没有选过（每次启动都要选一次，不记忆上次）
    @State private var entered = false
    /// 换模式时才播滑动转场；刚从入口页进来这次不播
    @State private var switchReady = false
    /// 入口页选模式：从那张卡片位置放大铺满整屏，再淡开露出对应的板块
    @State private var heroListen: Bool? = nil
    @State private var heroRect: CGRect = .zero
    @State private var heroCover = false
    @State private var heroFade = false

    var body: some View {
        ZStack {
            if entered {
                ModeSwitchHost(ready: $switchReady)
                    .onAppear {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.40) { switchReady = true }
                    }
            } else {
                ModeGateView { listen, rect in
                    launch(listen, from: rect)
                }
            }

            if let l = heroListen {
                GeometryReader { g in
                    let w = heroCover ? g.size.width : heroRect.width
                    let h = heroCover ? g.size.height : heroRect.height
                    RoundedRectangle(cornerRadius: heroCover ? 0 : 22, style: .continuous)
                        .fill(heroFill(l))
                        .frame(width: max(w, 1), height: max(h, 1))
                        .position(x: heroCover ? g.size.width / 2
                                               : heroRect.midX - g.frame(in: .global).minX,
                                  y: heroCover ? g.size.height / 2
                                               : heroRect.midY - g.frame(in: .global).minY)
                        .opacity(heroFade ? 0 : 1)
                }
                .ignoresSafeArea()
                .allowsHitTesting(false)
                .zIndex(3)
            }
        }
    }

    /// 从卡片位置长出来的那块底色：K 歌用橙红，听歌用暗金
    private func heroFill(_ listen: Bool) -> AnyShapeStyle {
        if listen {
            return AnyShapeStyle(LinearGradient(colors: [KTV.goldFlat, KTV.bg],
                                                startPoint: .topLeading, endPoint: .bottomTrailing))
        }
        return AnyShapeStyle(KTV.accent)
    }

    private func launch(_ listen: Bool, from rect: CGRect) {
        guard heroListen == nil else { return }
        guard !reduceMotion, rect.width > 1 else {
            finish(listen)
            return
        }
        heroRect = rect
        heroListen = listen
        heroCover = false
        heroFade = false
        // 先按卡片原来的大小放进去，下一帧再铺满，才能看见“从卡片长出来”
        DispatchQueue.main.async {
            withAnimation(.easeInOut(duration: 0.40)) { heroCover = true }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.42) {
            store.listenMode = listen
            entered = true
            if listen {
                ListenStore.shared.autoPlayOnEntering()
            } else {
                store.autoPlayOnEntering()
            }
            withAnimation(.easeOut(duration: 0.34)) { heroFade = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.36) { heroListen = nil }
        }
    }

    private func finish(_ listen: Bool) {
        store.listenMode = listen
        entered = true
        if listen {
            ListenStore.shared.autoPlayOnEntering()
        } else {
            store.autoPlayOnEntering()
        }
    }
}

/// 两栋楼之间换模式：K 歌在左、听歌在右，换过去就往那边推一屏
/// 两个页面同时挂在树上、各自整体平移，任何一帧都是两边一起动；以前只让新页面从右边盖上来，
/// 旧页面留在原地慢慢淡掉，看起来就是“没有整屏左移、不整齐”
private struct ModeSwitchHost: View {
    @EnvironmentObject var store: QueueStore
    @Binding var ready: Bool

    /// 窗口真实宽度（横屏时 UIScreen.main.bounds 不再可信，问题就在这里）
    private var windowW: CGFloat {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let win = scene?.windows.first(where: { $0.isKeyWindow }) ?? scene?.windows.first
        let w = win?.bounds.width ?? UIScreen.main.bounds.width
        return max(w, 1)
    }

    var body: some View {
        // 整屏位移的宽度必须按“真实屏幕宽度”算：UIScreen.main.bounds 在新系统上转横屏后仍报竖屏宽度（如 402），
        // 用它做偏移会让两栋楼各露一半，横屏就出现「K 歌和听歌并排」
        GeometryReader { geo in
            let w = max(geo.size.width, windowW)
            ZStack(alignment: .topLeading) {
                RootView()
                    .offset(x: store.listenMode ? -w : 0)
                ListenRootView()
                    .offset(x: store.listenMode ? 0 : w)
            }
            .frame(width: w, alignment: .topLeading)
            .animation(ready ? .easeInOut(duration: 0.32) : nil, value: store.listenMode)
        }
    }
}

/// 量两张模式卡片在屏幕上的位置（放大出板块时要用它当起点）
private struct GateRectKey: PreferenceKey {
    static var defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { $1 })
    }
}

/// 量底部两条（迷你播放条 + tab 栏）的实际高度
private struct BottomBarHKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// 量播放页“唱片区以下那一组”的实际高度
private struct PlayerFixedHKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// 量播放页唱片区在整页坐标里的位置：展开歌词时，这块归歌词滚动，上下滑不切歌
private struct DiscAreaKey: PreferenceKey {
    static var defaultValue: CGRect = .zero
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        let next = nextValue()
        if next != .zero { value = next }
    }
}

/// 启动入口：两块地板，选哪块进哪栋。回调里带上卡片在屏幕上的位置，好在原地放大出板块
struct ModeGateView: View {
    var onPick: (Bool, CGRect) -> Void

    @Environment(\.horizontalSizeClass) private var hSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var entered = false
    /// 两张卡片在屏幕上的位置
    @State private var cardRects: [String: CGRect] = [:]
    private var compact: Bool { hSize == .compact }

    var body: some View {
        ZStack {
            // 背景：音乐元素暗底图（黑胶 / 留声机 / 音柱），上下各压一层黑，保证标题和卡片上的字够清楚
            Color.clear
                .overlay(
                    Image("mode_bg")
                        .resizable()
                        .scaledToFill()
                )
                .clipped()
                .ignoresSafeArea()

            LinearGradient(colors: [Color.black.opacity(0.58),
                                    Color.black.opacity(0.22),
                                    Color.black.opacity(0.72)],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()

            VStack(spacing: compact ? 28 : 38) {
                VStack(spacing: 10) {
                    Text("随心K")
                        .font(.system(size: compact ? 34 : 40, weight: .heavy))
                        .tracking(3)
                        .foregroundColor(.white)
                        .shadow(color: .black.opacity(0.55), radius: 10, y: 2)
                    HStack(spacing: 10) {
                        Rectangle()
                            .fill(Color.white.opacity(0.16))
                            .frame(width: 28, height: 1)
                        Text("先选一个模式")
                            .font(.system(size: 11, weight: .medium))
                            .tracking(4)
                            .foregroundColor(.white.opacity(0.5))
                        Rectangle()
                            .fill(Color.white.opacity(0.16))
                            .frame(width: 28, height: 1)
                    }
                }
                .opacity(entered ? 1 : 0)
                .offset(y: entered ? 0 : 8)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.60), value: entered)

                HStack(spacing: 14) {
                    card(id: "K", title: "K歌",
                         note: "伴奏 · 点歌 · 话筒",
                         icon: "music.mic",
                         accent: true,
                         slide: -70, tilt: -3, delay: 0.24) {
                        onPick(false, cardRects["K"] ?? .zero)
                    }
                    card(id: "L", title: "听歌",
                         note: "原唱 · 纯音频 · 单曲",
                         icon: "headphones",
                         accent: false,
                         slide: 70, tilt: 3, delay: 0.40) {
                        onPick(true, cardRects["L"] ?? .zero)
                    }
                }
                .frame(maxWidth: compact ? .infinity : 620)

                Text("进去之后，顶部按钮随时能切到另一个模式")
                    .font(.system(size: 10))
                    .tracking(0.5)
                    .foregroundColor(.white.opacity(0.32))
                    .multilineTextAlignment(.center)
                    .opacity(entered ? 1 : 0)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.60).delay(0.90), value: entered)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 10)
            .onAppear {
                guard !entered else { return }
                entered = true
            }
        }
        .onPreferenceChange(GateRectKey.self) { rects in
            guard !rects.isEmpty, rects != cardRects else { return }
            cardRects = rects
        }
    }

    private func card(id: String, title: String, note: String, icon: String,
                      accent: Bool, slide: CGFloat, tilt: Double, delay: Double,
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: compact ? 12 : 16) {
                ZStack {
                    Circle()
                        .fill(accent ? Color.white.opacity(0.18) : Color.white.opacity(0.07))
                        .frame(width: compact ? 54 : 62, height: compact ? 54 : 62)
                    Image(systemName: icon)
                        .font(.system(size: compact ? 26 : 30, weight: .semibold))
                        .foregroundColor(.white)
                }
                VStack(spacing: 6) {
                    Text(title)
                        .font(.system(size: compact ? 26 : 30, weight: .heavy))
                        .foregroundColor(.white)
                    Text(note)
                        .font(.system(size: 10))
                        .foregroundColor(.white.opacity(accent ? 0.72 : 0.5))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, compact ? 24 : 32)
            .background(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(accent ? AnyShapeStyle(KTV.accent)
                                 : AnyShapeStyle(Color.white.opacity(0.055)))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .stroke(accent ? AnyShapeStyle(Color.white.opacity(0.26))
                                   : AnyShapeStyle(Color(red: 0.85, green: 0.71, blue: 0.47).opacity(0.30)),
                            lineWidth: 1)
            )
            .shadow(color: accent ? KTV.accentFlat.opacity(0.38) : Color.black.opacity(0.55),
                    radius: accent ? 18 : 12, x: 0, y: compact ? 8 : 12)
        }
        .buttonStyle(KTVTapStyle())
        .background(
            GeometryReader { g in
                Color.clear.preference(key: GateRectKey.self, value: [id: g.frame(in: .global)])
            }
        )
        .opacity(entered ? 1 : 0)
        .offset(x: entered ? 0 : slide)
        .scaleEffect(entered ? 1 : 0.92)
        .rotationEffect(.degrees(entered ? 0 : tilt))
        .animation(reduceMotion ? nil : .spring(response: 1.10, dampingFraction: 0.82).delay(delay),
                   value: entered)
    }
}

// MARK: - 底部三个板块

enum ListenTab: String, CaseIterable, Identifiable {
    case home = "首页"
    case playing = "播放"
    case mine = "我的"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .home: return "house.fill"
        case .playing: return "play.circle.fill"
        case .mine: return "person.crop.circle.fill"
        }
    }
}

// MARK: - 听歌模式根视图（首页 / 列表 / 我的 三个板块）

struct ListenRootView: View {
    @EnvironmentObject var store: QueueStore
    @ObservedObject private var listen = ListenStore.shared

    @State private var tab: ListenTab = .home
    @State private var query = ""
    /// 搜索框焦点：点完搜索 / 按换行就主动放掉，键盘跟着收起，别挡搜索结果
    @FocusState private var searchFocused: Bool
    @State private var libraryKeyword = "热歌"
    @State private var searchTick = 0
    @State private var showList = false
    @State private var showSettings = false
    @State private var showQueue = false
    @State private var showFavorites = false
    @State private var showRecent = false
    @State private var insets = EdgeInsets()
    /// 底部那两条（迷你播放条 + tab 栏）实测高度，给上边内容留位用
    @State private var bottomBarH: CGFloat = 82
    /// 最近搜过的词：只留 6 个，存在本机
    @State private var history: [String] = UserDefaults.standard.stringArray(forKey: "ktv.listen.searchHistory") ?? []

    @Environment(\.horizontalSizeClass) private var hSize
    @Environment(\.verticalSizeClass) private var vSize
    private var compact: Bool { hSize == .compact }
    /// 手机横屏（竖向 sizeClass 变 compact）：听歌模式横屏走“左竖排导航 + 内容占满高度”的排法
    private var landscape: Bool { vSize == .compact }

    private let quickWords = ["热歌", "华语", "经典老歌", "情歌", "DJ", "新年"]

    var body: some View {
        ZStack(alignment: .topLeading) {
            if landscape {
                // 横屏：导航条改到左边竖排一列，底部整条高度让给内容
                let side = listenLandscapeSide(insets)
                HStack(spacing: 0) {
                    landscapeRail
                        .frame(width: 84 + side)
                    mainColumn
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        // 右边那一侧也留出来：转屏方向不同，灵动岛会落在任意一边
                        .padding(.trailing, side)
                }
                // 底部让出 home 横条那一条
                .padding(.bottom, max(insets.bottom, 2))
            } else {
                mainColumn
                    // 上边这列只留到“底部两条 + 间距”为止：内容再高也在自己里面收，不许把 tab 栏顶出去
                    // 播放页底下没有迷你播放条，就不留那 8pt，免得 tab 栏上方多露出细窄一条
                    .padding(.bottom, tab == .playing ? bottomBarH : bottomBarH + 8)
                bottomStack
            }
            if showList {
                Group {
                    ListenLibraryTab(insets: insets,
                                     keyword: libraryKeyword,
                                     trigger: searchTick,
                                     onClose: { showList = false },
                                     onPlayOne: { song in
                        listen.playAppended(song)
                        showList = false
                        tab = .playing
                    },
                                     onPick: { song, list in
                        listen.play(song, in: list)
                        showList = false
                        tab = .playing
                    })
                        .transition(.move(edge: .trailing))
                }
                .animation(.easeInOut(duration: 0.28), value: showList)
            }

            if showQueue {
                Group {
                    ListenTracksPanel(kind: .queue, insets: insets,
                                      onClose: { showQueue = false },
                                      onPlayed: { tab = .playing })
                        .transition(.opacity)
                }
                .animation(.easeInOut(duration: 0.22), value: showQueue)
            }

            if showFavorites {
                Group {
                    ListenTracksPanel(kind: .favorites, insets: insets,
                                      onClose: { showFavorites = false },
                                      onPlayed: { tab = .playing })
                        .transition(.opacity)
                }
                .animation(.easeInOut(duration: 0.22), value: showFavorites)
            }

            if showRecent {
                Group {
                    ListenTracksPanel(kind: .recent, insets: insets,
                                      onClose: { showRecent = false },
                                      onPlayed: { tab = .playing })
                        .transition(.opacity)
                }
                .animation(.easeInOut(duration: 0.22), value: showRecent)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // 安全区只让一次：整层铺到物理屏幕，顶部/底部留白统一交给 listenTopPad / listenBottomPad。
        // 否则 SwiftUI 先按系统安全区避让 44pt + 34pt，代码里再按同一组值加一遍 padding，
        // 大屏机上就是上下各一大块黑边（XR 实测顶部多 44pt、底部多 34pt）。
        .ignoresSafeArea()
        .background(KTVBackdrop())
        .onAppear {
            refreshInsets()
        }
        .onChange(of: showSettings) { open in
            if !open { refreshInsets() }
        }
        .onChange(of: vSize) { _ in
            // 转屏后左右两侧的安全区会变（灵动岛换边），重新量一遍
            refreshInsets()
        }
        .onChange(of: store.listenMode) { on in
            // 只停声，留在队列里那首的音源：切回来点播放能接着放
            if !on { listen.suspend() }
        }
        .fullScreenCover(isPresented: $showSettings) {
            SettingsView()
                .environmentObject(store)
                .preferredColorScheme(.dark)
        }
    }

    // MARK: 版面

    /// 主内容列：首页那张搜索框钉在顶部，下面按板块换内容
    private var mainColumn: some View {
        VStack(spacing: 8) {
            if tab == .home {
                // 搜歌的框钉在顶部，滚动时不跟着走
                VStack(spacing: landscape ? 6 : 8) {
                    header
                    searchBox
                    historyChips
                }
                .padding(.horizontal, 16)
                .padding(.top, landscape ? listenLandscapeTop(insets) : listenTopPad(insets) + 6)
                .padding(.bottom, 6)
            }
            tabContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// 竖屏：迷你播放条 + tab 栏，钉在屏幕最底下
    private var bottomStack: some View {
        VStack(spacing: 8) {
            if tab != .playing {
                miniBar
                    .padding(.horizontal, 12)
            }
            tabBar
        }
        .background(GeometryReader { g in
            Color.clear.preference(key: BottomBarHKey.self, value: g.size.height)
        })
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .onPreferenceChange(BottomBarHKey.self) { h in
            if abs(h - bottomBarH) > 0.5 { bottomBarH = h }
        }
    }

    /// 横屏：左侧竖排导航（上排三个板块、下排迷你播放的三颗键）
    private var landscapeRail: some View {
        VStack(spacing: 0) {
            ForEach(ListenTab.allCases) { t in
                Button { pickTab(t) } label: {
                    VStack(spacing: 4) {
                        Image(systemName: t.icon)
                            .font(.system(size: 18))
                            .foregroundColor(tab == t ? KTV.goldFlat : Color.white.opacity(0.38))
                            .scaleEffect(tab == t ? 1.06 : 1)
                        Text(t.rawValue)
                            .font(.system(size: 10))
                            .foregroundColor(tab == t ? .white : Color.white.opacity(0.38))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .contentShape(Rectangle())
                }
                .buttonStyle(KTVTapStyle())
            }

            Spacer(minLength: 0)

            if let song = listen.current {
                // 下面这组四颗（封面 + 暂停 + 下一首 + 列表）间距统一成 12，
                // 三颗小键都钉在 34×34 的框里，之间看起来才是等距的一组
                VStack(spacing: 12) {
                    Button { tab = .playing } label: {
                        CoverImage(urlString: song.cover)
                            .frame(width: 44, height: 44)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(KTVTapStyle())

                    Button { listen.toggle() } label: {
                        Image(systemName: listen.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 15))
                            .foregroundColor(.white)
                            .frame(width: 34, height: 34)
                            .background(Circle().fill(Color.white.opacity(0.10)))
                    }
                    .buttonStyle(KTVTapStyle())

                    Button { listen.next() } label: {
                        Image(systemName: "forward.end.fill")
                            .font(.system(size: 14))
                            .foregroundColor(.white.opacity(0.8))
                            .frame(width: 34, height: 34)
                    }
                    .buttonStyle(KTVTapStyle())

                    Button { showQueue = true } label: {
                        Image(systemName: "list.bullet")
                            .font(.system(size: 14))
                            .foregroundColor(.white.opacity(0.8))
                            .frame(width: 34, height: 34)
                    }
                    .buttonStyle(KTVTapStyle())
                }
                .padding(.bottom, 12)
            } else {
                Image(systemName: "music.note")
                    .font(.system(size: 14))
                    .foregroundColor(KTV.dim)
                    .padding(.bottom, 16)
            }
        }
        .padding(.top, listenLandscapeTop(insets))
        .padding(.leading, listenLandscapeSide(insets))
        .frame(maxHeight: .infinity)
        .background(
            KTV.panel
                .overlay(alignment: .trailing) {
                    Rectangle().fill(Color.white.opacity(0.06)).frame(width: 1)
                }
                .ignoresSafeArea()
        )
    }

    // MARK: 板块切换

    @ViewBuilder private var tabContent: some View {
        switch tab {
        case .home:
            homeScroll.ktvRowIn(0)
        case .playing:
            ListenNowPlaying(showQueue: $showQueue, onClose: { tab = .home }).ktvRowIn(0)
        case .mine:
            ListenMineTab(insets: insets,
                          onOpenQueue: { showQueue = true },
                          onOpenFavorites: { showFavorites = true },
                          onOpenRecent: { showRecent = true },
                          onOpenSettings: { showSettings = true },
                          onPlayOne: { song in
                listen.playAppended(song)
                tab = .playing
            }) { song, list in
                listen.play(song, in: list)
                tab = .playing
            }
            .ktvRowIn(0)
        }
    }

    private var homeScroll: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: landscape ? 8 : 18) {
                chips
                recommendRow
                rankBlock
                if !listen.status.isEmpty {
                    Text(listen.status)
                        .font(.system(size: 11))
                        .foregroundColor(Color(red: 1.0, green: 0.65, blue: 0.35))
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 2)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)
            .padding(.bottom, 16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// 最近搜过的词条；没有就不占位置
    private var historyChips: some View {
        Group {
            if !history.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        Text("最近搜过")
                            .font(.system(size: KTV.fsAux))
                            .foregroundColor(KTV.dim)
                        ForEach(history, id: \.self) { w in
                            Button { openList(w) } label: {
                                Text(w)
                                    .font(.system(size: KTV.fsAux))
                                    .foregroundColor(.white.opacity(0.62))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(Capsule().fill(Color.white.opacity(0.055)))
                            }
                            .buttonStyle(KTVTapStyle())
                        }
                    }
                }
            }
        }
    }

    private func recordHistory(_ k: String) {
        var list = history
        list.removeAll { $0 == k }
        list.insert(k, at: 0)
        if list.count > 6 { list = Array(list.prefix(6)) }
        history = list
        UserDefaults.standard.set(list, forKey: "ktv.listen.searchHistory")
    }

    private var tabBar: some View {
        HStack(spacing: 0) {
            ForEach(ListenTab.allCases) { t in
                Button { pickTab(t) } label: {
                    VStack(spacing: 3) {
                        Image(systemName: t.icon)
                            .font(.system(size: 17))
                            .foregroundColor(tab == t ? KTV.goldFlat : Color.white.opacity(0.40))
                            .scaleEffect(tab == t ? 1.06 : 1)
                        Text(t.rawValue)
                            .font(.system(size: 10))
                            .foregroundColor(tab == t ? .white : Color.white.opacity(0.40))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 9)
                    .padding(.bottom, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(KTVTapStyle())
            }
        }
        .animation(.easeInOut(duration: 0.22), value: tab)
        .padding(.bottom, max(listenBottomPad(insets), 6))
        .background(KTV.panel.ignoresSafeArea(edges: .bottom))
        .overlay(
            Rectangle().fill(Color.white.opacity(0.06))
                .frame(height: 1),
            alignment: .top
        )
    }

    /// 首页 / 播放 / 我的 三个板块随便切，中间的“播放”就是播放页本身
    private func pickTab(_ t: ListenTab) {
        tab = t
    }

    // MARK: 顶部

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("随心K")
                    .font(.system(size: 22, weight: .heavy))
                    .foregroundColor(.white)
                Text("听歌模式 · 只放纯音频")
                    .font(.system(size: 11))
                    .foregroundColor(KTV.dim)
            }
            Spacer()
            // 换楼入口：从 2 号楼（听歌）回 1 号楼（K歌）
            Button {
                // 这边先停（listenMode 的 didSet 负责），再按开关在 K 歌那边起播
                store.listenMode = false
                store.autoPlayOnEntering()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "music.mic")
                        .font(.system(size: 11))
                    Text("去 K 歌")
                        .font(.system(size: 11, weight: .semibold))
                        .lineLimit(1)
                }
                .foregroundColor(.white.opacity(0.72))
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .background(Capsule().fill(Color.white.opacity(0.08)))
            }
            .buttonStyle(KTVTapStyle())
        }
    }

    private var searchBox: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13))
                .foregroundColor(KTV.dim)
            TextField("搜歌名、歌手", text: $query, onCommit: { submit() })
                .font(.system(size: 13))
                .foregroundColor(.white)
                .focused($searchFocused)
                .submitLabel(.search)
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundColor(KTV.dim)
                }
                .buttonStyle(KTVTapStyle())
            }
            Button { submit() } label: {
                Text("搜索")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(KTV.gold))
            }
            .buttonStyle(KTVTapStyle())
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 12).fill(KTV.card))
    }

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(quickWords, id: \.self) { w in
                    Button { openList(w) } label: {
                        Text(w)
                            .font(.system(size: 12))
                            .foregroundColor(.white.opacity(0.8))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(Capsule().fill(Color.white.opacity(0.07)))
                    }
                    .buttonStyle(KTVTapStyle())
                }
            }
        }
    }

    // MARK: 推荐歌单

    private var recommendRow: some View {
        // 竖屏三列、横屏一排六列。列宽交给网格按实际可用宽度平分，不再自己算固定宽度：
        // 固定宽度会让内容比屏幕还宽，量出来的宽度又反过来把卡片越撑越大（横屏转回竖屏那页被撑宽就是这个）
        let gap: CGFloat = 10
        let cols = landscape ? 6 : 3
        // 横屏首屏高度本来就紧，卡片图收到 62，排行榜才露得出来（竖屏不动）
        let imgH: CGFloat = compact ? (landscape ? 62 : 86) : 116
        return VStack(alignment: .leading, spacing: landscape ? 8 : 10) {
            sectionTitle("推荐歌单")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 48, maximum: .infinity),
                                                          spacing: gap, alignment: .leading),
                                     count: cols),
                      alignment: .leading,
                      spacing: landscape ? 8 : 14) {
                ForEach(ListenCardData.all) { card in
                    Button { openList(card.keyword) } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            // 宽度由格子给、高度钉死：图片放在 overlay 里再裁，不许它自己报尺寸把格子撑开
                            Color.clear
                                .frame(height: imgH)
                                .overlay {
                                    Image(card.image)
                                        .resizable()
                                        .scaledToFill()
                                }
                                // 左下角压深一点，字才看得清
                                .overlay {
                                    LinearGradient(colors: [Color.black.opacity(0.6),
                                                            Color.black.opacity(0.06)],
                                                   startPoint: .bottomLeading,
                                                   endPoint: .topTrailing)
                                }
                                .overlay(alignment: .bottomLeading) {
                                    Text(card.mark)
                                        .font(.system(size: compact ? 19 : 24, weight: .heavy))
                                        .foregroundColor(.white)
                                        .shadow(color: .black.opacity(0.55), radius: 5, x: 0, y: 2)
                                        .padding(9)
                                }
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                                .shadow(color: .black.opacity(0.35), radius: 6, x: 0, y: 3)

                            Text(card.title)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundColor(.white)
                                .lineLimit(1)
                            Text(card.sub)
                                .font(.system(size: 9))
                                .foregroundColor(KTV.dim)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(KTVTapStyle())
                }
            }
        }
    }

    // MARK: 排行榜

    private var rankBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle("排行榜")
            VStack(spacing: landscape ? 5 : 6) {
                ForEach(ListenCardData.rank) { r in
                    Button { openList(r.keyword) } label: {
                        HStack(spacing: 10) {
                            RoundedRectangle(cornerRadius: 6)
                                .fill(LinearGradient(colors: r.colors, startPoint: .top, endPoint: .bottom))
                                .frame(width: 34, height: 34)
                                .overlay(
                                    Text(r.mark)
                                        .font(.system(size: 14, weight: .heavy))
                                        .foregroundColor(.white.opacity(0.9))
                                )
                            VStack(alignment: .leading, spacing: 2) {
                                Text(r.title)
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundColor(.white)
                                Text(r.sub)
                                    .font(.system(size: 10))
                                    .foregroundColor(KTV.dim)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.system(size: 11))
                                .foregroundColor(.white.opacity(0.3))
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, landscape ? 7 : 9)
                        .background(RoundedRectangle(cornerRadius: 10).fill(KTV.card))
                    }
                    .buttonStyle(KTVTapStyle())
                }
            }
        }
    }

    // MARK: 底部迷你播放条

    @ViewBuilder private var miniBar: some View {
        if let song = listen.current {
            HStack(spacing: 10) {
                Button { tab = .playing } label: {
                    HStack(spacing: 10) {
                        CoverImage(urlString: song.cover)
                            .frame(width: 42, height: 42)
                            .clipShape(RoundedRectangle(cornerRadius: 21))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(song.title)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundColor(.white)
                                .lineLimit(1)
                            Text(song.author)
                                .font(.system(size: 10))
                                .foregroundColor(KTV.dim)
                                .lineLimit(1)
                        }
                    }
                }
                .buttonStyle(KTVTapStyle())

                Spacer(minLength: 4)

                Button { listen.toggle() } label: {
                    Image(systemName: listen.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 16))
                        .foregroundColor(.white)
                        .frame(width: 32, height: 32)
                        .background(Circle().fill(Color.white.opacity(0.10)))
                }
                .buttonStyle(KTVTapStyle())

                Button { listen.next() } label: {
                    Image(systemName: "forward.end.fill")
                        .font(.system(size: 14))
                        .foregroundColor(.white.opacity(0.8))
                }
                .buttonStyle(KTVTapStyle())

                Button { showQueue = true } label: {
                    Image(systemName: "list.bullet")
                        .font(.system(size: 14))
                        .foregroundColor(.white.opacity(0.8))
                }
                .buttonStyle(KTVTapStyle())
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 14).fill(KTV.cardHi.opacity(0.96)))
        } else {
            HStack(spacing: 8) {
                Image(systemName: "music.note")
                    .font(.system(size: 13))
                    .foregroundColor(KTV.dim)
                Text("还没在放歌")
                    .font(.system(size: 11))
                    .foregroundColor(KTV.dim)
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 12)
            .background(RoundedRectangle(cornerRadius: 14).fill(KTV.card.opacity(0.8)))
        }
    }

    // MARK: 小工具

    private func sectionTitle(_ t: String) -> some View {
        Text(t)
            .font(.system(size: 15, weight: .semibold))
            .foregroundColor(.white)
    }

    /// 点快捷词、推荐卡片、榜单，或者用搜索框搜：都打开“歌曲列表”页去列歌
    private func openList(_ kw: String) {
        libraryKeyword = kw
        searchTick += 1
        showList = true
    }

    private func submit() {
        // 先收键盘再翻结果页：不然键盘盖住搜索结果，还得再点一次换行才下去
        searchFocused = false
        let k = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !k.isEmpty else { return }
        recordHistory(k)
        openList(k)
    }

    private func refreshInsets() {
        listenApplyInsets { e in insets = e }
        // 刚转屏那一下窗口安全区还是旧的（左右 0、顶部老值），等布局跑完再量一次
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            listenApplyInsets { e in insets = e }
        }
    }
}

// MARK: - 列表板块（搜歌，列出来点着听）

struct ListenLibraryTab: View {
    let insets: EdgeInsets
    let keyword: String
    let trigger: Int
    var onClose: () -> Void
    /// 点单首：只把这一首放进队列
    var onPlayOne: (Song) -> Void
    /// 整份列表成为队列（「全部播放」）
    var onPick: (Song, [Song]) -> Void

    @ObservedObject private var listen = ListenStore.shared
    @State private var songs: [Song] = []
    @State private var loading = false
    @State private var errorText = ""
    @State private var pending: Song?
    /// 往上滑加载更多：page 是已经取到的第几页（第一页算 1），noMore 之后不再请求
    @State private var page = 1
    @State private var loadingMore = false
    @State private var noMore = false

    @Environment(\.verticalSizeClass) private var vSize
    /// 横屏：整屏 852 宽，列表拉满会一条条横穿全屏，收窄居中
    private var landscape: Bool { vSize == .compact }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 10) {
                Button(action: onClose) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(.white.opacity(0.85))
                }
                .buttonStyle(KTVTapStyle())

                VStack(alignment: .leading, spacing: 2) {
                    Text("歌曲列表")
                        .font(.system(size: 22, weight: .heavy))
                        .foregroundColor(.white)
                    Text(loading ? "正在搜「\(keyword)」…" : subTitle)
                        .font(.system(size: 11))
                        .foregroundColor(KTV.dim)
                        .lineLimit(1)
                }
                Spacer()

                if songs.count > 1 {
                    Button { onPick(songs[0], songs) } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "play.fill")
                                .font(.system(size: 9))
                            Text("全部播放")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .foregroundColor(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(KTV.gold))
                    }
                    .buttonStyle(KTVTapStyle())
                }

                Button { load(keyword, force: true) } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 14))
                        .foregroundColor(.white.opacity(0.75))
                        .frame(width: 34, height: 34)
                        .background(Circle().fill(Color.white.opacity(0.08)))
                }
                .buttonStyle(KTVTapStyle())
            }
            .padding(.leading, 16 + (landscape ? listenLandscapeSide(insets) : 0))
            .padding(.trailing, 16 + (landscape ? listenLandscapeSide(insets) : 0))
            .padding(.top, landscape ? listenLandscapeTop(insets) : listenTopPad(insets) + 10)
            .padding(.bottom, 10)

            listArea
        }
        // 横屏时把这一页收窄居中，行不要横穿整块屏幕
        .frame(maxWidth: landscape ? 720 : .infinity)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(KTVBackdrop())
        .onAppear { ensureLoaded() }
        .onChange(of: trigger) { _ in load(keyword) }
        .onChange(of: listen.sourceVersion) { _ in
            // 换了音源：把这份列表按新源重搜一遍
            songs = []
            errorText = ""
            load(keyword, force: true)
        }
        .overlay(alignment: .leading) {
            // 屏幕左边缘往右滑也能回上一页
            HStack(spacing: 0) {
                Rectangle()
                    .fill(Color.white.opacity(0.001))
                    .frame(width: 12)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 20)
                            .onEnded { v in
                                if v.translation.width > 70 && abs(v.translation.height) < 110 {
                                    onClose()
                                }
                            }
                    )
                Spacer(minLength: 0)
            }
        }
        .overlay {
            if let s = pending {
                ListenSongActions(song: s,
                                  onPlayNext: { listen.insertAfterCurrent(s); pending = nil },
                                  onPlay: { pending = nil; onPlayOne(s) },
                                  onAddToList: { listen.appendToQueue(s); pending = nil },
                                  onFavorite: { listen.toggleFavorite(s); pending = nil },
                                  onClose: { pending = nil })
            }
        }
    }

    private var subTitle: String {
        if loading { return "正在搜…" }
        if songs.isEmpty { return "上面点刷新，或者回首页用搜索框搜" }
        return "一共 \(songs.count) 首，点一行就听"
    }

    @ViewBuilder private var listArea: some View {
        if loading {
            VStack(spacing: 10) {
                ProgressView().progressViewStyle(CircularProgressViewStyle(tint: .white))
                Text("正在搜「\(keyword)」…")
                    .font(.system(size: 11))
                    .foregroundColor(KTV.dim)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if !errorText.isEmpty {
            VStack(spacing: 12) {
                Text(errorText)
                    .font(.system(size: 12))
                    .foregroundColor(Color(red: 1.0, green: 0.65, blue: 0.35))
                    .multilineTextAlignment(.center)
                Button { load(keyword) } label: {
                    Text("重试")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 7)
                        .background(Capsule().fill(KTV.cardHi))
                }
                .buttonStyle(KTVTapStyle())
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(30)
        } else {
            ScrollView {
                VStack(spacing: 0) {
                    PullRefreshAnchor(isBusy: { loading },
                                      failed: { !errorText.isEmpty },
                                      onRefresh: { load(keyword, force: true) })
                    VStack(spacing: 6) {
                        ForEach(Array(songs.enumerated()), id: \.element.id) { i, song in
                            ListenSongRow(song: song, isCurrent: song.bvid == listen.current?.bvid) {
                                pending = song
                            }
                            .ktvRowIn(i)
                            // 最后一行露出来 = 滑到底了，往后取下一页
                            .onAppear {
                                if song.bvid == songs.last?.bvid {
                                    loadMore()
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)

                    if loadingMore || noMore {
                        Text(loadingMore ? "正在加载更多…" : "没有更多了")
                            .font(.system(size: 11))
                            .foregroundColor(KTV.dim)
                            .frame(maxWidth: .infinity)
                            .padding(.bottom, 18)
                    }
                }
            }
            .pullRefreshBadge()
        }
    }

    private func ensureLoaded() {
        guard songs.isEmpty, !loading else { return }
        let k = keyword.isEmpty ? "热歌" : keyword
        // 当天打开过这个关键词：直接用上次那份，不重搜
        if let mem = ListenListCache.shared.today(k) {
            songs = mem
            return
        }
        load(k)
    }

    private func load(_ kw: String, force: Bool = false) {
        let k = kw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !k.isEmpty else { return }

        // 每次重搜（含下拉刷新）都从第一页开始，翻页状态归零
        page = 1
        noMore = false
        loadingMore = false

        // 当天已有结果就直接给，不再发请求；下拉刷新 / 刷新键走 force 重新取
        // 注意：只听歌自己的缓存，绝不去读 K 歌那边的当天搜索缓存
        if !force, let mem = ListenListCache.shared.today(k) {
            songs = mem
            loading = false
            errorText = ""
            return
        }

        loading = true
        errorText = ""
        Task { @MainActor in
            do {
                let raw = try await ListenSource.shared.search(keyword: k, page: 1)
                // 网易有些歌只给三四十秒试听：核实不过的直接剔掉，列表里只留能整首放的
                let list = await ListenSource.shared.playable(raw)
                ListenListCache.shared.save(k, list)
                self.songs = list
                self.loading = false
                if list.isEmpty {
                    self.errorText = raw.isEmpty ? "没搜到「\(k)」，换个说法试试" : "「\(k)」这些歌都是试听片段，整首放不了"
                }
            } catch {
                self.loading = false
                self.errorText = error.localizedDescription
            }
        }
    }

    /// 往上滑到底：往后翻一页追加；这一页没有新歌就停，不再重复请求
    private func loadMore() {
        let k = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !k.isEmpty, !loading, !loadingMore, !noMore, !songs.isEmpty else { return }
        loadingMore = true
        let next = page + 1
        Task { @MainActor in
            do {
                let raw = try await ListenSource.shared.search(keyword: k, page: next)
                let list = await ListenSource.shared.playable(raw)
                let seen = Set(songs.map { $0.bvid })
                let fresh = list.filter { !seen.contains($0.bvid) }
                if fresh.isEmpty {
                    noMore = true
                } else {
                    songs.append(contentsOf: fresh)
                    page = next
                }
            } catch {
                noMore = true
            }
            loadingMore = false
        }
    }
}

// MARK: - 我的板块

struct ListenMineTab: View {
    let insets: EdgeInsets
    var onOpenQueue: () -> Void
    var onOpenFavorites: () -> Void
    var onOpenRecent: () -> Void
    var onOpenSettings: () -> Void
    /// 点单首：只把这一首放进队列
    var onPlayOne: (Song) -> Void
    /// 整份列表成为队列（「全部播放」）
    var onPick: (Song, [Song]) -> Void

    @ObservedObject private var listen = ListenStore.shared

    @Environment(\.verticalSizeClass) private var vSize
    private var landscape: Bool { vSize == .compact }

    /// 最近播放的排序方式：0 最近听的、1 按歌名、2 按歌手
    @State private var recentSort = 0
    /// 收藏 / 最近播放默认收起，只显示「N 首」，点一下展开
    @State private var favoritesOpen = false
    @State private var recentOpen = false
    /// 点了哪一首，等用户选下一步
    @State private var pending: Song?

    var body: some View {
        // 横屏时版本号钉在页面最底下那一行（不再夹在右栏内容后面、悬在半空）
        VStack(spacing: 0) {
            ScrollView {
                if landscape {
                    // 横屏分两栏：左边是头像 / 统计 / 入口，右边是收藏与最近播放，别让一列长得没底
                    HStack(alignment: .top, spacing: 18) {
                        VStack(alignment: .leading, spacing: 14) {
                            profile
                            stats
                            entries
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)

                        VStack(alignment: .leading, spacing: 14) {
                            favoritesBlock
                            recentAll
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, landscape ? listenLandscapeTop(insets) : listenTopPad(insets) + 4)
                    .padding(.bottom, 12)
                } else {
                    VStack(alignment: .leading, spacing: 16) {
                        profile
                        stats
                        entries
                        favoritesBlock
                        recentAll
                        Text("版本 \(versionText)")
                            .font(.system(size: 10))
                            .foregroundColor(.white.opacity(0.30))
                            .frame(maxWidth: .infinity, alignment: .center)
                            .padding(.top, 10)
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, listenTopPad(insets) + 10)
                    .padding(.bottom, 16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }

            if landscape {
                Text("版本 \(versionText)")
                    .font(.system(size: 10))
                    .foregroundColor(.white.opacity(0.30))
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.top, 2)
                    .padding(.bottom, 2)
            }
        }
        .overlay {
            if let s = pending {
                ListenSongActions(song: s,
                                  onPlayNext: { listen.insertAfterCurrent(s); pending = nil },
                                  onPlay: { pending = nil; onPlayOne(s) },
                                  onAddToList: { listen.appendToQueue(s); pending = nil },
                                  onFavorite: { listen.toggleFavorite(s); pending = nil },
                                  onClose: { pending = nil })
            }
        }
        .onAppear {
            // 横屏右栏默认把「我的收藏」摊开：横屏右边本来就空着，展开正好把那一栏铺满
            if landscape { favoritesOpen = true }
        }
        .onChange(of: vSize) { _ in
            if landscape { favoritesOpen = true }
        }
    }

    private var profile: some View {
        HStack(spacing: 12) {
            ZStack {
                LinearGradient(colors: [Color(red: 1.0, green: 0.45, blue: 0.35),
                                        Color(red: 0.90, green: 0.20, blue: 0.45)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                Text("帆")
                    .font(.system(size: 22, weight: .heavy))
                    .foregroundColor(.white)
            }
            .frame(width: 56, height: 56)
            .clipShape(Circle())

            VStack(alignment: .leading, spacing: 3) {
                Text("帆哥")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundColor(.white)
                Text("随心K · 听歌模式")
                    .font(.system(size: 11))
                    .foregroundColor(KTV.dim)
            }
            Spacer()
            Button(action: onOpenSettings) {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 15))
                    .foregroundColor(.white.opacity(0.75))
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(Color.white.opacity(0.08)))
            }
            .buttonStyle(KTVTapStyle())
        }
        .padding(.top, 4)
    }

    private var stats: some View {
        HStack(spacing: 10) {
            Button { onOpenFavorites() } label: {
                statCell("\(listen.favorites.count)", "收藏")
            }
            .buttonStyle(KTVTapStyle())
            Button { onOpenRecent() } label: {
                statCell("\(listen.recent.count)", "最近播放")
            }
            .buttonStyle(KTVTapStyle())
            Button { onOpenQueue() } label: {
                statCell("\(listen.queue.count)", "播放列表")
            }
            .buttonStyle(KTVTapStyle())
        }
    }

    private func statCell(_ value: String, _ title: String) -> some View {
        VStack(spacing: 4) {
            Text(value)
                .font(.system(size: 18, weight: .bold))
                .foregroundColor(.white)
            Text(title)
                .font(.system(size: 10))
                .foregroundColor(KTV.dim)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(RoundedRectangle(cornerRadius: 12).fill(KTV.card))
    }

    private var entries: some View {
        VStack(spacing: 6) {
            entry("播放列表", "list.bullet", onOpenQueue)
        }
    }

    private func entry(_ title: String, _ icon: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 13))
                    .foregroundColor(.white.opacity(0.70))
                    .frame(width: 22)
                Text(title)
                    .font(.system(size: 13))
                    .foregroundColor(.white)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 11))
                    .foregroundColor(.white.opacity(0.30))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 12)
            .background(RoundedRectangle(cornerRadius: 12).fill(KTV.card))
        }
        .buttonStyle(KTVTapStyle())
    }

    private var favoritesBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("我的收藏")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(.white)
                Text("\(listen.favorites.count) 首")
                    .font(.system(size: 10))
                    .foregroundColor(KTV.dim)
                Spacer()
                collapseButton(favoritesOpen) {
                    withAnimation(.easeOut(duration: 0.18)) { favoritesOpen.toggle() }
                }
            }
            if favoritesOpen {
                if listen.favorites.isEmpty {
                    Text("还没有收藏。播放页右上角点爱心就能收藏。")
                        .font(.system(size: 11))
                        .foregroundColor(KTV.dim)
                        .padding(.vertical, 8)
                } else {
                    VStack(spacing: 6) {
                        ForEach(Array(listen.favorites.enumerated()), id: \.element.id) { i, song in
                            ListenSongRow(song: song, isCurrent: song.bvid == listen.current?.bvid) {
                                pending = song
                            }
                            .ktvRowIn(i)
                        }
                    }
                }
            }
        }
    }

    /// 收起 / 展开那个小箭头
    private func collapseButton(_ open: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: open ? "chevron.up" : "chevron.down")
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(.white.opacity(0.6))
                .frame(width: 30, height: 24)
                .background(Capsule().fill(Color.white.opacity(0.08)))
        }
        .buttonStyle(KTVTapStyle())
    }

    /// 最近播放按哪种方式排
    private var sortedRecent: [Song] {
        switch recentSort {
        case 1: return listen.recent.sorted { $0.title < $1.title }
        case 2: return listen.recent.sorted { $0.author < $1.author }
        default: return listen.recent
        }
    }

    private var sortName: String {
        switch recentSort {
        case 1: return "按歌名"
        case 2: return "按歌手"
        default: return "最近听的"
        }
    }

    private var recentAll: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("最近播放")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(.white)
                Text("\(listen.recent.count) 首")
                    .font(.system(size: 10))
                    .foregroundColor(KTV.dim)
                Spacer()

                Button { recentSort = (recentSort + 1) % 3 } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "arrow.up.arrow.down")
                            .font(.system(size: 10))
                        // 横屏右栏窄：这一颗原来被挤成「最近听 / 的」两行，钉死单行不让折
                        Text(sortName)
                            .font(.system(size: 10))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .foregroundColor(.white.opacity(0.75))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(Color.white.opacity(0.08)))
                }
                .buttonStyle(KTVTapStyle())

                Button {
                    if let first = sortedRecent.first { onPick(first, sortedRecent) }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 9))
                        Text("全部播放")
                            .font(.system(size: 10))
                    }
                    .foregroundColor(.white)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(KTV.gold))
                }
                .buttonStyle(KTVTapStyle())

                collapseButton(recentOpen) {
                    withAnimation(.easeOut(duration: 0.18)) { recentOpen.toggle() }
                }
            }
            .opacity(listen.recent.isEmpty ? 0.4 : 1)

            if recentOpen {
                if listen.recent.isEmpty {
                    Text("还没听过歌。回首页搜一首。")
                        .font(.system(size: 11))
                        .foregroundColor(KTV.dim)
                        .padding(.vertical, 8)
                } else {
                    VStack(spacing: 6) {
                        ForEach(Array(sortedRecent.enumerated()), id: \.element.id) { i, song in
                            ListenSongRow(song: song, isCurrent: song.bvid == listen.current?.bvid) {
                                pending = song
                            }
                            .ktvRowIn(i)
                        }
                    }
                }
            }
        }
    }

    private var versionText: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        return "v\(v)（\(b)）"
    }
}

// MARK: - 歌曲行

struct ListenSongRow: View {
    let song: Song
    var isCurrent: Bool = false
    var onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            ListenSongRowBody(song: song, isCurrent: isCurrent)
        }
        .buttonStyle(KTVTapStyle())
    }
}

/// 歌曲行长得什么样（纯显示，不带点击）。
/// 左滑删除那一行要用它 + 自己管的点击，免得「滑动松手」被当成点了一下。
struct ListenSongRowBody: View {
    let song: Song
    var isCurrent: Bool = false

    var body: some View {
        HStack(spacing: 10) {
            CoverImage(urlString: song.cover)
                .frame(width: 44, height: 44)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 3) {
                Text(song.title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(.white)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Text(song.author)
                    .font(.system(size: 10))
                    .foregroundColor(KTV.dim)
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            Text(song.duration)
                .font(.system(size: 10))
                .foregroundColor(KTV.dim)
            Image(systemName: isCurrent ? "waveform" : "play.fill")
                .font(.system(size: 11))
                .foregroundColor(isCurrent ? KTV.goldFlat : Color.white.opacity(0.35))
                .frame(width: 16)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 10)
            .fill(isCurrent ? Color.white.opacity(0.10) : KTV.card.opacity(0.55)))
    }
}

// MARK: - 播放页（照酷狗那套：顶部一行、唱片盘、歌名歌手、进度、播放控制）

struct ListenNowPlaying: View {
    @ObservedObject private var listen = ListenStore.shared
    @Binding var showQueue: Bool
    var onClose: () -> Void

    @State private var spin = false
    @State private var showLyrics = false
    @State private var dragRatio: Double?
    @State private var insets = EdgeInsets()
    /// 右滑返回时整页跟着手指走，松手不到阈值就弹回
    @State private var backOffset: CGFloat = 0
    /// 本页实际宽度（右滑返回要按它滑出去，不能用 UIScreen：横屏下会拿到竖屏宽度）
    @State private var pageW: CGFloat = 0
    @State private var leavingBack = false
    /// 唱片下面那两句歌词：当前一句 + 下一句
    @State private var previewLines: [LyricLine] = []
    @State private var previewRid = ""
    /// 唱片下面那一组（两句歌词 + 歌名 + 进度 + 按键）的实测高度：唱片区按它来收缩
    @State private var fixedH: CGFloat = 250
    /// 唱片区在整页坐标里的位置（展开歌词时用来判断滑动该给谁）
    @State private var discArea: CGRect = .zero
    /// 一次手势只切一首：过阈值当场切完就置位，松手再清
    @State private var swipeFired = false

    @Environment(\.horizontalSizeClass) private var hSize
    @Environment(\.verticalSizeClass) private var vSize
    private var compact: Bool { hSize == .compact }
    /// 手机横屏：播放页改成左唱片/右信息的两栏
    private var landscape: Bool { vSize == .compact }

    var body: some View {
        ZStack(alignment: .top) {
            ZStack(alignment: .top) {
                if landscape {
                    landscapeContent
                }
                if !landscape {
                    GeometryReader { g in
                // 这一列可用高度 = 屏高 - 顶部留白；唱片区按“可用高度 - 下面那一组实测高度”算
                // 这样无论机型多高，整列都不会超出屏幕（以前超出就被上下各摊一半，看着就是整页被拉伸）
                let topPad = listenTopPad(insets) + 52
                let avail = max(g.size.height - topPad, 120)
                VStack(spacing: 0) {
                    Spacer(minLength: 0)
                    if let song = listen.current {
                        // 唱片区：右滑是唱片、左滑是歌词，两块共用同一块地方
                        // 唱片区高度两头都一样，唱片贴底放、歌词铺满：切换时下面的歌名和按键不会跳
                        ZStack(alignment: .bottom) {
                            if showLyrics {
                                ListenLyricPanel(song: song,
                                                 progress: listen.progress,
                                                 duration: listen.duration,
                                                 onSeek: { t in
                                                     guard listen.duration > 1 else { return }
                                                     listen.seek(ratio: min(max(t / listen.duration, 0), 1))
                                                 })
                                    // 底边再伸出唱片区 55pt：负 padding 让面板底边落到唱片区下面，顶边跟着唱片区走
                                    .padding(.bottom, -55)
                                    .transition(.opacity.combined(with: .offset(y: 16)))
                            } else {
                                disc(song)
                                    .id(song.bvid)
                                    .offset(y: -50)   // 唱片整体上移 50pt
                                    .transition(.opacity.combined(with: .scale(scale: 0.94)))
                            }
                        }
                        .animation(.easeInOut(duration: 0.34), value: song.bvid)
                        .animation(.easeInOut(duration: 0.30), value: showLyrics)
                        // 有富余就顶到 406，地方不够先收这里（最低 240），收到底也不许顶出屏幕
                        .frame(height: min(compact ? 406 : 500,
                                           max(compact ? 240 : 320, avail - fixedH)),
                               alignment: .bottom)
                        .contentShape(Rectangle())
                        .background(GeometryReader { bg in
                            Color.clear.preference(key: DiscAreaKey.self,
                                                   value: bg.frame(in: .named("listenPage")))
                        })
                        .onPreferenceChange(DiscAreaKey.self) { r in
                            if r != discArea { discArea = r }
                        }
                        .simultaneousGesture(
                            DragGesture(minimumDistance: 20)
                                .onEnded { v in
                                    // 左边缘起步的横滑是“返回”，别在这儿又翻一次唱片/歌词
                                    guard v.startLocation.x > 24 else { return }
                                    let dx = v.translation.width
                                    let dy = v.translation.height
                                    guard abs(dx) > 55, abs(dx) > abs(dy) * 1.5 else { return }
                                    withAnimation(.easeInOut(duration: 0.30)) {
                                        showLyrics = (dx < 0)
                                    }
                                }
                        )
                        // 歌名、两句歌词、进度、按键：这一组高度实测出来，唱片区按它来收缩
                        VStack(spacing: 0) {
                            previewLyrics(song)
                            info(song)
                            progressBar
                            controls
                                // 歌名、进度条、按键这一组再往下贴近底部一点
                                .padding(.bottom, max(listenBottomPad(insets) - 34, 2))
                        }
                        .background(GeometryReader { bg in
                            Color.clear.preference(key: PlayerFixedHKey.self, value: bg.size.height)
                        })
                        .onPreferenceChange(PlayerFixedHKey.self) { h in
                            if abs(h - fixedH) > 0.5 { fixedH = h }
                        }
                    } else {
                        VStack(spacing: 10) {
                            Image(systemName: "music.note")
                                .font(.system(size: 30))
                                .foregroundColor(.white.opacity(0.3))
                            Text("还没有在放的歌")
                                .font(.system(size: 13))
                                .foregroundColor(KTV.dim)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                // 整列铺满宽度（不放歌时的提示才会居中，不再是贴着左边）
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 22)
                .padding(.top, topPad)
                    }
                }
                topBar
            }
            .coordinateSpace(name: "listenPage")
            // 右滑返回：只挪这一层内容，松手弹回或滑出去
            .offset(x: backOffset)
            .opacity(leavingBack ? 0.72 : 1)
            .animation(.easeOut(duration: 0.22), value: leavingBack)
            // 整层铺满、空白也吃触摸：不铺的话顶部一行和唱片之间的空隙收不到手势
            .contentShape(Rectangle())
            // 播放页随处上下滑：上滑下一首、下滑上一首（横滑仍归唱片区切歌词页）
            .simultaneousGesture(pageSwipe)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // 量一下本页真实宽度，右滑返回按它滑出去（横屏不能用 UIScreen 的宽度）
        .background(GeometryReader { g in
            Color.clear
                .onAppear { if g.size.width > 1 { pageW = g.size.width } }
                .onChange(of: g.size.width) { w in if w > 1 { pageW = w } }
        })
        // 背景必须是 background，不能当 ZStack 里的兄弟节点：兄弟节点带 ignoresSafeArea 会被撑成整屏高，
        // 把这一页的尺寸顶出可用区域，结果底部“首页/我的”那条被挤出屏幕；background 不参与尺寸计算，
        // 而且挂在偏移层外面，页面右滑时它不动，模糊封面不会每帧重画
        .background(backdrop)
        // 左缘右滑返回挂在这层外框上（外框不跟着偏移）：手指落在左边缘任意高度都接得住，
        // 比原来那条 24pt 的透明条靠得住
        .simultaneousGesture(backSwipe)
        .onAppear {
            refreshInsets()
            spin = listen.isPlaying && listen.current != nil
            if let song = listen.current { ensurePreviewLyrics(song) }
            KTVLog.add("listen: 播放页 top=\(insets.top) bottom=\(insets.bottom) 屏 \(UIScreen.main.bounds.width)x\(UIScreen.main.bounds.height)")
        }
        .onChange(of: listen.current?.bvid) { _ in
            if let song = listen.current { ensurePreviewLyrics(song) }
        }
        .onChange(of: vSize) { _ in
            // 转屏：顶部和两侧的安全区都变了，重新量
            refreshInsets()
        }
        .onChange(of: listen.isPlaying) { playing in
            spin = playing && listen.current != nil
        }
        .onChange(of: showLyrics) { shown in
            // 歌词页翻回唱片页：唱片是重新插进视图树的，repeatForever 的旋转不会自己接着跑
            guard !shown else { return }
            restartSpin()
        }
    }

    /// 横屏播放页：左边唱片（或整页歌词），右边歌名、两句歌词、进度、按键。
    /// 屏幕高度只有 400 出头，所以唱片区做成正方形撑满左半，右边一列从上往下排
    private var landscapeContent: some View {
        GeometryReader { g in
            // 右边那条安全区由外层 mainColumn 的 padding 让过了，这里只留自己的 18pt
            // 唱片区按“高度优先”定尺寸，剩下的宽度全给右边那一列，右栏不再挤成中间一条窄带
            let padTop = listenLandscapeTop(insets) + 38
            let padBottom: CGFloat = 10
            let sideBox = max(180, min(g.size.height - padTop - padBottom, g.size.width * 0.46))
            HStack(alignment: .center, spacing: 14) {
                ZStack {
                    if let song = listen.current {
                        if showLyrics {
                            ListenLyricPanel(song: song,
                                             progress: listen.progress,
                                             duration: listen.duration,
                                             onSeek: { t in
                                                 guard listen.duration > 1 else { return }
                                                 listen.seek(ratio: min(max(t / listen.duration, 0), 1))
                                             })
                                .transition(.opacity.combined(with: .offset(y: 16)))
                        } else {
                            disc(song, size: sideBox * 0.82)
                                .id(song.bvid)
                                .transition(.opacity.combined(with: .scale(scale: 0.94)))
                        }
                    } else {
                        VStack(spacing: 10) {
                            Image(systemName: "music.note")
                                .font(.system(size: 30))
                                .foregroundColor(.white.opacity(0.3))
                            Text("还没有在放的歌")
                                .font(.system(size: 13))
                                .foregroundColor(KTV.dim)
                        }
                    }
                }
                .frame(width: sideBox, height: sideBox)
                .animation(.easeInOut(duration: 0.34), value: listen.current?.bvid)
                .animation(.easeInOut(duration: 0.30), value: showLyrics)
                .contentShape(Rectangle())
                .background(GeometryReader { bg in
                    Color.clear.preference(key: DiscAreaKey.self,
                                           value: bg.frame(in: .named("listenPage")))
                })
                .onPreferenceChange(DiscAreaKey.self) { r in
                    if r != discArea { discArea = r }
                }
                .simultaneousGesture(
                    DragGesture(minimumDistance: 20)
                        .onEnded { v in
                            // 左边缘起步的横滑是“返回”，别在这儿又翻一次唱片/歌词
                            guard v.startLocation.x > 24 else { return }
                            let dx = v.translation.width
                            let dy = v.translation.height
                            guard abs(dx) > 45, abs(dx) > abs(dy) * 1.5 else { return }
                            withAnimation(.easeInOut(duration: 0.30)) {
                                showLyrics = (dx < 0)
                            }
                        }
                )

                if let song = listen.current {
                    VStack(spacing: 0) {
                        previewLyrics(song)
                        info(song)
                        progressBar
                        controls
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .padding(.leading, 18)
            .padding(.trailing, 18)
            .padding(.top, padTop)
            .padding(.bottom, padBottom)
        }
    }

    /// 播放页随处上下滑：上滑切下一首、下滑切上一首
    /// 纵向过 55pt、且纵向是横向的 1.25 倍以上就当场切，不等松手；
    /// 歌词页展开时，面板那块还是让歌词自己滚动，别把滚动吃掉
    private var pageSwipe: some Gesture {
        DragGesture(minimumDistance: 18, coordinateSpace: .named("listenPage"))
            .onChanged { v in
                let dx = v.translation.width
                let dy = v.translation.height
                // 还没切过、且已经过了阈值就当场切，不再等到松手（等松手会明显偏钝）
                guard !swipeFired else { return }
                guard abs(dy) > 55, abs(dy) > abs(dx) * 1.25 else { return }
                // 歌词页展开时：面板（含底下伸出的那 55pt）归歌词自己滚动，别把滚动吃掉
                if showLyrics {
                    let y = v.startLocation.y
                    if y >= discArea.minY - 60, y <= discArea.maxY + 60 { return }
                }
                guard listen.current != nil else { return }
                swipeFired = true
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                if dy < 0 { listen.next() } else { listen.prev() }
            }
            .onEnded { _ in swipeFired = false }
    }

    /// 让唱片重新转起来：先在关掉动画的情况下归零，下一帧再起转，避免看到倒转回去
    private func restartSpin() {
        var t = Transaction()
        t.disablesAnimations = true
        withTransaction(t) { spin = false }
        DispatchQueue.main.async {
            guard listen.isPlaying, listen.current != nil else { return }
            spin = true
        }
    }

    /// 当前这首是不是已经收藏了
    private var currentIsFavorite: Bool {
        guard let song = listen.current else { return false }
        return listen.isFavorite(song)
    }

    /// 唱片下面两句歌词：正在唱的一句 + 接下来一句，跟着进度往前走
    private func previewLyrics(_ song: Song) -> some View {
        let i = previewIndex(song)
        let cur: LyricLine? = (i >= 0 && i < previewLines.count) ? previewLines[i] : nil
        let nxt: LyricLine? = (i + 1 >= 0 && i + 1 < previewLines.count) ? previewLines[i + 1] : nil
        return VStack(spacing: 4) {
            // 横屏右栏比竖屏窄，字号降一档，别让 minimumScaleFactor 把整句硬缩进去
            rollText(cur?.text ?? (previewLines.isEmpty ? "" : "…"),
                     size: landscape ? 24 : 28, weight: .semibold,
                     color: KTV.goldFlat, key: cur?.id ?? -1)
            rollText(nxt?.text ?? " ",
                     size: landscape ? 20 : 24, weight: .regular,
                     color: .white.opacity(0.52), key: nxt?.id ?? -99)
        }
        .frame(height: landscape ? 62 : 74)
        .padding(.horizontal, 6)
        // 翻到歌词那一面时收起，避免和整页歌词重复；这一条不能再吃触摸，否则会挡住歌词面板下沿的校准键
        .opacity(showLyrics ? 0 : 1)
        .allowsHitTesting(!showLyrics)
        .animation(.easeInOut(duration: 0.20), value: showLyrics)
    }

    /// 一句歌词滚入滚出：旧的一句往上走、淡出，新的一句从下面升上来
    private func rollText(_ text: String, size: CGFloat, weight: Font.Weight,
                          color: Color, key: Int) -> some View {
        ZStack {
            Text(text)
                .font(.system(size: size, weight: weight))
                .foregroundColor(color)
                .lineLimit(1)
                .minimumScaleFactor(0.45)
                .frame(maxWidth: .infinity)
                .id(key)
                .transition(.asymmetric(
                    insertion: .move(edge: .bottom).combined(with: .opacity),
                    removal: .move(edge: .top).combined(with: .opacity)
                ))
        }
        .frame(height: size * 1.34)
        .clipped()
        .animation(.easeInOut(duration: 0.28), value: key)
    }

    /// 歌词校准值（歌词页里调过的那份，按歌曲存）
    private func previewOffset(_ song: Song) -> Double {
        guard let s = UserDefaults.standard.string(forKey: "ktv.lyric.offset"),
              let data = s.data(using: .utf8),
              let d = try? JSONDecoder().decode([String: Double].self, from: data) else { return 0 }
        return d[song.bvid] ?? 0
    }

    private func previewIndex(_ song: Song) -> Int {
        guard !previewLines.isEmpty else { return -1 }
        let t = listen.progress - previewOffset(song)
        if t < previewLines[0].time - 0.15 { return -1 }
        var lo = 0, hi = previewLines.count - 1, ans = 0
        while lo <= hi {
            let mid = (lo + hi) / 2
            if previewLines[mid].time <= t { ans = mid; lo = mid + 1 } else { hi = mid - 1 }
        }
        return ans
    }

    private func ensurePreviewLyrics(_ song: Song) {
        let key = song.bvid
        if key == previewRid, !previewLines.isEmpty { return }
        previewRid = key
        if let c = ListenLyric.shared.cached(key), !c.isEmpty {
            previewLines = c
            return
        }
        previewLines = []
        Task {
            let l = await ListenLyric.shared.load(song: song)
            await MainActor.run {
                guard previewRid == key else { return }
                previewLines = l
            }
        }
    }

    /// 屏幕左边缘往右滑返回：整页跟着手指走，过了阈值顺势滑出去
    /// 挂在整页外框上（外框不跟着偏移，坐标稳定），只认“从左边 44pt 以内起步、横向为主”的拖动
    private var backSwipe: some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { v in
                guard !leavingBack, v.startLocation.x < 44 else { return }
                let dx = v.translation.width
                // 只认横向：上下滑是切歌，别把整页跟着挪一下
                guard dx > 0, dx >= abs(v.translation.height) * 1.6 else { return }
                backOffset = max(0, min(dx, pageW > 1 ? pageW : UIScreen.main.bounds.width))
            }
            .onEnded { v in
                guard !leavingBack, v.startLocation.x < 44 else { return }
                let showWidth = UIScreen.main.bounds.width
                if backOffset > 80 && abs(v.translation.height) < 160 {
                    leavingBack = true
                    withAnimation(.easeOut(duration: 0.24)) { backOffset = showWidth }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) {
                        backOffset = 0
                        leavingBack = false
                        onClose()
                    }
                } else if backOffset > 0 {
                    withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) {
                        backOffset = 0
                    }
                }
            }
    }

    private var backdrop: some View {
        ZStack {
            KTV.bg
            if let song = listen.current {
                // 封面必须钉在一个固定的盒子里：CoverImage 是 resizable + aspectRatio(.fill)，
                // 只写 maxWidth/maxHeight 是约束不住的，它会按图片比例算出比盒子更大的尺寸，
                // 一旦这层被拿去参与布局（放进 ZStack 当兄弟节点），整页宽度就会被它撑到屏幕之外，
                // 结果是歌词框、进度条、底部 tab 全都被拉到屏幕外
                Color.clear
                    .overlay {
                        CoverImage(urlString: song.cover)
                            .blur(radius: 42)
                            .opacity(0.40)
                    }
                    .clipped()
            }
            LinearGradient(colors: [Color.black.opacity(0.30), Color.black.opacity(0.84)],
                           startPoint: .top, endPoint: .bottom)
        }
        .ignoresSafeArea()
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            Spacer()

            Button {
                if let song = listen.current { listen.toggleFavorite(song) }
            } label: {
                Image(systemName: currentIsFavorite ? "heart.fill" : "heart")
                    .font(.system(size: 15))
                    .foregroundColor(currentIsFavorite ? KTV.goldFlat : Color.white.opacity(0.85))
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(Color.white.opacity(0.14)))
            }
            .buttonStyle(KTVTapStyle())
        }
        // 横屏时外层 mainColumn 已经替我们让过右边那条安全区了，这里只留 22，别再叠一次
        .padding(.leading, 22)
        .padding(.trailing, 22)
        .padding(.top, landscape ? listenLandscapeTop(insets) : listenTopPad(insets) + 8)
    }

    private func disc(_ song: Song, size: CGFloat? = nil) -> some View {
        let s: CGFloat = size ?? (compact ? 220 : 300)
        return ZStack {
            Circle().fill(Color.black.opacity(0.55)).frame(width: s, height: s)
            Circle().stroke(Color.white.opacity(0.10), lineWidth: 1).frame(width: s, height: s)
            Circle().stroke(Color.white.opacity(0.06), lineWidth: 1).frame(width: s * 0.86, height: s * 0.86)
            CoverImage(urlString: song.cover)
                .frame(width: s * 0.62, height: s * 0.62)
                .clipShape(Circle())
            Circle().fill(Color.white.opacity(0.85)).frame(width: 6, height: 6)
        }
        .rotationEffect(.degrees(spin ? 360 : 0))
        .animation(spin ? Animation.linear(duration: 26).repeatForever(autoreverses: false) : .default,
                   value: spin)
        .padding(.top, 10)
    }

    private func info(_ song: Song) -> some View {
        // 歌名和歌手并成一行，别占两行的高度
        HStack(spacing: 8) {
            Text(song.title)
                .font(.system(size: compact ? 18 : 22, weight: .bold))
                .foregroundColor(.white)
                .lineLimit(1)
                .truncationMode(.tail)
                .layoutPriority(1)
            Text(song.author)
                .font(.system(size: 12))
                .foregroundColor(KTV.dim)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 12)
        .padding(.horizontal, 8)
    }

    private var progressBar: some View {
        VStack(spacing: 6) {
            if landscape {
                // 横屏：播放方式那颗键并到进度条同一行最左边，不再单独占一行悬在进度条上面
                HStack(spacing: 8) {
                    playModeButton
                    slider
                }
            } else {
                // 进度条上方最左边：播放方式（列表循环 / 单曲循环 / 顺序 / 随机）
                HStack(spacing: 0) {
                    playModeButton
                    Spacer(minLength: 0)
                }
                slider
            }

            HStack {
                Text(fmt(currentSeconds))
                Spacer()
                Text(fmt(listen.duration))
            }
            .font(.system(size: 10))
            .foregroundColor(KTV.dim)
        }
        .padding(.top, 10)
    }

    /// 播放方式键（列表循环 / 单曲循环 / 顺序 / 随机）
    private var playModeButton: some View {
        Button { listen.cyclePlayMode() } label: {
            Image(systemName: listen.playMode.icon)
                .font(.system(size: 13))
                .foregroundColor(.white.opacity(0.55))
                .frame(width: 28, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(KTVTapStyle())
    }

    private var slider: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let ratio = dragRatio ?? (listen.duration > 1 ? min(max(listen.progress / listen.duration, 0), 1) : 0)
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.15)).frame(height: 4)
                Capsule().fill(KTV.goldFlat)
                    .frame(width: max(4, w * CGFloat(ratio)), height: 4)
                Circle().fill(Color.white)
                    .frame(width: 12, height: 12)
                    .offset(x: max(0, w * CGFloat(ratio) - 6))
            }
            .frame(height: 16)
            .animation(dragRatio == nil ? .linear(duration: 0.32) : .interactiveSpring(),
                       value: ratio)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { v in
                        dragRatio = Double(min(max(v.location.x / max(w, 1), 0), 1))
                    }
                    .onEnded { v in
                        let r = Double(min(max(v.location.x / max(w, 1), 0), 1))
                        listen.seek(ratio: r)
                        dragRatio = nil
                    }
            )
        }
        .frame(height: 16)
    }

    /// 拖动时显示手指位置对应的时间，松手后回到真实进度
    private var currentSeconds: Double {
        if let r = dragRatio { return r * listen.duration }
        return listen.progress
    }

    private var controls: some View {
        HStack(spacing: compact ? 14 : 26) {
            Button { withAnimation(.easeInOut(duration: 0.30)) { showLyrics.toggle() } } label: {
                sideBtn("歌词", "text.alignleft", on: showLyrics)
            }
            .buttonStyle(KTVTapStyle())

            Button { listen.prev() } label: {
                Image(systemName: "backward.end.fill")
                    .font(.system(size: 22))
                    .foregroundColor(.white.opacity(0.8))
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(KTVTapStyle())

            Button { listen.toggle() } label: {
                ZStack {
                    Circle().fill(KTV.gold).frame(width: 64, height: 64)
                    Image(systemName: listen.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundColor(.white)
                        .offset(x: listen.isPlaying ? 0 : 1.5)
                }
            }
            .buttonStyle(KTVTapStyle())

            Button { listen.next() } label: {
                Image(systemName: "forward.end.fill")
                    .font(.system(size: 22))
                    .foregroundColor(.white.opacity(0.8))
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(KTVTapStyle())

            Button { showQueue = true } label: {
                sideBtn("列表", "list.bullet", on: false)
            }
            .buttonStyle(KTVTapStyle())
        }
        .padding(.top, 16)
        // 底部留一截空，让进度条和这排按键整体往下坐（横屏这一列本来就居中，只留一点点）
        .padding(.bottom, landscape ? 6 : (compact ? 28 : 56))
    }

    /// 歌词 / 列表 这种小键：图标下面带一个小字
    private func sideBtn(_ t: String, _ icon: String, on: Bool) -> some View {
        VStack(spacing: 3) {
            Image(systemName: icon)
                .font(.system(size: 15))
                .foregroundColor(on ? KTV.goldFlat : Color.white.opacity(0.55))
            Text(t)
                .font(.system(size: 9))
                .foregroundColor(on ? KTV.goldFlat : Color.white.opacity(0.42))
        }
        .frame(width: 36, height: 44)
    }

    private func fmt(_ s: Double) -> String {
        guard s.isFinite, s > 0 else { return "00:00" }
        let t = Int(s)
        let m = t / 60
        let sec = t % 60
        if m >= 60 { return String(format: "%d:%02d:%02d", m / 60, m % 60, sec) }
        return String(format: "%02d:%02d", m, sec)
    }

    private func refreshInsets() {
        listenApplyInsets { e in insets = e }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            listenApplyInsets { e in insets = e }
        }
    }
}

// MARK: - 歌词页

/// 唱片区翻到歌词那一面：跟着播放逐句走，当前一句放大居中，点某一句直接跳那一秒
struct ListenLyricPanel: View {
    let song: Song
    let progress: Double
    let duration: Double
    var onSeek: (Double) -> Void

    @State private var lines: [LyricLine] = []
    @State private var loading = true
    @State private var loadedRid = ""
    @State private var idx = -1
    /// 手动滚歌词的时候先别自动跟，免得跟手指抢
    @State private var holdUntil = Date()
    /// 刚刚滑过（不是点）：这时候松手不要当成点歌词跳句
    @State private var lastMoveAt = Date.distantPast
    /// 歌词校准：正值＝歌词整体往后推（看着“慢”），按歌曲记住
    @State private var offset: Double = 0

    /// 歌词字号：放大 1.5 倍
    @Environment(\.horizontalSizeClass) private var hSize
    private var compact: Bool { hSize == .compact }
    private var lyricScale: CGFloat { 1.5 }
    private var transScale: CGFloat { 1.1 }

    private let offsetKey = "ktv.lyric.offset"

    var body: some View {
        Group {
            if loading {
                tip("歌词加载中…")
            } else if lines.isEmpty {
                tip("这首歌没有歌词")
            } else {
                VStack(spacing: 0) {
                    list
                    adjustBar
                }
            }
        }
        .frame(maxWidth: .infinity)
        .frame(maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 18).fill(Color.black.opacity(0.30)))
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .padding(.top, 10)
        .onAppear { reload() }
        .onChange(of: song.bvid) { _ in reload() }
        .onChange(of: progress) { p in
            let i = index(at: p)
            if i != idx { idx = i }
        }
    }

    private var list: some View {
        GeometryReader { geo in
            ScrollViewReader { proxy in
                ScrollView(showsIndicators: false) {
                    LazyVStack(spacing: 12) {
                        ForEach(lines) { line in
                            row(line).id(line.id)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, geo.size.height / 2)
                }
                .mask(LinearGradient(stops: [.init(color: .clear, location: 0),
                                             .init(color: .black, location: 0.14),
                                             .init(color: .black, location: 0.86),
                                             .init(color: .clear, location: 1)],
                                     startPoint: .top, endPoint: .bottom))
                .onChange(of: idx) { i in
                    guard i >= 0, i < lines.count, Date() >= holdUntil else { return }
                    withAnimation(.easeInOut(duration: 0.35)) {
                        proxy.scrollTo(lines[i].id, anchor: .center)
                    }
                }
                .simultaneousGesture(
                    DragGesture(minimumDistance: 8)
                        .onChanged { v in
                            holdUntil = Date().addingTimeInterval(3)
                            if abs(v.translation.width) > 6 || abs(v.translation.height) > 6 {
                                lastMoveAt = Date()
                            }
                        }
                )
            }
        }
    }

    private func row(_ line: LyricLine) -> some View {
        let cur = line.id == idx
        return Button {
            // 刚滑过就别跳：左右滑是收起/展开歌词页，不能被当成点了这一句
            guard Date().timeIntervalSince(lastMoveAt) > 0.30 else { return }
            holdUntil = Date().addingTimeInterval(3)
            idx = line.id
            onSeek(line.time + offset)
        } label: {
            VStack(spacing: cur ? 6 : 5) {
                Text(line.text)
                    .font(.system(size: (cur ? 19 : 15) * lyricScale, weight: cur ? .semibold : .regular))
                    .foregroundColor(cur ? KTV.goldFlat : Color.white.opacity(0.48))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                if !line.trans.isEmpty {
                    Text(line.trans)
                        .font(.system(size: (cur ? 14.5 : 12.5) * transScale))
                        .foregroundColor(cur ? KTV.goldFlat.opacity(0.95) : Color.white.opacity(0.32))
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(KTVTapStyle())
        .animation(.easeInOut(duration: 0.18), value: idx)
    }

    /// 歌词校准条：快＝歌词提前出现，慢＝往后推；步进 100ms 和 1s，按歌曲记住
    private var adjustBar: some View {
        HStack(spacing: 5) {
            adj("快1s") { setOffset(offset - 1) }
            adj("快0.1s") { setOffset(offset - 0.1) }
            Text(offsetText)
                .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                .foregroundColor(offset == 0 ? Color.white.opacity(0.40) : KTV.goldFlat)
                .frame(minWidth: 46)
            adj("慢0.1s") { setOffset(offset + 0.1) }
            adj("慢1s") { setOffset(offset + 1) }
            if offset != 0 {
                adj("复位") { setOffset(0) }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity)
        .background(Color.black.opacity(0.32))
        .overlay(alignment: .top) {
            Rectangle().fill(Color.white.opacity(0.07)).frame(height: 1)
        }
    }

    private var offsetText: String {
        offset == 0 ? "0ms" : String(format: "%+dms", Int((offset * 1000).rounded()))
    }

    private func adj(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 9.5, weight: .medium))
                .foregroundColor(.white.opacity(0.72))
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 5)
                .padding(.vertical, 4)
                .background(Capsule().fill(Color.white.opacity(0.10)))
        }
        .buttonStyle(KTVTapStyle())
    }

    private func setOffset(_ v: Double) {
        offset = min(max((v * 10).rounded() / 10, -5), 5)
        var dict = storedOffsets()
        if offset == 0 {
            dict.removeValue(forKey: song.bvid)
        } else {
            dict[song.bvid] = offset
        }
        saveOffsets(dict)
        idx = index(at: progress)
    }

    /// 校准值存成 JSON 字符串：直接拿 dictionary(forKey:) 取出来是 NSNumber，强转 Double 会失败
    private func storedOffsets() -> [String: Double] {
        guard let s = UserDefaults.standard.string(forKey: offsetKey),
              let data = s.data(using: .utf8),
              let v = try? JSONDecoder().decode([String: Double].self, from: data) else { return [:] }
        return v
    }

    private func saveOffsets(_ v: [String: Double]) {
        guard let data = try? JSONEncoder().encode(v),
              let s = String(data: data, encoding: .utf8) else { return }
        UserDefaults.standard.set(s, forKey: offsetKey)
    }

    private func tip(_ t: String) -> some View {
        VStack(spacing: 6) {
            Text(t)
                .font(.system(size: 12))
                .foregroundColor(.white.opacity(0.55))
            if !loading {
                Text(song.title)
                    .font(.system(size: 11))
                    .foregroundColor(KTV.dim)
                    .lineLimit(1)
                    .padding(.horizontal, 12)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// 当前进度落在哪一句（二分：最后一条时间 ≤ 进度）。offset 把歌词整体平移后再比
    private func index(at t: Double) -> Int {
        guard !lines.isEmpty else { return -1 }
        let cur = t - offset
        if cur < lines[0].time - 0.15 { return -1 }
        var lo = 0, hi = lines.count - 1, ans = 0
        while lo <= hi {
            let mid = (lo + hi) / 2
            if lines[mid].time <= cur { ans = mid; lo = mid + 1 } else { hi = mid - 1 }
        }
        return ans
    }

    private func reload() {
        // 每首歌自己记一份歌词校准
        offset = storedOffsets()[song.bvid] ?? 0
        let key = song.bvid
        if key == loadedRid && !lines.isEmpty { return }
        loadedRid = key
        if let c = ListenLyric.shared.cached(key), !c.isEmpty {
            lines = c
            loading = false
            idx = index(at: progress)
            return
        }
        lines = []
        loading = true
        idx = -1
        let at = progress
        Task {
            let l = await ListenLyric.shared.load(song: song)
            await MainActor.run {
                guard loadedRid == key else { return }
                lines = l
                loading = false
                idx = index(at: at)
            }
        }
    }
}

// MARK: - 点歌后的下一步选择

/// 列表里点一首歌：先不直接开播，把下一步的选择摆出来
struct ListenSongActions: View {
    let song: Song
    var onPlayNext: () -> Void
    var onPlay: () -> Void
    var onAddToList: () -> Void
    var onFavorite: () -> Void
    var onClose: () -> Void

    @ObservedObject private var listen = ListenStore.shared

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.black.opacity(0.42)
                .ignoresSafeArea()
                .onTapGesture { onClose() }

            VStack(spacing: 14) {
                VStack(spacing: 3) {
                    Text(song.title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(.white)
                        .lineLimit(1)
                    Text(song.author)
                        .font(.system(size: 11))
                        .foregroundColor(KTV.dim)
                        .lineLimit(1)
                }

                HStack(spacing: 8) {
                    action("播放", "play.fill", onPlay)
                    action("下一首播放", "text.insert", onPlayNext)
                    action("加入列表", "text.badge.plus", onAddToList)
                    action(listen.isFavorite(song) ? "取消收藏" : "收藏",
                           listen.isFavorite(song) ? "heart.fill" : "heart",
                           onFavorite)
                }

                Button(action: onClose) {
                    Text("取消")
                        .font(.system(size: 12))
                        .foregroundColor(.white.opacity(0.6))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.06)))
                }
                .buttonStyle(KTVTapStyle())
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 16).fill(KTV.panel))
            .padding(.horizontal, 14)
            .padding(.bottom, 18)
        }
    }

    private func action(_ title: String, _ icon: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            VStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 15))
                    .foregroundColor(KTV.goldFlat)
                Text(title)
                    .font(.system(size: 11))
                    .foregroundColor(.white)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.07)))
        }
        .buttonStyle(KTVTapStyle())
    }
}

// MARK: - 行左滑露出删除

struct SwipeDeleteRow<Content: View>: View {
    private let onDelete: () -> Void
    private let onTap: () -> Void
    private let content: Content

    @State private var dx: CGFloat = 0
    @State private var dragBase: CGFloat?

    init(onDelete: @escaping () -> Void,
         onTap: @escaping () -> Void,
         @ViewBuilder content: () -> Content) {
        self.onDelete = onDelete
        self.onTap = onTap
        self.content = content()
    }

    var body: some View {
        content
            .offset(x: dx)
            .contentShape(Rectangle())
            // 点击自己认：滑开过的那一行，点一下只是收回去，不播
            .onTapGesture {
                if dx < -1 {
                    withAnimation(.easeOut(duration: 0.16)) { dx = 0 }
                } else {
                    onTap()
                }
            }
            .simultaneousGesture(
                DragGesture(minimumDistance: 16)
                    .onChanged { v in
                        guard abs(v.translation.width) > abs(v.translation.height) else { return }
                        let base = dragBase ?? dx
                        if dragBase == nil { dragBase = dx }
                        dx = max(-80, min(0, base + v.translation.width))
                    }
                    .onEnded { v in
                        if abs(v.translation.width) > abs(v.translation.height) {
                            withAnimation(.easeOut(duration: 0.16)) {
                                dx = (dx < -36 || v.translation.width < -60) ? -80 : 0
                            }
                        }
                        dragBase = nil
                    }
            )
            // 删除按钮放在最上层：露出来的那条 80pt 全归它，行抢不到这次点击
            .overlay(alignment: .trailing) {
                if dx < -6 {
                    Button(action: {
                        withAnimation(.easeOut(duration: 0.16)) { dx = 0 }
                        onDelete()
                    }) {
                        Text("删除")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(.white)
                            .frame(width: 80)
                            .frame(maxHeight: .infinity)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(KTVTapStyle())
                    .background(RoundedRectangle(cornerRadius: 10)
                        .fill(Color(red: 0.82, green: 0.18, blue: 0.22)))
                }
            }
    }
}

// MARK: - 收藏 / 最近播放 / 播放列表 浮窗（点空白收回）

enum ListenPanelKind {
    case favorites
    case recent
    case queue

    var title: String {
        switch self {
        case .favorites: return "我的收藏"
        case .recent: return "最近播放"
        case .queue: return "播放列表"
        }
    }

    var emptyText: String {
        switch self {
        case .favorites: return "还没有收藏。播放页右上角点爱心就能收藏。"
        case .recent: return "还没听过歌。回首页搜一首。"
        case .queue: return "列表是空的，先搜一首歌"
        }
    }
}

struct ListenTracksPanel: View {
    let kind: ListenPanelKind
    let insets: EdgeInsets
    var onClose: () -> Void
    var onPlayed: () -> Void = {}

    @ObservedObject private var listen = ListenStore.shared

    @Environment(\.verticalSizeClass) private var vSize
    /// 横屏：屏高只有 400 出头，浮窗不能再按 420 往上报，否则会顶出屏幕
    private var landscape: Bool { vSize == .compact }

    /// 0 原样、1 按歌名、2 按歌手
    @State private var sortMode = 0
    @State private var selecting = false
    @State private var selected = Set<String>()
    /// 点了哪一首，等用户选下一步（播放列表面板不用这个）
    @State private var pending: Song?

    var body: some View {
        ZStack(alignment: .bottom) {
            VStack(spacing: 0) {
                header
                toolbar
                content
            }
            .background(RoundedRectangle(cornerRadius: 18).fill(KTV.panel))
            .padding(.horizontal, 10)
            // 横屏整屏很宽，浮窗别拉成一条长带，收在中段就行
            .frame(maxWidth: landscape ? 620 : .infinity)
            .padding(.bottom, max(listenBottomPad(insets), 10))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            Color.black.opacity(0.45)
                .ignoresSafeArea()
                .onTapGesture { onClose() }
        )
        .overlay {
            if let s = pending {
                ListenSongActions(song: s,
                                  onPlayNext: { listen.insertAfterCurrent(s); pending = nil },
                                  onPlay: {
                                      pending = nil
                                      listen.playAppended(s)
                                      onClose()
                                      onPlayed()
                                  },
                                  onAddToList: { listen.appendToQueue(s); pending = nil },
                                  onFavorite: { listen.toggleFavorite(s); pending = nil },
                                  onClose: { pending = nil })
            }
        }
    }

    // MARK: 数据

    /// 浮窗里现在要显示的整份列表
    private var allSongs: [Song] {
        let raw: [Song]
        switch kind {
        case .favorites: raw = listen.favorites
        case .recent: raw = listen.recent
        case .queue: raw = listen.queue
        }
        switch sortMode {
        case 1: return raw.sorted { $0.title < $1.title }
        case 2: return raw.sorted { $0.author < $1.author }
        default: return raw
        }
    }

    private var sortLabel: String {
        switch sortMode {
        case 1: return "按歌名"
        case 2: return "按歌手"
        default: return "原样"
        }
    }

    private var upcomingIdx: [Int] {
        guard listen.index >= 0, listen.index + 1 < listen.queue.count else { return [] }
        return Array((listen.index + 1)..<listen.queue.count)
    }

    private var playedIdx: [Int] {
        guard listen.index > 0 else { return [] }
        return Array(0..<min(listen.index, listen.queue.count))
    }

    // MARK: 头部

    private var header: some View {
        HStack(spacing: 8) {
            Text(kind.title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(.white)
            Text("\(allSongs.count) 首")
                .font(.system(size: 10))
                .foregroundColor(KTV.dim)
            Spacer()
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.white.opacity(0.5))
            }
            .buttonStyle(KTVTapStyle())
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 8)
    }

    private var toolbar: some View {
        HStack(spacing: 8) {
            if selecting {
                chip(selected.count >= allSongs.count && !allSongs.isEmpty ? "取消全选" : "全选") {
                    if selected.count >= allSongs.count {
                        selected.removeAll()
                    } else {
                        selected = Set(allSongs.map { $0.bvid })
                    }
                }
                chip("删除 \(selected.count)") { deleteSelected() }
                    .opacity(selected.isEmpty ? 0.4 : 1)
                Spacer()
                chip("取消") {
                    selecting = false
                    selected.removeAll()
                }
            } else {
                chipAccent("全部播放") { playAll() }
                chip("排序：\(sortLabel)") {
                    sortMode = (sortMode + 1) % 3
                    if kind == .queue { listen.resortQueue(sortMode) }
                }
                chip("清空") { clearAll() }
                    .opacity(allSongs.isEmpty ? 0.4 : 1)
                Spacer()
                chip("多选") { selecting = true }
                    .opacity(allSongs.isEmpty ? 0.4 : 1)
            }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
    }

    private func chip(_ t: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(t)
                .font(.system(size: 10))
                .foregroundColor(.white.opacity(0.78))
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(Capsule().fill(Color.white.opacity(0.10)))
        }
        .buttonStyle(KTVTapStyle())
    }

    private func chipAccent(_ t: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 3) {
                Image(systemName: "play.fill")
                    .font(.system(size: 9))
                Text(t)
                    .font(.system(size: 10, weight: .semibold))
            }
            .foregroundColor(.white)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(Capsule().fill(KTV.gold))
        }
        .buttonStyle(KTVTapStyle())
    }

    // MARK: 内容

    @ViewBuilder private var content: some View {
        if allSongs.isEmpty {
            Text(kind.emptyText)
                .font(.system(size: 11))
                .foregroundColor(KTV.dim)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 26)
        } else {
            ScrollView {
                Group {
                    if kind == .queue {
                        VStack(alignment: .leading, spacing: 12) {
                            if !upcomingIdx.isEmpty {
                                groupTitle("待播放 \(upcomingIdx.count) 首")
                                rowsByIndex(upcomingIdx)
                            }
                            if listen.current != nil {
                                groupTitle("正在播放")
                                rowsByIndex([listen.index])
                            }
                            if !playedIdx.isEmpty {
                                groupTitle("已播放 \(playedIdx.count) 首")
                                rowsByIndex(playedIdx)
                            }
                        }
                    } else {
                        VStack(spacing: 6) {
                            ForEach(Array(allSongs.enumerated()), id: \.element.id) { i, song in
                                rowWrap(song, isCurrent: song.bvid == listen.current?.bvid) {
                                    rowTap(song)
                                }
                                .ktvRowIn(i)
                            }
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 12)
            }
            .frame(maxHeight: landscape ? 186 : 420)
        }
    }

    private func groupTitle(_ t: String) -> some View {
        Text(t)
            .font(.system(size: 11))
            .foregroundColor(KTV.dim)
    }

    private func rowsByIndex(_ idx: [Int]) -> some View {
        VStack(spacing: 6) {
            ForEach(idx, id: \.self) { i in
                rowAt(i)
            }
        }
    }

    @ViewBuilder private func rowAt(_ i: Int) -> some View {
        if i >= 0 && i < listen.queue.count {
            rowWrap(listen.queue[i], isCurrent: i == listen.index) {
                if selecting {
                    toggle(listen.queue[i])
                } else {
                    listen.playIndex(i)
                    onClose()
                    onPlayed()
                }
            }
        }
    }

    @ViewBuilder private func rowWrap(_ song: Song, isCurrent: Bool, tap: @escaping () -> Void) -> some View {
        if selecting {
            HStack(spacing: 8) {
                Image(systemName: selected.contains(song.bvid) ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 15))
                    .foregroundColor(selected.contains(song.bvid) ? KTV.goldFlat : Color.white.opacity(0.35))
                    .frame(width: 18)
                ListenSongRow(song: song, isCurrent: isCurrent, onTap: tap)
            }
        } else {
            SwipeDeleteRow(onDelete: { delete(song) }, onTap: tap) {
                ListenSongRowBody(song: song, isCurrent: isCurrent)
            }
        }
    }

    // MARK: 操作

    private func rowTap(_ song: Song) {
        if selecting {
            toggle(song)
        } else {
            // 先弹下一步的选择，不直接开播
            pending = song
        }
    }

    private func toggle(_ song: Song) {
        if selected.contains(song.bvid) {
            selected.remove(song.bvid)
        } else {
            selected.insert(song.bvid)
        }
    }

    private func playAll() {
        guard let first = allSongs.first else { return }
        if kind == .queue, listen.queue.count == allSongs.count,
           let i = listen.queue.firstIndex(where: { $0.bvid == first.bvid }) {
            listen.playIndex(i)
        } else {
            listen.play(first, in: allSongs)
        }
        onClose()
        onPlayed()
    }

    private func delete(_ song: Song) {
        switch kind {
        case .favorites:
            listen.removeFavorites([song.bvid])
        case .recent:
            listen.removeRecent([song.bvid])
        case .queue:
            if let i = listen.queue.firstIndex(where: { $0.bvid == song.bvid }) {
                listen.removeFromQueue([i])
            }
        }
        selected.remove(song.bvid)
    }

    private func deleteSelected() {
        guard !selected.isEmpty else { return }
        let ids = selected
        switch kind {
        case .favorites:
            listen.removeFavorites(ids)
        case .recent:
            listen.removeRecent(ids)
        case .queue:
            let idxs = Set(listen.queue.enumerated()
                .filter { ids.contains($0.element.bvid) }
                .map { $0.offset })
            listen.removeFromQueue(idxs)
        }
        selected.removeAll()
        selecting = false
    }

    private func clearAll() {
        switch kind {
        case .favorites: listen.clearFavorites()
        case .recent: listen.clearRecent()
        case .queue: listen.clearQueue()
        }
        selected.removeAll()
        selecting = false
    }
}

// MARK: - 首页卡片数据（先用歌名关键词去搜，等接了正式歌源再换）

struct ListenCardData: Identifiable {
    let id = UUID()
    let title: String
    let sub: String
    let keyword: String
    let mark: String
    let colors: [Color]
    var image: String = ""

    static let all: [ListenCardData] = [
        ListenCardData(title: "热歌推荐", sub: "当下最热的那批", keyword: "热歌", mark: "热",
                       colors: [Color(red: 1.0, green: 0.45, blue: 0.35), Color(red: 0.9, green: 0.2, blue: 0.45)],
                       image: "listen_hot"),
        ListenCardData(title: "华语金曲", sub: "一张嘴就会唱", keyword: "华语", mark: "华",
                       colors: [Color(red: 0.35, green: 0.5, blue: 1.0), Color(red: 0.2, green: 0.25, blue: 0.7)],
                       image: "listen_mandarin"),
        ListenCardData(title: "经典老歌", sub: "时间留下的声音", keyword: "经典老歌", mark: "典",
                       colors: [Color(red: 0.55, green: 0.35, blue: 0.9), Color(red: 0.3, green: 0.2, blue: 0.6)],
                       image: "listen_classic"),
        ListenCardData(title: "DJ 舞曲", sub: "越听越上头", keyword: "DJ", mark: "DJ",
                       colors: [Color(red: 0.2, green: 0.75, blue: 0.65), Color(red: 0.1, green: 0.4, blue: 0.5)],
                       image: "listen_dance"),
        ListenCardData(title: "情歌", sub: "适合一个人听", keyword: "情歌", mark: "情",
                       colors: [Color(red: 0.95, green: 0.35, blue: 0.6), Color(red: 0.55, green: 0.2, blue: 0.5)],
                       image: "listen_love"),
        ListenCardData(title: "影视金曲", sub: "片头一起就想起剧情", keyword: "影视金曲", mark: "影",
                       colors: [Color(red: 0.9, green: 0.6, blue: 0.2), Color(red: 0.6, green: 0.3, blue: 0.1)],
                       image: "listen_film")
    ]

    static let rank: [ListenCardData] = [
        ListenCardData(title: "热歌榜", sub: "热门度最高的歌", keyword: "热歌", mark: "热",
                       colors: [Color(red: 1.0, green: 0.4, blue: 0.3), Color(red: 0.85, green: 0.18, blue: 0.35)]),
        ListenCardData(title: "新歌榜", sub: "最近出来的新歌", keyword: "新歌", mark: "新",
                       colors: [Color(red: 0.3, green: 0.65, blue: 1.0), Color(red: 0.15, green: 0.3, blue: 0.75)]),
        ListenCardData(title: "华语榜", sub: "华语歌里最能打的", keyword: "华语", mark: "华",
                       colors: [Color(red: 0.6, green: 0.4, blue: 0.95), Color(red: 0.35, green: 0.2, blue: 0.65)])
    ]
}

// MARK: - 安全区兜底（量不到就按机型给保底，顶部控件不允许贴着状态栏）

func listenTopPad(_ insets: EdgeInsets) -> CGFloat {
    if insets.top > 1 { return insets.top }
    return UIDevice.current.userInterfaceIdiom == .pad ? 24 : 47
}

func listenBottomPad(_ insets: EdgeInsets) -> CGFloat {
    if insets.bottom > 1 { return insets.bottom }
    return UIDevice.current.userInterfaceIdiom == .pad ? 12 : 34
}

/// 横屏时左右两侧要留出来的宽度：灵动岛、屏幕圆角都在这一条上。
/// 转屏方向不同，灵动岛会落在左边或右边，所以两边都留；量不到安全区就按机型给个保底
func listenLandscapeSide(_ insets: EdgeInsets) -> CGFloat {
    let v = max(insets.leading, insets.trailing)
    if v > 1 { return v }
    return UIDevice.current.userInterfaceIdiom == .pad ? 20 : 48
}

/// 横屏顶部的留白：状态栏那一带（时间在左上角）。量到安全区就用它，量不到给保底，别让内容贴着顶边
func listenLandscapeTop(_ insets: EdgeInsets) -> CGFloat {
    if insets.top > 1 { return min(insets.top + 4, 26) }
    return 12
}

// MARK: - 安全区（窗口的 safeAreaInsets 有几次会先返回 0，量到 0 就隔一会儿再量）

func listenWindowInsets() -> EdgeInsets? {
    let scene = UIApplication.shared.connectedScenes
        .compactMap { $0 as? UIWindowScene }
        .first
    let wins = scene?.windows ?? []
    // 诊断浮窗的层级比主窗口高，从它那儿量安全区会量出 0，所以先找普通层级的那一个
    let win = wins.first(where: { $0.windowLevel == .normal && !$0.isHidden })
        ?? wins.first(where: { $0.isKeyWindow })
        ?? wins.first
    guard let s = win?.safeAreaInsets else { return nil }
    if s.top <= 1 && s.bottom <= 1 && s.left <= 1 && s.right <= 1 { return nil }
    return EdgeInsets(top: s.top, leading: s.left, bottom: s.bottom, trailing: s.right)
}

func listenApplyInsets(_ apply: @escaping (EdgeInsets) -> Void, tries: Int = 10) {
    if let e = listenWindowInsets() {
        apply(e)
        return
    }
    guard tries > 0 else { return }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
        listenApplyInsets(apply, tries: tries - 1)
    }
}
