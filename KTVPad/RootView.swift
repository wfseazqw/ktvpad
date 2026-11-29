import SwiftUI
import UIKit

enum Tab: String, CaseIterable {
    case recommend = "推荐"
    case singer = "歌星"
    case category = "分类"
    case playlist = "歌单"
    case mine = "我的"

    var icon: String {
        switch self {
        case .recommend: return "sparkles"
        case .singer: return "person.2.fill"
        case .category: return "square.grid.2x2.fill"
        case .playlist: return "music.note.list"
        case .mine: return "person.crop.circle"
        }
    }
}

struct RootView: View {
    @EnvironmentObject var store: QueueStore
    @EnvironmentObject var lib: LibraryStore
    @Environment(\.horizontalSizeClass) private var hSize

    private var compact: Bool { hSize == .compact }

    @State private var tab: Tab = .recommend
    /// 已经建过一次的页签：建过就一直留着，来回切只是显示/隐藏，不销毁、不重建
    @State private var visitedTabs: Set<Tab> = [.recommend]
    @State private var searchText = ""
    @State private var showSettings = false
    /// 搜索结果直接替换主画面（顶栏就是输入框，不再弹独立的搜索层）
    @State private var showingResults = false
    /// 结果页现在挂着哪个关键词：每个关键词各有一份常驻数据（歌单/歌手/顶搜共用这套）
    @State private var resultKeyword = ""
    @State private var showQueue = false
    @State private var toast: String = ""
    @State private var idleCount = 0
    @State private var topBarHeight: CGFloat = 61
    /// 底栏小面板（切伴奏方式 / 调音）；放在整屏层，点别处就能收回
    @State private var barPanel: BarPanel = .none
    /// 底栏实际高度，用来把小面板摆在它正上方
    @State private var barHeight: CGFloat = 96

    /// 键盘当前高度（0 = 键盘没弹）；只用来判断“现在能不能重新量安全区”
    @State private var keyboardHeight: CGFloat = 0
    /// 启动时量一次安全区，之后固定不动（键盘不再影响排版）
    @State private var fixedTop: CGFloat = 20
    @State private var fixedBottom: CGFloat = 0
    @State private var fixedLeft: CGFloat = 0
    @State private var fixedRight: CGFloat = 0
    /// 整页的宽高也量一次固定下来（只在没键盘、转屏、正常激活时刷新）
    @State private var pageSize: CGSize = UIScreen.main.bounds.size
    /// 页面在窗口坐标里的真实纵向位置（诊断用：证明画面到底有没有真的动）
    @State private var pageOriginY: CGFloat = 0

    private let ticker = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    /// 只在没键盘的时候量当前窗口的安全区，量到就固定下来
    private func refreshInsets() {
        guard keyboardHeight == 0 else { return }
        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first
        let win = scene?.windows.first(where: { $0.isKeyWindow }) ?? scene?.windows.first
        guard let insets = win?.safeAreaInsets else { return }
        fixedTop = insets.top
        fixedBottom = insets.bottom
        fixedLeft = insets.left
        fixedRight = insets.right
        if let b = win?.bounds.size, b.width > 0, b.height > 0, b != pageSize {
            pageSize = b
        }
    }

    var body: some View {
        ZStack(alignment: .trailing) {
            HStack(spacing: 0) {
                SideNav(tab: $tab,
                        compact: compact,
                        onSettings: { showSettings = true },
                        onGotoListen: {
                            // 换楼：这边先停（listenMode 的 didSet 负责），再按开关在那边起播
                            store.listenMode = true
                            ListenStore.shared.autoPlayOnEntering()
                        },
                        onClearQueue: { store.clearPending() }) { newTab in
                    // 换页签就退场：结果页关掉、搜索框清空，别把上一页的关键词带过去
                    showingResults = false
                    resultKeyword = ""
                    searchText = ""
                    showQueue = false
                    barPanel = .none
                    tab = newTab
                    visitedTabs.insert(newTab)
                }
                .frame(width: compact ? 66 : 95)

                // 搜索栏单独做成顶部安全区插入（safeAreaInset），不参与下面内容区的布局；
                // 键盘弹出时只压下面这块，搜索栏钉在顶部不动
                VStack(spacing: 0) {
                    content
                }
                .safeAreaInset(edge: .top, spacing: 0) {
                    VStack(spacing: 0) {
                        TopBar(searchText: $searchText,
                               sourceType: Binding(get: { store.defaultSourceType },
                                                   set: { selectType($0) }),
                               compact: compact,
                               onSubmit: { submit() },
                               onSettings: { showSettings = true })
                        .background(
                            GeometryReader { geo in
                                Color.clear.preference(key: TopBarHeightKey.self, value: geo.size.height)
                            }
                        )
                        Rectangle().fill(Color.white.opacity(0.06)).frame(height: 1)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            // 键盘不要参与布局：弹出来只是浮在上面，整页原地不动
            .ignoresSafeArea(.keyboard)
            .background(KTVBackdrop())
            // 已点：浮层。顶部让开搜索栏，宽度固定，不参与主界面布局
            if showQueue {
                // 点别的地方就把已点面板收回去（左侧导航留出来，点它直接切页签）
                Color.black.opacity(0.35)
                    .ignoresSafeArea()
                    .padding(.leading, compact ? 66 : 95)
                    .contentShape(Rectangle())
                    .onTapGesture { withAnimation(.easeInOut(duration: 0.2)) { showQueue = false } }
                    .transition(.opacity)

                VStack(spacing: 0) {
                    Spacer().frame(height: topBarHeight + 1)
                    QueuePanel(onClose: {
                        withAnimation(.easeInOut(duration: 0.2)) { showQueue = false }
                    })
                    .frame(width: compact ? 300 : 296)
                    .frame(maxHeight: .infinity)
                }
                .transition(.move(edge: .trailing))
                .shadow(color: .black.opacity(0.5), radius: 14, x: -6, y: 0)
            }

            if let song = store.current, store.isFullscreenPlaying {
                Group {
                    PlayerFullScreenView(song: song,
                                         player: store.player.player,
                                         promptEnabled: store.promptEnabled,
                                         promptSeconds: store.promptSeconds,
                                         nextTitle: store.nextSong?.title) {
                        store.isFullscreenPlaying = false
                        resetIdle()
                    }
                    .transition(.opacity)
                }
                .animation(.easeInOut(duration: 0.25), value: store.isFullscreenPlaying)
            }
        }
        .onPreferenceChange(TopBarHeightKey.self) { h in
            if h > 0, abs(h - topBarHeight) > 0.5 { topBarHeight = h }
        }
        .onPreferenceChange(PageFrameKey.self) { r in
            if abs(r.minY - pageOriginY) > 0.5 { pageOriginY = r.minY }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !store.isFullscreenPlaying {
                PlayerBar(player: store.player, showQueue: $showQueue, panel: $barPanel, compact: compact)
            }
        }
        // 底栏下面那条 home 指示条的空白也铺成底栏的颜色，不然看着像一条黑边
        .overlay(alignment: .bottom) {
            if !store.isFullscreenPlaying {
                Rectangle()
                    .fill(KTV.panel.opacity(0.98))
                    .frame(height: 80)
                    .offset(y: 80)
                    .allowsHitTesting(false)
            }
        }
        .onPreferenceChange(BarHeightKey.self) { h in
            if h > 0, abs(h - barHeight) > 0.5 { barHeight = h }
        }
        // 底栏的小面板画在整屏这一层：遮罩铺满全屏，点哪儿都能收回
        .overlay {
            if barPanel != .none, !store.isFullscreenPlaying {
                BarPanelLayer(player: store.player,
                              compact: compact,
                              panel: barPanel,
                              bottomInset: barHeight + 8,
                              onClose: {
                                  withAnimation(.easeInOut(duration: 0.15)) { barPanel = .none }
                              })
                    .environmentObject(store)
            }
        }
        .overlay(alignment: .bottom) {
            if !toast.isEmpty, !store.isFullscreenPlaying {
                Text(toast)
                    .font(.system(size: 13, weight: .medium))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(KTV.cardHi.opacity(0.96))
                    .foregroundColor(.white)
                    .cornerRadius(9)
                    .padding(.bottom, 120)
                    .transition(.opacity)
            }
        }
        .simultaneousGesture(TapGesture().onEnded { resetIdle() })
        .onChange(of: searchText) { _ in resetIdle() }
        .onChange(of: store.status) { newValue in
            guard !showQueue, !newValue.isEmpty else { return }
            withAnimation(.easeInOut(duration: 0.2)) { toast = newValue }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.4) {
                if toast == newValue {
                    withAnimation(.easeInOut(duration: 0.2)) { toast = "" }
                }
            }
        }
        .onChange(of: showQueue) { opening in
            idleCount = 0
            if opening { toast = "" }
        }
        .onReceive(ticker) { _ in tick() }
        .fullScreenCover(isPresented: $showSettings) {
            SettingsView()
                .environmentObject(store)
                .preferredColorScheme(.dark)
        }
        // 以前这里有一层 fullScreenCover 的独立搜索画面，是为了躲“键盘把底页顶走”。
        // 键盘避让已经从宿主控制器那一层关掉了，整页不再跟着键盘重排，这一层就多余了，撤掉。
        // 页面按“量一次就固定”的安全区排版：键盘弹出时不再跟随任何系统安全区变化，
        // 整页原地不动，键盘只是浮在上面
        .padding(.leading, fixedLeft)
        .padding(.trailing, fixedRight)
        .padding(.top, fixedTop)
        .padding(.bottom, fixedBottom)
        .background(KTVBackdrop())
        // 尺寸写死成整屏；外面再套一层“铺满”的容器并把安全区忽略掉，
        // 让这层容器的左上角就是屏幕左上角，页面按左上角对齐进去 —— 不多出、不偏位
        .frame(width: pageSize.width, height: pageSize.height, alignment: .topLeading)
        // 诊断：量页面在窗口坐标里的真实位置，用来判断画面有没有真的被挪
        .background(
            GeometryReader { geo in
                Color.clear.preference(key: PageFrameKey.self, value: geo.frame(in: .global))
            }
        )
        // 状态栏那条和左边那条（横屏时的灵动岛/圆角）铺成侧栏的颜色，不留一条别人的底色
        .overlay(alignment: .top) {
            Rectangle().fill(KTV.panel).frame(height: fixedTop).allowsHitTesting(false)
        }
        .overlay(alignment: .leading) {
            Rectangle().fill(KTV.panel).frame(width: fixedLeft).allowsHitTesting(false)
        }
        // 绝对锚定左上角：用 GeometryReader 的坐标原点把整页钉死在容器左上。
        // 某些系统版本（16.4 以下没有 safeAreaRegions 开关）键盘会把可用区压矮，
        // SwiftUI 对“固定尺寸内容 + 展开边界”会推断成居中，整页就被往上抬半屏；
        // GeometryReader 的原点永远在左上，绕开这个推断，页面只可能被键盘盖住、不会挪。
        .modifier(PinTopLeft())
        .onAppear {
            refreshInsets()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { refreshInsets() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { refreshInsets() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.orientationDidChangeNotification)) { _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { refreshInsets() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { note in
            guard let end = (note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue else { return }
            keyboardHeight = max(0, UIScreen.main.bounds.height - end.minY)
            if KTVDiag.on {
                KTVLog.add(String(format: "DIAG page kb=%.0f y=%.1f size=(%.0f,%.0f) pad=(%.0f,%.0f,%.0f,%.0f)",
                                  keyboardHeight, pageOriginY, pageSize.width, pageSize.height,
                                  fixedTop, fixedBottom, fixedLeft, fixedRight))
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            keyboardHeight = 0
        }
    }

    // MARK: - 内容区

    @ViewBuilder private var content: some View {
        ZStack(alignment: .topLeading) {
            // 五个页签建过一次就一直留着：来回切只是换谁在前，不销毁、不重建，
            // 数据和滚动位置都保持原样；要取新数据只认「下拉刷新」
            ForEach(Tab.allCases, id: \.self) { t in
                if visitedTabs.contains(t) {
                    page(t)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        // 当前页签永远露着；结果页叠在它上面。这样任何状态下都不会出现“整屏空白”或
                        // “结果页盖着别的页签不走”的情况
                        .opacity(t == tab ? 1 : 0)
                        // 换页签时新页轻轻上浮到位
                        .offset(y: t == tab ? 0 : 8)
                        .animation(.easeInOut(duration: 0.24), value: tab)
                        .allowsHitTesting(t == tab)
                        .zIndex(t == tab ? 1 : 0)
                }
            }

            if showingResults, !resultKeyword.isEmpty {
                // 结果页数据按关键词常驻：当天再点同一个歌单/歌手/搜索词，直接用上次那份，不再发请求
                // .id(关键词)：换一份内容就换一个视图实例，绝不会拿上一份的旧数据继续显示
                Group {
                    FeedResultView(feed: FeedRegistry.shared.model("search:" + resultKeyword),
                                   onBack: { showingResults = false },
                                   onPick: pick)
                        .id(resultKeyword)
                        .environmentObject(store)
                        .transition(.move(edge: .trailing))
                }
                .animation(.easeInOut(duration: 0.28), value: showingResults)
                .zIndex(2)
            }
        }
    }

    @ViewBuilder private func page(_ t: Tab) -> some View {
        switch t {
        case .recommend:
            RecommendView(onRun: runFromTab, onPick: pick)
        case .singer:
            SingerView(onRun: runFromTab)
        case .category:
            CategoryView(onPick: pick)
        case .playlist:
            PlaylistView(onRun: runFromTab)
        case .mine:
            MineView(onPick: pick)
        }
    }

    private func runFromTab(_ keyword: String) {
        searchText = keyword
        openResults(keyword)
    }

    /// 打开结果页：同一个关键词当天已经取过就直接用那份，不联网；要新的只认下拉刷新
    private func openResults(_ keyword: String, type: Int? = nil) {
        let base = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !base.isEmpty else { return }
        let m = FeedRegistry.shared.model("search:" + base)
        if let type = type {
            m.run(base, type: type)
        } else if !m.hasRun {
            m.run(base, type: store.defaultSourceType)
        }
        resultKeyword = base
        showingResults = true
    }

    /// 顶栏回车：搜当前关键词，结果直接换掉主画面
    private func submit() {
        let kw = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !kw.isEmpty else { return }
        openResults(kw)
    }

    /// 顶栏切「伴奏/原唱/不限」：已经在看结果就按新类型重搜一次
    private func selectType(_ i: Int) {
        guard store.defaultSourceType != i else { return }
        store.defaultSourceType = i
        guard showingResults, !resultKeyword.isEmpty else { return }
        openResults(resultKeyword, type: i)
    }

    private func pick(_ song: Song) {
        store.enqueue(song)
    }

    // MARK: - 闲置计时

    private func tick() {
        // 看着已点列表也算“在操作”，不能把人家的列表突然换成全屏
        guard store.current != nil, !store.isFullscreenPlaying, !showQueue else { return }
        guard store.autoFullscreenSeconds > 0 else { return }
        idleCount += 1
        if idleCount >= store.autoFullscreenSeconds {
            idleCount = 0
            withAnimation(.easeInOut(duration: 0.25)) {
                showQueue = false
                store.isFullscreenPlaying = true
            }
        }
    }

    private func resetIdle() {
        idleCount = 0
    }
}

// MARK: - 左侧导航

private struct TopBarHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 61
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

private struct PageFrameKey: PreferenceKey {
    static var defaultValue: CGRect = .zero
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        value = nextValue()
    }
}

private struct SideNav: View {
    @Environment(\.verticalSizeClass) private var vSize
    /// iPhone 横屏时高度只有 390 左右，侧栏要缩一缩，不然上下都会被切掉
    private var tight: Bool { vSize == .compact }

    @Binding var tab: Tab
    let compact: Bool
    var onSettings: () -> Void
    /// 去 2 号楼（听歌）：这是板块顶部的换楼入口
    var onGotoListen: () -> Void
    var onClearQueue: () -> Void
    var onSelect: (Tab) -> Void

    var body: some View {
        Group {
            if compact {
                Group {
                    if tight {
                        ScrollView(.vertical, showsIndicators: false) {
                            compactNav
                        }
                    } else {
                        compactNav
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    // 图标和名字这一块在侧栏里居中
                    VStack(spacing: 8) {
                        Circle()
                            .fill(KTV.cardHi)
                            .frame(width: 42, height: 42)
                            .overlay(
                                Image(systemName: "music.mic")
                                    .font(.system(size: 18))
                                    .foregroundColor(KTV.dim)
                            )
                        Text("随心K")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundColor(.white)
                        Text("KTV 点歌台")
                            .font(.system(size: 10))
                            .foregroundColor(KTV.dim)
                        Text("帆哥出品")
                            .font(.system(size: 9))
                            .foregroundColor(.white.opacity(0.3))
                        settingsButton(width: 66, height: 24)
                            .padding(.top, 2)
                        listenSwitchButton(width: 66, height: 24)
                            .padding(.top, 4)
                    }
                    .frame(maxWidth: .infinity)
                    .multilineTextAlignment(.center)
                    .padding(.top, 20)
                    .padding(.horizontal, 10)

                    VStack(spacing: 6) {
                        ForEach(Tab.allCases, id: \.self) { item in
                            Button {
                                onSelect(item)
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: item.icon)
                                        .font(.system(size: 13))
                                        .frame(width: 18)
                                    Text(item.rawValue)
                                        .font(.system(size: 13, weight: tab == item ? .semibold : .regular))
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.8)
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 10)
                                .background(
                                    Group {
                                        if tab == item {
                                            RoundedRectangle(cornerRadius: 9).fill(KTV.accent)
                                        } else {
                                            Color.clear
                                        }
                                    }
                                )
                                .foregroundColor(tab == item ? .white : .white.opacity(0.7))
                            }
                            .buttonStyle(KTVTapStyle())
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.top, 18)
                    .animation(.easeInOut(duration: 0.22), value: tab)

                    Spacer()

                    Text("歌源：B 站")
                        .font(.system(size: 9))
                        .foregroundColor(.white.opacity(0.25))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .padding(.horizontal, 8)
                        .padding(.bottom, 14)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        // 侧栏也一直铺到屏幕最上沿，和顶栏连成一条
        .background(KTV.panel.ignoresSafeArea(edges: .top))
    }

    // iPhone 横屏：矮一半，保证五个页签都在屏幕里
    private var compactNav: some View {
        VStack(spacing: tight ? 4 : 10) {
            Circle()
                .fill(KTV.cardHi)
                .frame(width: tight ? 26 : 34, height: tight ? 26 : 34)
                .overlay(
                    Image(systemName: "music.mic")
                        .font(.system(size: tight ? 12 : 15))
                        .foregroundColor(KTV.dim)
                )
            // 手机上也要有名字，和 iPad 上保持一致
            VStack(spacing: tight ? 1 : 2) {
                Text("随心K")
                    .font(.system(size: tight ? 9 : 12, weight: .bold))
                    .foregroundColor(.white)
                    .lineLimit(1)
                Text("KTV 点歌台")
                    .font(.system(size: tight ? 7 : 9))
                    .foregroundColor(KTV.dim)
                    .lineLimit(1)
                Text("帆哥出品")
                    .font(.system(size: tight ? 6 : 8))
                    .foregroundColor(.white.opacity(0.3))
                    .lineLimit(1)
            }
            settingsButton(width: 42, height: tight ? 36 : 46)
            listenSwitchButton(width: 42, height: tight ? 36 : 46)

            VStack(spacing: tight ? 4 : 6) {
                ForEach(Tab.allCases, id: \.self) { item in
                    Button {
                        onSelect(item)
                    } label: {
                        VStack(spacing: 2) {
                            Image(systemName: item.icon)
                                .font(.system(size: tight ? 13 : 15))
                            Text(item.rawValue)
                                .font(.system(size: tight ? 8 : 9))
                                .lineLimit(1)
                        }
                        .frame(width: 42, height: tight ? 36 : 46)
                        .background(
                            Group {
                                if tab == item {
                                    RoundedRectangle(cornerRadius: 9).fill(KTV.accent)
                                } else {
                                    RoundedRectangle(cornerRadius: 9).fill(Color.white.opacity(0.06))
                                }
                            }
                        )
                        .foregroundColor(tab == item ? .white : .white.opacity(0.65))
                    }
                    .buttonStyle(KTVTapStyle())
                }
            }
            .padding(.top, tight ? 4 : 6)

            if !tight { Spacer() }
        }
        .padding(.top, tight ? 6 : 16)
        .frame(maxWidth: .infinity)
        .animation(.easeInOut(duration: 0.22), value: tab)
    }

    private func settingsButton(width: CGFloat, height: CGFloat) -> some View {
        Button {
            onSettings()
        } label: {
            Group {
                if height < 30 {
                    // 宽侧栏：齿轮 + 「设置」横排
                    HStack(spacing: 6) {
                        Image(systemName: "gearshape.fill")
                            .font(.system(size: 11))
                        Text("设置")
                            .font(.system(size: 11, weight: .semibold))
                            .lineLimit(1)
                    }
                } else {
                    // 窄侧栏：齿轮在上，文字在下，和其它页签同款
                    VStack(spacing: 2) {
                        Image(systemName: "gearshape.fill")
                            .font(.system(size: 15))
                        Text("设置")
                            .font(.system(size: 9))
                            .lineLimit(1)
                    }
                }
            }
            .frame(width: width, height: height)
            .background(RoundedRectangle(cornerRadius: 9).fill(Color.white.opacity(0.06)))
            .foregroundColor(.white.opacity(0.65))
        }
        .buttonStyle(KTVTapStyle())
    }

    /// 换楼入口：从 1 号楼（K歌）去 2 号楼（听歌）
    private func listenSwitchButton(width: CGFloat, height: CGFloat) -> some View {
        Button {
            onGotoListen()
        } label: {
            Group {
                if height < 30 {
                    HStack(spacing: 6) {
                        Image(systemName: "headphones")
                            .font(.system(size: 11))
                        Text("去听歌")
                            .font(.system(size: 11, weight: .semibold))
                            .lineLimit(1)
                    }
                } else {
                    VStack(spacing: 2) {
                        Image(systemName: "headphones")
                            .font(.system(size: 15))
                        Text("去听歌")
                            .font(.system(size: 9))
                            .lineLimit(1)
                    }
                }
            }
            .frame(width: width, height: height)
            .background(RoundedRectangle(cornerRadius: 9).fill(Color.white.opacity(0.06)))
            .foregroundColor(.white.opacity(0.65))
        }
        .buttonStyle(KTVTapStyle())
    }
}

// MARK: - 顶部搜索条

private struct TopBar: View {
    @Binding var searchText: String
    @Binding var sourceType: Int
    let compact: Bool
    var onSubmit: () -> Void
    var onSettings: () -> Void

    @FocusState private var focused: Bool
    private let types = ["伴奏", "原唱", "不限"]

    var body: some View {
        HStack(spacing: compact ? 8 : 12) {
            // 顶栏本身就是输入框：点一下光标进来、键盘弹起来，整页不再跟着键盘重排
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: compact ? 13 : 14))
                    .foregroundColor(KTV.dim)
                TextField("搜索歌曲、歌星", text: $searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: compact ? 14 : 15))
                    .foregroundColor(.white)
                    .submitLabel(.search)
                    .focused($focused)
                    .onSubmit { onSubmit() }
                    .layoutPriority(1)
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 13))
                            .foregroundColor(.white.opacity(0.3))
                    }
                    .buttonStyle(KTVTapStyle())
                }
            }
            .padding(.horizontal, compact ? 9 : 12)
            .padding(.vertical, compact ? 7 : 9)
            .background(KTV.card)
            .cornerRadius(9)
            .contentShape(Rectangle())
            .onTapGesture { focused = true }

            HStack(spacing: 1) {
                ForEach(0..<types.count, id: \.self) { i in
                    Button {
                        guard sourceType != i else { return }
                        sourceType = i
                    } label: {
                        Text(types[i])
                            .font(.system(size: compact ? 11 : 12, weight: sourceType == i ? .semibold : .regular))
                            .padding(.horizontal, compact ? 7 : 11)
                            .padding(.vertical, compact ? 6 : 7)
                            .background(sourceType == i ? Color.white.opacity(0.14) : Color.clear)
                            .foregroundColor(sourceType == i ? .white : KTV.dim)
                            .cornerRadius(7)
                    }
                    .buttonStyle(KTVTapStyle())
                }
            }
            .padding(2)
            .background(KTV.card.opacity(0.7))
            .cornerRadius(9)
            .fixedSize()

            if !compact {
                Button(action: onSubmit) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 15, weight: .semibold))
                        .frame(width: 40, height: 36)
                        .background(KTV.accent)
                        .foregroundColor(.white)
                        .cornerRadius(9)
                }
                .buttonStyle(KTVTapStyle())

                Button(action: onSettings) {
                    Image(systemName: "gearshape")
                        .font(.system(size: 16))
                        .frame(width: 34, height: 34)
                        .foregroundColor(.white.opacity(0.7))
                }
                .buttonStyle(KTVTapStyle())
            }
        }
        .padding(.horizontal, compact ? 10 : 16)
        .padding(.vertical, compact ? 8 : 12)
        // 顶栏一直铺到屏幕最上沿（灵动岛那条），不露出一条底色
        .background(KTV.panel.ignoresSafeArea(edges: .top))
    }
}

// MARK: - 右侧已点列表

private struct QueuePanel: View {
    @EnvironmentObject var store: QueueStore
    var onClose: () -> Void
    @State private var menuSong: Song?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("已点")
                    .font(.system(size: 16, weight: .semibold))
                Text("\(store.queue.count) 首")
                    .font(.system(size: 11))
                    .foregroundColor(KTV.dim)
                Spacer()
                Button("清空") { store.clearPending() }
                    .font(.system(size: 12))
                    .foregroundColor(.white.opacity(0.5))
                    .buttonStyle(KTVTapStyle())
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(.white.opacity(0.5))
                }
                .buttonStyle(KTVTapStyle())
            }
            .padding(.top, 14)

            if store.queue.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "text.badge.plus")
                        .font(.system(size: 26))
                        .foregroundColor(.white.opacity(0.18))
                    Text("还没点歌")
                        .font(.system(size: 12))
                        .foregroundColor(.white.opacity(0.35))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(spacing: 6) {
                        // 已点是本机队列：下拉只重读一遍，不发请求
                        PullRefreshAnchor(isBusy: { false }, failed: { false }, onRefresh: { })
                        ForEach(Array(store.queue.enumerated()), id: \.element.id) { idx, song in
                            QueueRow(index: idx, song: song, isCurrent: idx == store.currentIndex) { tapped in
                                menuSong = tapped
                            }
                        }
                    }
                    .padding(.bottom, 8)
                }
                .pullRefreshBadge()
                .confirmationDialog("", isPresented: Binding(
                    get: { menuSong != nil },
                    set: { if !$0 { menuSong = nil } }
                ), titleVisibility: .hidden) {
                    if let s = menuSong {
                        Button("播放") { store.play(s); menuSong = nil }
                        if s.id != store.current?.id {
                            Button("下一首播放") { store.moveToNext(s); menuSong = nil }
                            Button("删除", role: .destructive) { store.remove(s); menuSong = nil }
                        }
                    }
                    Button("取消", role: .cancel) { menuSong = nil }
                }
            }

            if !store.status.isEmpty {
                Text(store.status)
                    .font(.system(size: 11))
                    .foregroundColor(Color(red: 1.0, green: 0.65, blue: 0.35))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 6)
            }
        }
        .padding(.horizontal, 12)
        .frame(maxHeight: .infinity)
        .background(KTV.panel)
    }
}

private struct QueueRow: View {
    @EnvironmentObject var store: QueueStore
    let index: Int
    let song: Song
    let isCurrent: Bool
    var onLongPress: (Song) -> Void

    var body: some View {
        HStack(spacing: 8) {
            Text(isCurrent ? "唱" : "\(index + 1)")
                .font(.system(size: 11, weight: .bold))
                .foregroundColor(isCurrent ? .white : .white.opacity(0.5))
                .frame(width: 24, height: 24)
                .background(
                    Group {
                        if isCurrent {
                            RoundedRectangle(cornerRadius: 12).fill(KTV.accent)
                        } else {
                            RoundedRectangle(cornerRadius: 12).fill(KTV.cardHi)
                        }
                    }
                )

            VStack(alignment: .leading, spacing: 2) {
                Text(song.title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(.white)
                    .lineLimit(2)
                Text(song.author)
                    .font(.system(size: 10))
                    .foregroundColor(KTV.dim)
                    .lineLimit(1)
            }

            Spacer(minLength: 2)

            if !isCurrent {
                Button { store.moveToNext(song) } label: {
                    Image(systemName: "arrow.up.to.line")
                        .font(.system(size: 13))
                        .foregroundColor(.white.opacity(0.32))
                }
                .buttonStyle(KTVTapStyle())

                Button { store.remove(song) } label: {
                    Image(systemName: "minus.circle")
                        .font(.system(size: 13))
                        .foregroundColor(.white.opacity(0.32))
                }
                .buttonStyle(KTVTapStyle())
            }
        }
        .padding(.vertical, 7)
        .padding(.horizontal, 9)
        .contentShape(Rectangle())
        .background(RoundedRectangle(cornerRadius: 8)
            .fill(isCurrent ? Color.white.opacity(0.09) : Color.white.opacity(0.04)))
        // 双击这一行就直接切到这首开唱（用 simultaneousGesture，免得压住行尾的顶歌/删除按钮；
        // 单击仍然不做任何事，长按还是弹操作菜单）
        .simultaneousGesture(
            TapGesture(count: 2).onEnded { store.play(song) }
        )
        // 长按弹操作菜单（不用系统 contextMenu，免得整行被放大留残影）
        .onLongPressGesture(minimumDuration: 0.45) { onLongPress(song) }
    }
}

// MARK: - 底部控制条

private enum BarPanel: Equatable { case none, vocalMode, tuning }

private struct PlayerBar: View {
    @EnvironmentObject var store: QueueStore
    @EnvironmentObject var lib: LibraryStore
    @ObservedObject var player: PlayerController
    @Binding var showQueue: Bool
    @Binding var panel: BarPanel
    let compact: Bool

    @State private var dragging = false
    @State private var dragValue: Double = 0

    var body: some View {
        VStack(spacing: compact ? 4 : 6) {
            if let song = store.current {
                HStack(spacing: 10) {
                    Slider(value: Binding(
                        get: { dragging ? dragValue : player.progress },
                        set: { if dragging { dragValue = $0 } }
                    ), in: 0...(max(player.duration, 1))) { editing in
                        dragging = editing
                        if !editing { player.seek(to: dragValue) }
                    }
                    .tint(Color(red: 1.0, green: 0.6, blue: 0.3))

                    Text("\(timeText(dragging ? dragValue : player.progress)) / \(timeText(player.duration))")
                        .font(.system(size: compact ? 9 : 10, design: .monospaced))
                        .foregroundColor(KTV.dim)
                        .lineLimit(1)
                        .frame(width: compact ? 90 : 82, alignment: .trailing)
                }
                .padding(.horizontal, compact ? 12 : 16)

                if compact {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            songBlock(song)
                            controls(song)
                        }
                        .padding(.leading, 10)
                        .padding(.trailing, 12)
                    }
                } else {
                    HStack(spacing: 8) {
                        songBlock(song)
                        // 键多了，窄一点的 iPad（810pt）放不下，给它一条横向滚动的余地
                        ScrollView(.horizontal, showsIndicators: false) {
                            controls(song)
                        }
                        .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    .padding(.horizontal, 16)
                }
            } else {
                HStack(spacing: 8) {
                    Image(systemName: "music.mic")
                        .font(.system(size: 15))
                        .foregroundColor(.white.opacity(0.3))
                    Text("点一首歌开始唱")
                        .font(.system(size: 13))
                        .foregroundColor(.white.opacity(0.4))
                    Spacer()
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) { showQueue.toggle() }
                    } label: {
                        Text("已点 \(store.queue.count)")
                            .font(.system(size: 12))
                            .foregroundColor(.white.opacity(0.6))
                    }
                    .buttonStyle(KTVTapStyle())
                }
                .padding(.horizontal, compact ? 12 : 16)
                .padding(.vertical, compact ? 8 : 14)
            }
        }
        .padding(.vertical, compact ? 6 : 8)
        .background(KTV.panel.opacity(0.98).ignoresSafeArea(edges: .bottom))
        .background(
            GeometryReader { geo in
                Color.clear.preference(key: BarHeightKey.self, value: geo.size.height)
            }
        )
    }

    private func songBlock(_ song: Song) -> some View {
        HStack(spacing: 8) {
            ZStack(alignment: .bottomTrailing) {
                // 切歌时封面交叉淡入淡出，不硬切
                ZStack {
                    CoverImage(urlString: song.cover)
                        .id(song.bvid)
                        .transition(.opacity)
                }
                .animation(.easeInOut(duration: 0.30), value: song.bvid)
                .frame(width: compact ? 46 : 84, height: compact ? 32 : 48)
                .clipped()
                .cornerRadius(6)
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: compact ? 7 : 8, weight: .bold))
                    .foregroundColor(.white.opacity(0.9))
                    .padding(3)
                    .background(Color.black.opacity(0.55))
                    .cornerRadius(3)
                    .padding(3)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(song.title)
                    .font(.system(size: compact ? 12 : 13, weight: .semibold))
                    .foregroundColor(.white)
                    .lineLimit(1)
                Text(subtitleText(song))
                    .font(.system(size: 10))
                    .foregroundColor(KTV.dim)
                    .lineLimit(1)
            }
            .frame(width: compact ? 86 : 132, alignment: .leading)
        }
        // 点正在放的这首歌 = 进全屏，和右下角“全屏”键一个效果
        .contentShape(Rectangle())
        .onTapGesture {
            withAnimation(.easeInOut(duration: 0.25)) {
                showQueue = false
                store.isFullscreenPlaying = true
            }
        }
    }

    private func subtitleText(_ song: Song) -> String {
        guard store.semitones != 0 else { return song.author }
        let sign = store.semitones > 0 ? "+\(store.semitones)" : "\(store.semitones)"
        return "\(song.author)  调 \(sign)"
    }

    private func vocalTitle(_ song: Song) -> String {
        if player.vocalCut || player.sepMode { return "还原人声" }
        let kind = song.kind ?? (Song.looksLikeAccompaniment(song.title) ? 0 : 1)
        return kind == 0 ? "切原唱" : "切伴奏"
    }

    private func controls(_ song: Song) -> some View {
        HStack(spacing: compact ? 5 : 6) {
            barButton(player.isPlaying ? "暂停" : "继续",
                      icon: player.isPlaying ? "pause.fill" : "play.fill") {
                store.togglePlay()
            }
            barButton("重唱", icon: "arrow.counterclockwise") { store.restart() }
            barButton("切歌", icon: "forward.end.fill") { store.playNext() }
            barButton(vocalTitle(song), icon: "music.note.list") { onVocalTap(song) }
            barButton(player.isMuted ? "取消静音" : "静音",
                      icon: player.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill") {
                store.toggleMute()
            }
            barButton("调音", icon: "slider.horizontal.3") {
                openPanel(panel == .tuning ? .none : .tuning)
            }
            barButton(lib.isFavorite(song) ? "已收藏" : "收藏",
                      icon: lib.isFavorite(song) ? "heart.fill" : "heart") {
                lib.toggleFavorite(song)
            }
            barButton("已点 \(store.queue.count)", icon: "list.bullet") {
                withAnimation(.easeInOut(duration: 0.2)) { showQueue.toggle() }
            }
            barButton("全屏", icon: "arrow.up.left.and.arrow.down.right") {
                withAnimation(.easeInOut(duration: 0.25)) {
                    showQueue = false
                    store.isFullscreenPlaying = true
                }
            }
        }
    }

    private func barButton(_ title: String, icon: String, width: CGFloat? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: compact ? 14 : 16, weight: .medium))
                Text(title)
                    .font(.system(size: compact ? 9 : 10))
                    .lineLimit(1)
            }
            .foregroundColor(.white.opacity(0.85))
            .frame(width: width ?? (compact ? 40 : 44), height: compact ? 46 : 50)
            .background(KTV.card.opacity(0.55))
            .cornerRadius(8)
        }
        .buttonStyle(KTVTapStyle())
    }

    /// 底栏上浮出来的小面板
    private func openPanel(_ p: BarPanel) {
        withAnimation(.easeInOut(duration: 0.15)) { panel = p }
    }

    private func closePanel() { openPanel(.none) }

    /// 点“切伴奏”：已经在伴奏里就直接还原；本身是伴奏版就换源找原唱；其余先让人选方式
    private func onVocalTap(_ song: Song) {
        if player.sepMode || player.vocalCut {
            store.switchVocal()
            return
        }
        let kind = song.kind ?? (Song.looksLikeAccompaniment(song.title) ? 0 : 1)
        if kind == 0 {
            store.switchVocal()
            return
        }
        openPanel(.vocalMode)
    }

    private func timeText(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "00:00" }
        let s = Int(seconds)
        return String(format: "%02d:%02d", s / 60, s % 60)
    }
}

// MARK: - 底栏小面板层

private struct BarHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 96
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

/// 底栏的小面板单独放在整屏这一层：遮罩铺满全屏，点哪儿都能收回
private struct BarPanelLayer: View {
    @EnvironmentObject var store: QueueStore
    @ObservedObject var player: PlayerController
    let compact: Bool
    let panel: BarPanel
    let bottomInset: CGFloat
    var onClose: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.5)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { onClose() }

            VStack {
                Spacer(minLength: 0)
                switch panel {
                case .vocalMode: vocalPanel()
                case .tuning: tuningPanel()
                case .none: EmptyView()
                }
            }
            .padding(.bottom, bottomInset)
            .padding(.horizontal, 16)
        }
        .transition(.opacity)
    }

    private func panelCard<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(.white)
            content()
            Button { onClose() } label: {
                Text("取消")
                    .font(.system(size: 12))
                    .foregroundColor(KTV.dim)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(KTVTapStyle())
            .padding(.top, 1)
        }
        .padding(14)
        .frame(width: compact ? 300 : 360)
        .background(RoundedRectangle(cornerRadius: 12).fill(KTV.card))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.white.opacity(0.08)))
    }

    private func vocalPanel() -> some View {
        panelCard("用哪种方式切伴奏") {
            methodRow("人声消除", detail: "左右声道消音，秒切；残留人声会多一点", on: !store.trueSeparation) {
                store.trueSeparation = false
                store.switchVocal(method: .cut)
                onClose()
            }
            methodRow("人声分离", detail: "本机模型真分离，最干净；第一次要算一会儿", on: store.trueSeparation) {
                store.trueSeparation = true
                store.switchVocal(method: .separate)
                onClose()
            }
        }
    }

    private func methodRow(_ title: String, detail: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(.white)
                    Text(detail)
                        .font(.system(size: 10))
                        .foregroundColor(KTV.dim)
                        .lineLimit(2)
                }
                Spacer(minLength: 4)
                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 13))
                    .foregroundColor(on ? Color(red: 1.0, green: 0.6, blue: 0.3) : .white.opacity(0.22))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 9).fill(Color.white.opacity(0.05)))
        }
        .buttonStyle(KTVTapStyle())
    }

    private func tuningPanel() -> some View {
        panelCard("调音") {
            // 音量：滑块
            HStack(spacing: 8) {
                Text("音量")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.white)
                Slider(value: Binding(get: { player.volume }, set: { player.setVolume($0) }), in: 0...1)
                    .tint(Color(red: 1.0, green: 0.6, blue: 0.3))
                Text("\(Int((player.volume * 100).rounded()))%")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(KTV.dim)
                    .frame(width: 40, alignment: .trailing)
            }
            Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1)
            // 音调：加减
            HStack(spacing: 10) {
                Text("音调")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.white)
                Spacer(minLength: 4)
                stepButton("－") { store.transpose(-1) }
                Text(semitoneText)
                    .font(.system(size: 13, weight: .semibold, design: .monospaced))
                    .foregroundColor(.white)
                    .frame(width: 44)
                stepButton("＋") { store.transpose(1) }
            }
        }
    }

    private var semitoneText: String {
        if store.semitones == 0 { return "原调" }
        return store.semitones > 0 ? "升 \(store.semitones)" : "降 \(-store.semitones)"
    }

    private func stepButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(.white)
                .frame(width: 40, height: 30)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.08)))
        }
        .buttonStyle(KTVTapStyle())
    }
}

/// 把内容钉在容器左上角，且不吃任何安全区。
///
/// 为什么不用 `.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading).ignoresSafeArea()`：
/// 固定尺寸的内容放进“展开边界”的容器时，SwiftUI 会推断对齐；键盘一来可用区被压矮，
/// 推断出来的位置就成了垂直居中，整页被抬上去半屏（iPad / iOS 15 上实测抬了 193pt，正好是 (768-381.6)/2）。
/// GeometryReader 的原点永远在容器左上角，内容只可能超出底边，不可能被抬上去。
struct PinTopLeft: ViewModifier {
    func body(content: Content) -> some View {
        GeometryReader { _ in
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .ignoresSafeArea()
    }
}
