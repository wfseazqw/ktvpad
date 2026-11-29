import SwiftUI
import UIKit

// MARK: - 配色

enum KTV {
    static let bg = Color(red: 0.055, green: 0.062, blue: 0.092)
    static let panel = Color(red: 0.085, green: 0.094, blue: 0.13)
    static let card = Color(red: 0.125, green: 0.135, blue: 0.18)
    static let cardHi = Color(red: 0.17, green: 0.18, blue: 0.235)
    static let dim = Color.white.opacity(0.45)
    // 橙红：K 歌（动）
    static let accent = LinearGradient(
        colors: [Color(red: 1.0, green: 0.58, blue: 0.24), Color(red: 0.95, green: 0.30, blue: 0.50)],
        startPoint: .leading, endPoint: .trailing)
    static let accentFlat = Color(red: 0.98, green: 0.45, blue: 0.35)
    // 香槟金：听歌（静）
    static let goldFlat = Color(red: 0.85, green: 0.71, blue: 0.47)
    static let gold = LinearGradient(
        colors: [Color(red: 0.94, green: 0.82, blue: 0.58), Color(red: 0.74, green: 0.58, blue: 0.34)],
        startPoint: .leading, endPoint: .trailing)

    // 尺寸 / 间距 / 字号 token：新代码一律从这里取，别再写死数字
    static let rS: CGFloat = 12
    static let rM: CGFloat = 16
    static let rL: CGFloat = 22
    static let gapS: CGFloat = 8
    static let gapM: CGFloat = 12
    static let gapL: CGFloat = 16
    static let fsBody: CGFloat = 12
    static let fsAux: CGFloat = 11
}

/// 统一的按压反馈：按下缩一点、暗一点，抬手用弹簧弹回
struct KTVTapStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .opacity(configuration.isPressed ? 0.80 : 1)
            .animation(configuration.isPressed
                       ? .easeOut(duration: 0.12)
                       : .spring(response: 0.32, dampingFraction: 0.62),
                       value: configuration.isPressed)
    }
}

/// 列表行第一次出现时淡入并轻微上移；只给前 12 行错开，后面的直接显示，长列表不掉帧
struct KTVRowIn: ViewModifier {
    let index: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var on = false

    private var delay: Double { min(Double(max(0, index)), 11) * 0.03 }

    func body(content: Content) -> some View {
        content
            .opacity(reduceMotion || on ? 1 : 0)
            .offset(y: reduceMotion || on ? 0 : 10)
            .onAppear {
                guard !on else { return }
                guard !reduceMotion else { on = true; return }
                withAnimation(.easeOut(duration: 0.26).delay(delay)) { on = true }
            }
    }
}

extension View {
    func ktvRowIn(_ index: Int) -> some View { modifier(KTVRowIn(index: index)) }
}

/// 屏幕左边缘往右滑 = 回上一页
struct KTVEdgeBack: ViewModifier {
    let action: () -> Void

    func body(content: Content) -> some View {
        content.overlay(alignment: .leading) {
            HStack(spacing: 0) {
                Rectangle()
                    .fill(Color.white.opacity(0.001))
                    .frame(width: 18)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 18)
                            .onEnded { v in
                                if v.translation.width > 70, abs(v.translation.height) < 110 {
                                    action()
                                }
                            }
                    )
                Spacer(minLength: 0)
            }
        }
    }
}

extension View {
    func ktvEdgeBack(_ action: @escaping () -> Void) -> some View {
        modifier(KTVEdgeBack(action: action))
    }
}

/// 页面底色：纯色大块容易发闷，叠一层极淡的径向光
struct KTVBackdrop: View {
    var body: some View {
        ZStack {
            KTV.bg
            RadialGradient(colors: [Color.white.opacity(0.045), Color.clear],
                           center: .init(x: 0.5, y: 0.32), startRadius: 0, endRadius: 720)
        }
        .ignoresSafeArea()
    }
}

/// 斜切的标签块（歌星页顶部那排）
struct SlantShape: Shape {
    var inset: CGFloat = 12
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: inset, y: 0))
        p.addLine(to: CGPoint(x: rect.width, y: 0))
        p.addLine(to: CGPoint(x: rect.width - inset, y: rect.height))
        p.addLine(to: CGPoint(x: 0, y: rect.height))
        p.closeSubpath()
        return p
    }
}

// MARK: - 封面

struct CoverImage: View {
    let urlString: String

    var body: some View {
        AsyncImage(url: URL(string: urlString)) { phase in
            if let image = phase.image {
                image.resizable().aspectRatio(contentMode: .fill)
            } else {
                KTV.card
            }
        }
    }
}

// MARK: - 歌曲方块（网格用）

struct SongTile: View {
    let song: Song
    var onPick: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ZStack(alignment: .bottomTrailing) {
                // 先把盒子钉死成「列宽 × 104」，图片放进 overlay 里撑满、就地裁掉溢出。
                // 只写 .frame(maxWidth:) 是约束不住的：CoverImage 里是 resizable + aspectRatio(.fill)，
                // 最后仍会按图片自己的比例算宽度，比列宽更宽就左右各溢一半，右边压住左边那张。
                Color.clear
                    .frame(maxWidth: .infinity)
                    .frame(height: 104)
                    .overlay { CoverImage(urlString: song.cover) }
                    .clipped()
                    .cornerRadius(9)
                Text(song.duration)
                    .font(.system(size: 11, weight: .medium))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(Color.black.opacity(0.62))
                    .foregroundColor(.white)
                    .cornerRadius(4)
                    .padding(6)
            }

            Text(song.title)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(.white)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .frame(height: 34, alignment: .top)

            Text(song.author)
                .font(.system(size: 11))
                .foregroundColor(KTV.dim)
                .lineLimit(1)
        }
        .contentShape(Rectangle())
        .onTapGesture { onPick() }
    }
}

struct SongGrid: View {
    let songs: [Song]
    var onPick: (Song) -> Void
    var onLoadMore: (() -> Void)? = nil

    @Environment(\.horizontalSizeClass) private var hSize
    private var compact: Bool { hSize == .compact }

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: compact ? 128 : 150), spacing: 12)], spacing: 14) {
            ForEach(Array(songs.enumerated()), id: \.element.id) { i, song in
                SongTile(song: song, onPick: { onPick(song) })
                    .ktvRowIn(i)
                    .onAppear {
                        if song.id == songs.last?.id { onLoadMore?() }
                    }
            }
        }
    }
}

/// 单行文字：放得下就用普通文字一动不动；放不下才在框里先往左滑露出结尾、再滑回来露出开头
struct MarqueeText: View {
    let text: String
    var size: CGFloat
    var weight: Font.Weight = .regular
    var color: Color = .white

    var body: some View {
        Group {
            if #available(iOS 16.0, *) {
                // 交给布局系统自己量：放得下就选第一份静态文字，放不下才退回滚动版。
                // 每次布局都重新挑一次，所以横竖屏一切换就立刻换成对的那一份，不存在“启动时算一次”的旧状态
                ViewThatFits(in: .horizontal) {
                    staticLabel
                    ScrollingTitle(text: text, size: size, weight: weight, color: color)
                }
            } else {
                ScrollingTitle(text: text, size: size, weight: weight, color: color)
            }
        }
        // 不管哪种状态，都从这一行的左边缘开始；不滚时右边留白，绝不居中
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var staticLabel: some View {
        Text(text)
            .font(.system(size: size, weight: weight))
            .foregroundColor(color)
            .lineLimit(1)
            .fixedSize()
    }
}

/// 量“文字在屏幕上真实排出来有多宽”
private struct MarqueeWidthKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// 触发重新判断的键：可用宽度或文字宽度一变就重来一轮
private struct MarqueeKey: Equatable {
    let avail: CGFloat
    let text: CGFloat
}

/// 滚动版：可用宽度由 GeometryReader 当场给，滚不滚也是当场现算，不看启动时的快照
private struct ScrollingTitle: View {
    let text: String
    let size: CGFloat
    let weight: Font.Weight
    let color: Color

    @State private var shift: CGFloat = 0
    @State private var textWidth: CGFloat = 0

    var body: some View {
        GeometryReader { geo in
            let avail = geo.size.width
            Text(text)
                .font(.system(size: size, weight: weight))
                .foregroundColor(color)
                .lineLimit(1)
                .fixedSize()
                .background(
                    GeometryReader { g in
                        Color.clear.preference(key: MarqueeWidthKey.self, value: g.size.width)
                    }
                )
                .offset(x: shift)
                .frame(width: avail, height: geo.size.height, alignment: .leading)
                .task(id: MarqueeKey(avail: (avail * 2).rounded() / 2,
                                     text: (textWidth * 2).rounded() / 2)) {
                    await runLoop(avail: avail)
                }
        }
        .clipped()
        .onPreferenceChange(MarqueeWidthKey.self) { w in
            guard abs(w - textWidth) > 0.5 else { return }
            textWidth = w
        }
    }

    /// 宽度或方向一变，id 就变，上一轮任务被取消，这里按当前真实宽度重新起一轮
    private func runLoop(avail: CGFloat) async {
        var none = Transaction()
        none.disablesAnimations = true
        withTransaction(none) { shift = 0 }

        let overflow = max(0, textWidth - avail)
        guard avail > 8, textWidth > 0, overflow > 4 else { return }
        let distance = overflow + 6
        let duration = Double(distance) / 26

        try? await Task.sleep(nanoseconds: 400_000_000)
        guard !Task.isCancelled else { return }
        withAnimation(.linear(duration: duration).repeatForever(autoreverses: true)) {
            shift = -distance
        }
    }
}


/// 带序号的歌曲行（分类页 / 搜索列表用）
struct SongRow: View {
    let index: Int
    let song: Song
    var onPick: () -> Void

    @Environment(\.horizontalSizeClass) private var hSize
    private var compact: Bool { hSize == .compact }

    var body: some View {
        HStack(spacing: compact ? 8 : 12) {
            Text(String(format: "%02d", index))
                .font(.system(size: 12, weight: .medium, design: .monospaced))
                .foregroundColor(.white.opacity(0.35))
                .frame(width: compact ? 20 : 24, alignment: .leading)

            // 歌名是弹性宽度：放得下就静止，超长就在框内左右滚动，不会把右边挤出去
            MarqueeText(text: song.title,
                        size: compact ? 13 : 14,
                        color: .white.opacity(0.92))
                .frame(maxWidth: .infinity)
                .frame(height: compact ? 17 : 18)

            Text(song.author)
                .font(.system(size: compact ? 10.5 : 12))
                .foregroundColor(KTV.dim)
                .lineLimit(1)
                .frame(width: compact ? 56 : 150, alignment: .trailing)

            Text(song.duration)
                .font(.system(size: compact ? 10 : 11, design: .monospaced))
                .foregroundColor(.white.opacity(0.35))
                .frame(width: compact ? 32 : 46, alignment: .trailing)

            Text("点歌")
                .font(.system(size: compact ? 10 : 11, weight: .medium))
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, compact ? 7 : 9)
                .padding(.vertical, compact ? 4 : 5)
                .background(KTV.cardHi)
                .foregroundColor(.white.opacity(0.8))
                .cornerRadius(6)
        }
        .padding(.vertical, compact ? 10 : 11)
        .padding(.horizontal, compact ? 10 : 12)
        .background(Color.white.opacity(index % 2 == 0 ? 0.045 : 0.02))
        .contentShape(Rectangle())
        .onTapGesture { onPick() }
        .ktvRowIn(index - 1)
    }
}

/// 只要有歌曲列表，就给一个「播放全部」：整页排进待唱并立刻从第一首开唱
struct PlayAllButton: View {
    var count: Int
    var compact: Bool = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: "play.fill")
                    .font(.system(size: compact ? 9 : 10, weight: .bold))
                Text(count > 0 ? "播放全部 \(count)" : "播放全部")
                    .font(.system(size: compact ? 11 : 12, weight: .semibold))
                    .lineLimit(1)
            }
            .padding(.horizontal, compact ? 9 : 12)
            .padding(.vertical, compact ? 6 : 7)
            .background(Capsule().fill(KTV.accent))
            .foregroundColor(.white)
        }
        .buttonStyle(KTVTapStyle())
    }
}

// MARK: - 搜索结果页

struct FeedResultView: View {
    @ObservedObject var feed: FeedModel
    @EnvironmentObject var store: QueueStore
    var onBack: () -> Void
    var onPick: (Song) -> Void

    @State private var asList = false

    @Environment(\.horizontalSizeClass) private var hSize
    private var compact: Bool { hSize == .compact }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Button(action: onBack) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 15, weight: .semibold))
                        .frame(width: 32, height: 32)
                        .foregroundColor(.white.opacity(0.8))
                }
                .buttonStyle(KTVTapStyle())

                Text(feed.keyword)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(.white)
                    .lineLimit(1)
                    .layoutPriority(1)

                Text("\(feed.songs.count) 首")
                    .font(.system(size: 11))
                    .foregroundColor(KTV.dim)
                    .fixedSize()

                Spacer(minLength: 6)

                if !feed.songs.isEmpty {
                    PlayAllButton(count: feed.songs.count, compact: compact) {
                        store.playAll(feed.songs)
                    }
                    .fixedSize()
                }

                HStack(spacing: 10) {
                    Button { asList = false } label: {
                        Image(systemName: "square.grid.2x2")
                            .font(.system(size: 14))
                            .foregroundColor(asList ? .white.opacity(0.35) : .white.opacity(0.85))
                    }
                    .buttonStyle(KTVTapStyle())
                    Button { asList = true } label: {
                        Image(systemName: "list.bullet")
                            .font(.system(size: 15))
                            .foregroundColor(asList ? .white.opacity(0.85) : .white.opacity(0.35))
                    }
                    .buttonStyle(KTVTapStyle())
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(KTV.card)
                .cornerRadius(8)
                .fixedSize()
            }
            .padding(.horizontal, compact ? 12 : 20)
            .padding(.vertical, compact ? 9 : 12)

            ScrollView {
                VStack(spacing: 0) {
                    PullRefreshAnchor(isBusy: { feed.isLoading },
                                      failed: { feed.errorText != nil },
                                      onRefresh: { feed.refresh() })
                if feed.songs.isEmpty && !feed.isLoading {
                    VStack(spacing: 10) {
                        Image(systemName: "music.mic")
                            .font(.system(size: 40))
                            .foregroundColor(.white.opacity(0.2))
                        Text(feed.errorText ?? "没有结果")
                            .font(.system(size: 15))
                            .foregroundColor(KTV.dim)
                            .multilineTextAlignment(.center)
                        if feed.errorText != nil {
                            Button { feed.refresh() } label: {
                                Text("重试")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 18)
                                    .padding(.vertical, 8)
                                    .background(Capsule().fill(KTV.cardHi))
                            }
                            .buttonStyle(KTVTapStyle())
                        } else {
                            Text("换个关键词，或者回首页点个歌单")
                                .font(.system(size: 12))
                                .foregroundColor(KTV.dim)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 120)
                } else if asList {
                    VStack(spacing: 0) {
                        ForEach(Array(feed.songs.enumerated()), id: \.element.id) { idx, song in
                            SongRow(index: idx + 1, song: song) { onPick(song) }
                                .onAppear {
                                    if song.id == feed.songs.last?.id { feed.loadMore() }
                                }
                        }
                    }
                    .padding(.horizontal, compact ? 8 : 16)
                } else {
                    SongGrid(songs: feed.songs, onPick: onPick, onLoadMore: { feed.loadMore() })
                        .padding(.horizontal, compact ? 12 : 20)
                }
                }
            }
            .pullRefreshBadge()
            .padding(.bottom, 12)
        }
        .background(KTVBackdrop())
        .ktvEdgeBack { onBack() }
    }
}

// MARK: - 推荐页

private struct BannerItem {
    let title: String
    let subtitle: String
    let keyword: String
    let image: String
}

@MainActor
struct RecommendView: View {
    var onRun: (String) -> Void
    var onPick: (Song) -> Void

    @State private var bannerIndex = 0

    @Environment(\.horizontalSizeClass) private var hSize
    private var compact: Bool { hSize == .compact }

    private let banners: [BannerItem] = [
        BannerItem(title: "团建必点", subtitle: "MUST-HAVE SONGS FOR TEAM BUILDING", keyword: "团建", image: "bn_tj"),
        BannerItem(title: "DJ舞曲精选", subtitle: "BEST DJ DANCE SONGS", keyword: "DJ", image: "bn_dj"),
        BannerItem(title: "我记得你爱我", subtitle: "REMEMBER I LOVE YOU", keyword: "情歌", image: "bn_qg"),
        BannerItem(title: "恭喜发财", subtitle: "HAPPY NEW YEAR", keyword: "新年", image: "bn_xn")
    ]

    /// 6 个榜单：标题/封面/关键词都放这儿，刷新时按这份顺序逐个重搜
    private struct RankSpec {
        let title: String
        let subtitle: String
        let cover: String
        let keyword: String
    }

    private var ranks: [RankSpec] {
        [
            RankSpec(title: "翻升榜", subtitle: "SOARING LIST", cover: "rk_fansheng", keyword: "热门伴奏"),
            RankSpec(title: "新歌排行榜", subtitle: "NEW SONG LEADERBOARD", cover: "rk_xinge", keyword: "新歌 伴奏"),
            RankSpec(title: "热歌榜", subtitle: "HOT SONG LIST", cover: "rk_rege", keyword: "热歌 伴奏"),
            RankSpec(title: "华语榜", subtitle: "CHINESE LIST", cover: "rk_huayu", keyword: "华语经典 伴奏"),
            RankSpec(title: "影视金曲榜", subtitle: "MOVIE THEME SONG LIST", cover: "rk_yingshi", keyword: "影视金曲 伴奏"),
            RankSpec(title: "经典老歌榜", subtitle: "CLASSIC OLD SONGS LIST", cover: "rk_jingdian", keyword: "怀旧金曲 伴奏")
        ]
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                PullRefreshAnchor(isBusy: { FeedRegistry.shared.anyLoading(rankKeys) },
                                  failed: { FeedRegistry.shared.anyFailed(rankKeys) },
                                  onRefresh: { FeedRegistry.shared.refreshAll(rankKeys) })
                VStack(alignment: .leading, spacing: compact ? 14 : 20) {
                    carousel
                    ForEach(ranks, id: \.keyword) { r in
                        RankBlock(title: r.title, subtitle: r.subtitle, cover: r.cover,
                                  keyword: r.keyword, onRun: onRun, onPick: onPick)
                    }
                }
                .padding(.vertical, 16)
            }
        }
        .pullRefreshBadge()
        .background(KTVBackdrop())
    }

    /// 6 个榜单在 FeedRegistry 里的键，刷新和“是不是还在刷”都用同一份
    private var rankKeys: [String] { ranks.map { "rank:" + $0.keyword } }

    private var cardHeight: CGFloat { compact ? 158 : 260 }

    private func cardWidth(_ vw: CGFloat) -> CGFloat {
        compact ? min(max(260, vw - 56), 340) : min(520, vw - 280)
    }

    /// 顶部板块：系统原生横向分页（底层是真的横向滚动视图），横竖屏走同一套系统行为，
    /// 不再靠 SwiftUI 手势去和页面竖向滚动抢优先级
    private var carousel: some View {
        VStack(spacing: 8) {
            GeometryReader { geo in
                let vw = geo.size.width
                let cw = cardWidth(vw)

                // 这里必须给死尺寸：宽高都等于容器本身。
                // 之前是 .frame(height:) 再套 .frame(maxHeight: .infinity, alignment: .center)，
                // 也就是“固定尺寸 + 展开边界”——SwiftUI 会自己去推断对齐和命中区域，
                // iPad 键盘顶页那次就是被这套推断搞的，不要在这个位置再留这种写法。
                BannerPager(banners: banners,
                            compact: compact,
                            cardWidth: cw,
                            cardHeight: cardHeight,
                            sideInset: max(0, (vw - cw) / 2),
                            spacing: 12,
                            index: $bannerIndex,
                            onSelect: { onRun($0.keyword) })
                    .frame(width: vw, height: cardHeight)
                    .overlay(alignment: .leading) {
                        if !compact { arrow(-1) }
                    }
                    .overlay(alignment: .trailing) {
                        if !compact { arrow(1) }
                    }
            }
            .frame(height: cardHeight)

            HStack(spacing: 6) {
                ForEach(banners.indices, id: \.self) { i in
                    Capsule()
                        .fill(i == bannerIndex ? KTV.accentFlat : Color.white.opacity(0.18))
                        .frame(width: i == bannerIndex ? 18 : 6, height: 3)
                        .onTapGesture {
                            withAnimation(.easeOut(duration: 0.3)) {
                                bannerIndex = i
                            }
                        }
                }
            }
        }
    }

    private func arrow(_ dir: Int) -> some View {
        let enabled = dir < 0 ? bannerIndex > 0 : bannerIndex < banners.count - 1
        return Button {
            let target = min(max(bannerIndex + dir, 0), banners.count - 1)
            withAnimation(.easeOut(duration: 0.3)) {
                bannerIndex = target
            }
        } label: {
            Image(systemName: dir < 0 ? "chevron.left" : "chevron.right")
                .font(.system(size: 14, weight: .bold))
                .frame(width: 22, height: cardHeight - 60)
                .foregroundColor(.white.opacity(enabled ? 0.7 : 0.2))
        }
        .buttonStyle(KTVTapStyle())
        .padding(.horizontal, 4)
    }
}

struct BannerCard: View {
    let title: String
    let subtitle: String
    let image: String
    /// 卡片现在是被 hosted 在横向滚动容器里渲染的，环境里的 sizeClass 拿不准，字号由外面直接给
    let compact: Bool
    var action: () -> Void

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Color.clear
            Image(image)
                .resizable()
                .scaledToFill()
            LinearGradient(colors: [Color.black.opacity(0.78), Color.black.opacity(0.30), Color.black.opacity(0.05)],
                           startPoint: .bottom, endPoint: .top)
            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(.system(size: compact ? 20 : 28, weight: .heavy))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .foregroundColor(.white)
                Text(subtitle)
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundColor(.white.opacity(0.8))
            }
            .padding(18)
        }
        .clipped()
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .contentShape(Rectangle())
        // 不用 Button：Button 会跟外层横向拖动手势抢触摸，横屏时就是这么被锁住的
        .onTapGesture { action() }
    }
}

/// 系统原生的横向分页容器。
///
/// 1.12.7 换成真正的横向 `UIScrollView`：拖动确实能进来，但 1.12.8 的日志给出一个更硬的结论——
/// 滚动视图自身 bounds 是 684×158（对的），而所有能拖动的手指起点都落在它最上面 30 来 pt 里，
/// 更靠下的手指连这个视图的 hitTest 都进不来。也就是说 SwiftUI 给这个 representable 算出来的
/// 命中矩形，跟它实际渲染出来的尺寸对不上（渲染 158，命中只有顶上一条）。
/// 于是一直用“把拖动挂到窗口上”的办法绕开命中矩形。
///
/// 1.12.47 撤掉那套窗口级手势：命中矩形在现在的布局下（宽高都给死尺寸）已经是对的，
/// 而窗口手势在 iOS 15 的 iPad 上会被外层列表的滚动抢走——表现就是横幅滑不动、横滑还带着列表上下跑。
/// 现在横滚交回 `UIScrollView` 自己：内容高度等于容器高度，它不认竖拖，竖滑自然交给外层列表；
/// 横拖它自己滚，也不会带动外层。两个方向天然互不干扰。
private final class PagerScrollView: UIScrollView, UIGestureRecognizerDelegate {
    var onHit: ((CGPoint) -> Void)?
    var onTapIndex: ((Int) -> Void)?

    var step: CGFloat = 0
    var sideInset: CGFloat = 0
    var cardWidth: CGFloat = 0
    var maxOffset: CGFloat = 0
    private(set) var manualDragging = false

    private weak var tapHook: UITapGestureRecognizer?

    /// 手指自己拖/惯性滑的这一段里，外面别去改 contentOffset；松手停稳后由 updateUIView 对齐页码
    func beginManualDrag() { manualDragging = true }
    func endManualDrag() { manualDragging = false }

    /// 1.12.49：只要手指落在自己的矩形里，命中的一律返回自己。
    /// 1.12.48 的实测：iPhone 横屏时卡片正中那一点被一个 `_UIGraphicsView` 接走了，
    /// 结果只有卡片顶上一条能拖。挡着的若是自己的子视图（SwiftUI 的绘制层），这一条就直接治住。
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard isUserInteractionEnabled, !isHidden, alpha > 0.01, bounds.contains(point) else { return nil }
        onHit?(point)
        return self
    }

    /// 1.12.51：把挡在横幅上方的纯绘制层（`_UIGraphicsView`）关掉交互，让触摸落到横幅身上。
    /// 1.12.50 只查了直接兄弟层，漏了被 `_UIInheritedView` 包着的那个，所以 mask 一直是 0；
    /// 现在从窗口整棵树往下找，只关“不是自己、不是自己的子视图、不是自己的祖先、在窗口里和自己重叠”的那一类。
    private func unmaskOverlays(mine: CGRect) -> Int {
        guard let win = window else { return 0 }
        return disableDrawingLayers(in: win, mine: mine, depth: 0)
    }

    private func disableDrawingLayers(in v: UIView, mine: CGRect, depth: Int) -> Int {
        guard depth <= 14 else { return 0 }
        var n = 0
        for sub in v.subviews {
            if sub === self || sub.isDescendant(of: self) { continue }   // 自己和自己的子树
            let isAnc = isDescendant(of: sub)                            // 祖先不能关，但里面可能还藏着
            if !isAnc, String(describing: type(of: sub)).contains("UIGraphicsView") {
                guard sub.isUserInteractionEnabled, !sub.isHidden, sub.alpha > 0.02 else { continue }
                let r = sub.convert(sub.bounds, to: nil)
                if !r.isEmpty, r.intersects(mine) {
                    sub.isUserInteractionEnabled = false
                    n += 1
                }
                continue
            }
            n += disableDrawingLayers(in: sub, mine: mine, depth: depth + 1)
        }
        return n
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard window != nil else { return }
        let r = convert(bounds, to: nil)
        KTVProbe.pagerRect = r

        func centerHit() -> UIView? {
            guard let win = window else { return nil }
            return win.hitTest(CGPoint(x: r.midX, y: r.midY), with: nil)
        }

        // 只有“卡片正中的触摸没落在自己身上”时才去找挡路的绘制层，正常的地方一动不动
        if let h = centerHit(), h !== self, !h.isDescendant(of: self), !isDescendant(of: h) {
            unmaskOverlays(mine: r)
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil, tapHook == nil else { return }
        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        tap.delegate = self
        addGestureRecognizer(tap)
        tapHook = tap
    }

    deinit {
        if let g = tapHook { removeGestureRecognizer(g) }
    }

    /// 1.12.47：只挂一个点击。拖动交给 UIScrollView 自己的 pan —— 横向由它滚，
    /// 竖向因为内容高度等于容器高度，它压根不认这个方向的拖动，竖滑自然落到外层列表。
    func gestureRecognizer(_ g: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard isUserInteractionEnabled, !isHidden, alpha > 0.01 else { return false }
        return step > 0
    }

    func gestureRecognizer(_ g: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        return true
    }

    @objc private func handleTap(_ g: UITapGestureRecognizer) {
        guard step > 0 else { return }
        let x = g.location(in: self).x   // 内容坐标（已经含 contentOffset）
        guard x >= sideInset else { return }
        let i = Int(floor((x - sideInset) / step))
        guard i >= 0 else { return }
        let left = sideInset + CGFloat(i) * step
        guard x >= left, x <= left + cardWidth else { return }
        onTapIndex?(i)
    }
}

/// 1.12.53：横幅卡片的缩放要随滚动实时变，所以把滚动位置喂进 SwiftUI。
/// 只喂这一个数，卡片树不重建，每帧只是改一次 transform。
final class BannerScaleState: ObservableObject {
    @Published var offsetX: CGFloat = 0
}

/// 一张卡片 + 按“离视口中心的距离”连续算出来的缩放。
/// 正中 1.0，差满一页 0.6，中间平滑过渡（原来 0.86 跟 1.0 差太小，看不出“放到中间会变大”）。
private struct BannerSlot: View {
    @ObservedObject var scale: BannerScaleState
    let index: Int
    let title: String
    let subtitle: String
    let image: String
    let compact: Bool
    let cardWidth: CGFloat
    let cardHeight: CGFloat
    let sideInset: CGFloat
    let step: CGFloat
    let viewWidth: CGFloat
    let action: () -> Void

    private var factor: CGFloat {
        guard step > 0, viewWidth > 0 else { return index == 0 ? 1 : 0.6 }
        let cardCenter = sideInset + CGFloat(index) * step + cardWidth / 2
        let viewCenter = scale.offsetX + viewWidth / 2
        let t = min(1, abs(cardCenter - viewCenter) / step)
        return 1 - 0.4 * t
    }

    var body: some View {
        BannerCard(title: title, subtitle: subtitle, image: image, compact: compact, action: action)
            .frame(width: cardWidth, height: cardHeight)
            .scaleEffect(factor)
    }
}

private struct BannerPager: UIViewRepresentable {
    let banners: [BannerItem]
    let compact: Bool
    let cardWidth: CGFloat
    let cardHeight: CGFloat
    let sideInset: CGFloat
    let spacing: CGFloat
    @Binding var index: Int
    var onSelect: (BannerItem) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        var parent: BannerPager
        let host = UIHostingController(rootView: AnyView(EmptyView()))
        var lastHitLog: TimeInterval = 0
        weak var pagerRef: PagerScrollView?
        /// 1.12.53：卡片缩放的实时输入（滚动位置），只推这一个数
        let scaleState = BannerScaleState()
        /// 托管内容的“渲染输入”指纹：只有它变了才重建 SwiftUI 内容。
        /// 否则每来一次 updateUIView（比如页码、圆点变化）都要把整块 1740×158 的卡片树重新构建一遍，
        /// 那一下就是手指滑到一半顿住的直接原因。
        var lastBuildKey = ""

        init(_ parent: BannerPager) {
            self.parent = parent
            super.init()
            host.view.backgroundColor = .clear
            host.view.translatesAutoresizingMaskIntoConstraints = true
            host.view.autoresizingMask = []
            host.view.insetsLayoutMarginsFromSafeArea = false
            // 卡片里的 SwiftUI 内容不接触摸：点击和拖动统一由外层算，内部只要渲染
            host.view.isUserInteractionEnabled = false
            if #available(iOS 16.4, *) {
                host.safeAreaRegions = []
            }
        }

        var step: CGFloat { parent.cardWidth + parent.spacing }

        var contentWidth: CGFloat {
            parent.sideInset * 2
                + parent.cardWidth * CGFloat(parent.banners.count)
                + parent.spacing * CGFloat(max(0, parent.banners.count - 1))
        }

        var maxOffset: CGFloat { max(0, CGFloat(max(0, parent.banners.count - 1)) * step) }

        func buildRoot() -> AnyView {
            let banners = parent.banners
            let compact = parent.compact
            let cw = parent.cardWidth
            let ch = parent.cardHeight
            let inset = parent.sideInset
            let spacing = parent.spacing
            let st = step
            let vw = cw + inset * 2
            let onSelect = parent.onSelect
            let scaleRef = scaleState
            return AnyView(
                HStack(spacing: spacing) {
                    ForEach(banners.indices, id: \.self) { i in
                        BannerSlot(scale: scaleRef,
                                   index: i,
                                   title: banners[i].title,
                                   subtitle: banners[i].subtitle,
                                   image: banners[i].image,
                                   compact: compact,
                                   cardWidth: cw,
                                   cardHeight: ch,
                                   sideInset: inset,
                                   step: st,
                                   viewWidth: vw) { onSelect(banners[i]) }
                    }
                }
                .padding(.horizontal, inset)
            )
        }

        // MARK: 拖动 → 页码

        /// 1.12.48：方向闸门。
        /// 横幅的横向滚动和外层列表的竖向滚动被系统允许同时识别，手指略斜就两边都动。
        /// 拖动期间每帧读一次手指位移，定死这一下的方向：横向占优就把外层的竖向钉住，竖向占优就把横幅的横向钉住。
        ///
        /// 1.12.52：三处收口。
        /// ① 阈值 6pt → 3pt，方向更早锁死；
        /// ② 判为横向时把外层列表的滚动整条关掉（它的惯性和回弹才是钉位之后还会上下跑的原因），抬手恢复；
        /// ③ 退闸时机改成“两边的 pan 都不在拖动中”，原来横幅的 pan 一被取消闸门就提前收工，剩下的拖动没人管。
        private var axisTicker: CADisplayLink?
        private var axis: Int = 0            // 0 未定 / 1 横向 / 2 竖向
        private weak var outerScroll: UIScrollView?
        private var outerAnchorY: CGFloat = 0
        private var innerAnchorX: CGFloat = 0
        /// 外层滚动开关是不是被我们关过（只恢复自己关的那一次）
        private var outerSwitchedOff = false

        /// 从横幅往父视图链上找外层的竖向滚动视图（不再用窗口 hitTest，那条链在 iPad 上不可靠）
        private func findOuterScroll(_ sv: UIScrollView) -> UIScrollView? {
            var v: UIView? = sv.superview
            while let cur = v {
                if let o = cur as? UIScrollView, o !== sv,
                   o.contentSize.height > o.bounds.height + 1 {
                    return o
                }
                v = cur.superview
            }
            return nil
        }

        func scrollViewWillBeginDragging(_ sv: UIScrollView) {
            (sv as? PagerScrollView)?.beginManualDrag()
            axis = 0
            innerAnchorX = sv.contentOffset.x
            outerScroll = findOuterScroll(sv)
            outerAnchorY = outerScroll?.contentOffset.y ?? 0
            // 上一次如果没恢复（比如中途视图被移除），这次先放开，别把列表永久锁死
            if !outerSwitchedOff, let o = outerScroll, !o.isScrollEnabled { o.isScrollEnabled = true }
            outerSwitchedOff = false
            axisTicker?.invalidate()
            let link = CADisplayLink(target: self, selector: #selector(tickAxis))
            link.add(to: .main, forMode: .common)
            axisTicker = link
        }

        @objc private func tickAxis() {
            guard let sv = pagerRef else { stopAxisGate(); return }
            let innerPan = sv.panGestureRecognizer
            let outerPan = outerScroll?.panGestureRecognizer
            let innerLive = innerPan.state == .began || innerPan.state == .changed
            let outerLive = outerPan?.state == .began || outerPan?.state == .changed
            // 两边都不在拖动才算这一下结束
            if !innerLive && !outerLive { stopAxisGate(); return }

            let tr = innerPan.translation(in: sv)
            let dx = abs(tr.x), dy = abs(tr.y)
            if axis == 0, max(dx, dy) >= 3 {
                axis = dx >= dy ? 1 : 2
                // 定方向的这一刻，先把放弃的那一边钉回起点
                if axis == 1 { pinOuter(force: true) } else { pinInner(force: true) }
            }
            if axis == 1 {
                pinOuter(force: false)
                if let o = outerScroll, o.isScrollEnabled {
                    o.isScrollEnabled = false
                    outerSwitchedOff = true
                }
            } else if axis == 2 {
                pinInner(force: false)
            }
        }

        private func pinOuter(force: Bool) {
            guard let o = outerScroll else { return }
            if force || abs(o.contentOffset.y - outerAnchorY) > 0.5 {
                o.setContentOffset(CGPoint(x: o.contentOffset.x, y: outerAnchorY), animated: false)
            }
        }

        private func pinInner(force: Bool) {
            guard let sv = pagerRef else { return }
            if force || abs(sv.contentOffset.x - innerAnchorX) > 0.5 {
                sv.setContentOffset(CGPoint(x: innerAnchorX, y: sv.contentOffset.y), animated: false)
            }
        }

        private func stopAxisGate() {
            axisTicker?.invalidate()
            axisTicker = nil
            axis = 0
            if outerSwitchedOff, let o = outerScroll { o.isScrollEnabled = true }
            outerSwitchedOff = false
            outerScroll = nil
        }

        /// 按“卡片宽度 + 间距”对准页，而不是按容器宽度（isPagingEnabled 是按容器宽，会错位）
        func scrollViewWillEndDragging(_ sv: UIScrollView, withVelocity velocity: CGPoint,
                                       targetContentOffset: UnsafeMutablePointer<CGPoint>) {
            guard step > 0, !parent.banners.isEmpty else { return }
            var page = (targetContentOffset.pointee.x + velocity.x * 0.12) / step
            page = min(max(0, page.rounded()), maxOffset / step)
            targetContentOffset.pointee = CGPoint(x: page * step, y: 0)
        }

        func scrollViewDidEndDragging(_ sv: UIScrollView, willDecelerate decelerate: Bool) {
            if !decelerate { finishDrag(sv) }
        }

        func scrollViewDidEndDecelerating(_ sv: UIScrollView) {
            finishDrag(sv)
        }

        func scrollViewDidEndScrollingAnimation(_ sv: UIScrollView) {
            syncIndex(sv)
        }

        private func finishDrag(_ sv: UIScrollView) {
            (sv as? PagerScrollView)?.endManualDrag()
            stopAxisGate()
            syncIndex(sv)
        }

        /// 1.12.53：滚到哪、卡片就按距离缩放到哪 —— 手指拖、惯性滑、程序对齐都走这一条回调
        func scrollViewDidScroll(_ sv: UIScrollView) {
            let x = sv.contentOffset.x
            if abs(scaleState.offsetX - x) > 0.25 { scaleState.offsetX = x }
        }

        /// 停稳之后一次性把 SwiftUI 那边对齐：页码、圆点都在这一刻重算，拖动中途不重建卡片树
        private func syncIndex(_ sv: UIScrollView) {
            guard step > 0, !parent.banners.isEmpty else { return }
            let idx = max(0, min(parent.banners.count - 1, Int((sv.contentOffset.x / step).rounded())))
            guard idx != parent.index else { return }
            DispatchQueue.main.async {
                self.parent.index = idx
            }
        }

        func rebuildIfNeeded(_ key: String) {
            guard key != lastBuildKey else { return }
            lastBuildKey = key
            host.rootView = buildRoot()
        }
    }

    private func syncGeometry(_ sv: PagerScrollView, _ c: Coordinator) {
        sv.step = c.step
        sv.sideInset = sideInset
        sv.cardWidth = cardWidth
        sv.maxOffset = c.maxOffset
    }

    func makeUIView(context: Context) -> UIScrollView {
        let c = context.coordinator
        let sv = PagerScrollView()
        sv.showsHorizontalScrollIndicator = false
        sv.showsVerticalScrollIndicator = false
        sv.alwaysBounceHorizontal = false
        sv.alwaysBounceVertical = false
        sv.contentInsetAdjustmentBehavior = .never
        sv.backgroundColor = .clear
        // 1.12.47：横滚交给系统自己的 pan。内容高度=容器高度，所以竖拖它不认，竖向自然落到外层列表；
        // 横拖它自己滚，也不会再带动外层。方向互不干扰，各系统版本同一套行为。
        sv.isScrollEnabled = true
        sv.alwaysBounceHorizontal = true
        sv.decelerationRate = .fast
        sv.delegate = c
        c.pagerRef = sv
        syncGeometry(sv, c)

        sv.onHit = { [weak c] p in
            guard let c = c, KTVDiag.on else { return }
            c.lastHitLog = Date().timeIntervalSince1970
            KTVLog.add(String(format: "PAGER hit p=(%.0f,%.0f)", p.x, p.y))
        }
        sv.onTapIndex = { [weak c] i in
            guard let c = c, i >= 0, i < c.parent.banners.count else { return }
            if KTVDiag.on {
                KTVLog.add(String(format: "PAGER tap i=%d", i))
            }
            c.parent.onSelect(c.parent.banners[i])
        }

        c.host.rootView = c.buildRoot()
        let size = CGSize(width: c.contentWidth, height: cardHeight)
        c.host.view.frame = CGRect(origin: .zero, size: size)
        sv.addSubview(c.host.view)
        sv.contentSize = size
        sv.contentOffset = CGPoint(x: min(CGFloat(index) * c.step, c.maxOffset), y: 0)
        c.scaleState.offsetX = sv.contentOffset.x
        return sv
    }

    func updateUIView(_ raw: UIScrollView, context: Context) {
        guard let sv = raw as? PagerScrollView else { return }
        let c = context.coordinator
        c.parent = self
        syncGeometry(sv, c)
        if !sv.manualDragging {
            let key = "\(banners.count)|\(Int(cardWidth))|\(Int(cardHeight))|\(compact ? 1 : 0)|\(Int(sideInset))|\(Int(spacing))|\(banners.map { $0.image }.joined(separator: ","))"
            c.rebuildIfNeeded(key)
        }

        let size = CGSize(width: c.contentWidth, height: cardHeight)
        if abs(sv.contentSize.width - size.width) > 0.5 || abs(sv.contentSize.height - size.height) > 0.5 {
            sv.contentSize = size
            c.host.view.frame = CGRect(origin: .zero, size: size)
            if sv.contentOffset.x > c.maxOffset {
                sv.contentOffset = CGPoint(x: c.maxOffset, y: 0)
            }
        }

        // 手指正在自己拖的时候，别把 offset 抢回去
        guard !sv.isDragging, !sv.isDecelerating, !sv.manualDragging else { return }
        let target = min(CGFloat(index) * c.step, c.maxOffset)
        if abs(sv.contentOffset.x - target) > 1 {
            sv.setContentOffset(CGPoint(x: target, y: 0), animated: true)
        }
    }
}

/// 榜单块的搜索排队：每 500ms 放行一个，避免 6 个块同时请求被 B 站风控
enum RankGate {
    private static var nextSlot = DispatchTime.now()

    static func schedule(_ work: @escaping () -> Void) {
        let now = DispatchTime.now()
        let start = max(nextSlot, now)
        nextSlot = start + .milliseconds(500)
        let delay = Double(start.uptimeNanoseconds &- now.uptimeNanoseconds) / 1_000_000_000
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }
}

@MainActor
struct RankBlock: View {
    let title: String
    let subtitle: String
    let cover: String
    let keyword: String
    /// 点封面那块进完整榜单页（复用搜索结果页，词就是这个榜自己的关键词）
    var onRun: (String) -> Void
    var onPick: (Song) -> Void

    /// 数据不随视图走：放在 FeedRegistry 里，切板块回来还是同一份，不重搜
    @ObservedObject private var feed: FeedModel
    @EnvironmentObject var store: QueueStore

    init(title: String, subtitle: String, cover: String, keyword: String,
         onRun: @escaping (String) -> Void,
         onPick: @escaping (Song) -> Void) {
        self.title = title
        self.subtitle = subtitle
        self.cover = cover
        self.keyword = keyword
        self.onRun = onRun
        self.onPick = onPick
        self._feed = ObservedObject(wrappedValue: FeedRegistry.shared.model("rank:" + keyword))
    }

    @Environment(\.horizontalSizeClass) private var hSize
    private var compact: Bool { hSize == .compact }

    var body: some View {
        Group {
            if compact {
                compactBody
            } else {
                wideBody
            }
        }
        .padding(.horizontal, compact ? 12 : 20)
        .onAppear {
            guard !feed.hasRun else { return }
            // 推荐页有 6 个榜单块，一起发请求会被 B 站风控（-412）；排个队，每块间隔 500ms 依次搜
            RankGate.schedule {
                if !feed.hasRun { feed.run(keyword, type: 2) }
            }
        }
    }

    /// 手机上：榜名直接压在封面图上，图外面不再额外占一行
    private var compactBody: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .bottomLeading) {
                // 图不参与尺寸：先把盒子钉死成 96 高，图在里面撑满并就地裁掉溢出部分。
                // 封面是 640×400，撑满 300 宽会变成 187.5 高；以前图把这一叠顶到 187.5，
                // 文字挂在 187.5 的底边上，被外框的 96 裁光 —— 现在文字永远在 96 的底边上。
                Color.clear
                    .frame(maxWidth: .infinity)
                    .frame(height: 96)
                    .overlay {
                        Image(cover)
                            .resizable()
                            .scaledToFill()
                    }
                    .clipped()
                LinearGradient(colors: [Color.black.opacity(0.82), Color.black.opacity(0.18), Color.black.opacity(0.02)],
                               startPoint: .bottom, endPoint: .top)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .center, spacing: 6) {
                        Text(title)
                            .font(.system(size: 17, weight: .heavy))
                            .foregroundColor(.white)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                        Text("日榜")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(RoundedRectangle(cornerRadius: 4).fill(KTV.accentFlat))
                    }
                    Text(subtitle)
                        .font(.system(size: 8, weight: .semibold))
                        .kerning(1)
                        .foregroundColor(.white.opacity(0.85))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 9)
            }
            .frame(height: 96)
            .clipped()
            .clipShape(RoundedRectangle(cornerRadius: 8))
            // 只有封面这一块可点：进这个榜的完整列表页。下面的歌行各自管各自，不相干
            .contentShape(RoundedRectangle(cornerRadius: 8))
            .onTapGesture { onRun(keyword) }
            .overlay(alignment: .topTrailing) {
                if !feed.songs.isEmpty {
                    PlayAllButton(count: feed.songs.count, compact: true) {
                        store.playAll(feed.songs)
                    }
                    .padding(8)
                }
            }

            if feed.songs.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text(feed.isLoading ? "「\(title)」加载中…" : "「\(title)」" + (feed.errorText ?? "暂无数据"))
                        .font(.system(size: 13))
                        .foregroundColor(KTV.dim)
                    if !feed.isLoading && feed.errorText != nil {
                        Button { feed.refresh() } label: {
                            Text("重试")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(.white)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 6)
                                .background(Capsule().fill(KTV.cardHi))
                        }
                        .buttonStyle(KTVTapStyle())
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 6)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(feed.songs.prefix(5).enumerated()), id: \.element.id) { idx, song in
                        HStack(spacing: 8) {
                            Text(String(format: "%02d", idx + 1))
                                .font(.system(size: 11, weight: .bold, design: .monospaced))
                                .foregroundColor(idx < 3 ? KTV.accentFlat : .white.opacity(0.3))
                                .frame(width: 20, alignment: .leading)
                            MarqueeText(text: song.title, size: 13, color: .white.opacity(0.88))
                                .frame(maxWidth: .infinity)
                                .frame(height: 17)
                            Text(song.author)
                                .font(.system(size: 10))
                                .foregroundColor(KTV.dim)
                                .lineLimit(1)
                                .frame(width: 66, alignment: .trailing)
                        }
                        .padding(.vertical, 6)
                        .padding(.horizontal, 4)
                        .contentShape(Rectangle())
                        .onTapGesture { onPick(song) }
                    }
                }
            }
        }
    }

    /// 参考阿蛮的榜单块：左边一条宽封面，榜名压在图里，右边 4 列 × 3 行共 9 首
    private var wideBody: some View {
        HStack(alignment: .top, spacing: 14) {
            ZStack(alignment: .bottomLeading) {
                Color.clear
                Image(cover)
                    .resizable()
                    .scaledToFill()
                LinearGradient(colors: [Color.black.opacity(0.80), Color.black.opacity(0.22), Color.black.opacity(0.02)],
                               startPoint: .bottom, endPoint: .top)
                VStack(alignment: .leading, spacing: 5) {
                    HStack(alignment: .center, spacing: 6) {
                        Text(title)
                            .font(.system(size: 20, weight: .heavy))
                            .foregroundColor(.white)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                        Text("日榜")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(RoundedRectangle(cornerRadius: 3).fill(KTV.accentFlat))
                    }
                    Text(subtitle)
                        .font(.system(size: 8, weight: .semibold))
                        .kerning(1.2)
                        .foregroundColor(.white.opacity(0.85))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 9)
            }
            .frame(width: 240, height: 150)
            .clipped()
            .clipShape(RoundedRectangle(cornerRadius: 8))
            // 同上：封面这块可点，进完整榜单页
            .contentShape(RoundedRectangle(cornerRadius: 8))
            .onTapGesture { onRun(keyword) }
            .overlay(alignment: .topTrailing) {
                if !feed.songs.isEmpty {
                    PlayAllButton(count: feed.songs.count, compact: true) {
                        store.playAll(feed.songs)
                    }
                    .padding(8)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                if feed.songs.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(feed.isLoading ? "「\(title)」加载中…" : "「\(title)」" + (feed.errorText ?? "暂无数据"))
                            .font(.system(size: 13))
                            .foregroundColor(KTV.dim)
                        if !feed.isLoading && feed.errorText != nil {
                            Button { feed.refresh() } label: {
                                Text("重试")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 6)
                                    .background(Capsule().fill(KTV.cardHi))
                            }
                            .buttonStyle(KTVTapStyle())
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 110, alignment: .topLeading)
                } else {
                    // 列数跟着可用宽度走：横屏 4 列、竖屏 2–3 列，格子里文字都放得下
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 132, maximum: 215), spacing: 14, alignment: .leading)], spacing: 8) {
                        ForEach(Array(feed.songs.prefix(9).enumerated()), id: \.element.id) { idx, song in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    Text(String(format: "%02d", idx + 1))
                                        .font(.system(size: 12, weight: .bold, design: .monospaced))
                                        .foregroundColor(idx < 3 ? KTV.accentFlat : .white.opacity(0.28))
                                        .frame(width: 20, alignment: .leading)
                                    MarqueeText(text: song.title, size: 15, color: .white.opacity(0.92))
                                        .frame(maxWidth: .infinity)
                                        .frame(height: 19)
                                }
                                HStack(spacing: 5) {
                                    Text(song.author)
                                        .font(.system(size: 11))
                                        .foregroundColor(KTV.dim)
                                        .lineLimit(1)
                                        .frame(maxWidth: 96, alignment: .leading)
                                    Text("｜")
                                        .font(.system(size: 10))
                                        .foregroundColor(.white.opacity(0.18))
                                    Text(song.duration)
                                        .font(.system(size: 10, design: .monospaced))
                                        .foregroundColor(.white.opacity(0.3))
                                }
                                .padding(.leading, 20)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 6)
                            .padding(.horizontal, 8)
                            .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.02)))
                            .contentShape(Rectangle())
                            .onTapGesture { onPick(song) }
                        }
                    }
                }
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.035)))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.white.opacity(0.06), lineWidth: 1))
    }
}

// MARK: - 歌星页

struct SingerView: View {
    var onRun: (String) -> Void

    @State private var tab = SingerData.tabs[0]
    @State private var jumpLetter = "A"
    @State private var jumpTick = UUID()

    @Environment(\.horizontalSizeClass) private var hSize
    private var compact: Bool { hSize == .compact }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: -8) {
                    ForEach(SingerData.tabs, id: \.self) { item in
                        Button { tab = item } label: {
                            Text(item)
                                .font(.system(size: compact ? 12 : 14, weight: tab == item ? .semibold : .regular))
                                .foregroundColor(tab == item ? .white : .white.opacity(0.6))
                                .frame(width: compact ? 86 : 116, height: 38)
                                .background(
                                    Group {
                                        if tab == item {
                                            SlantShape().fill(KTV.accent)
                                        } else {
                                            SlantShape().fill(Color.white.opacity(0.05))
                                        }
                                    }
                                )
                        }
                        .buttonStyle(KTVTapStyle())
                    }
                }
                .padding(.horizontal, 16)
            }
            .padding(.top, 14)

            HStack(spacing: 0) {
                ForEach(SingerData.letters, id: \.self) { letter in
                    Button {
                        jumpLetter = letter
                        jumpTick = UUID()
                    } label: {
                        Text(letter)
                            .font(.system(size: compact ? 9 : 12, weight: .medium))
                            .foregroundColor(.white.opacity(0.55))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                    }
                    .buttonStyle(KTVTapStyle())
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 4)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: compact ? 132 : 156), spacing: 12)], spacing: 12) {
                        ForEach(SingerData.list(tab: tab)) { s in
                            Button { onRun(s.name) } label: {
                                HStack(spacing: 10) {
                                    Circle()
                                        .fill(KTV.cardHi)
                                        .frame(width: 38, height: 38)
                                        .overlay(
                                            Text(String(s.name.prefix(1)))
                                                .font(.system(size: 15, weight: .bold))
                                                .foregroundColor(.white.opacity(0.8))
                                        )
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(s.name)
                                            .font(.system(size: 14, weight: .medium))
                                            .foregroundColor(.white)
                                            .lineLimit(1)
                                        Text(s.group)
                                            .font(.system(size: 10))
                                            .foregroundColor(KTV.dim)
                                            .lineLimit(1)
                                    }
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 9)
                                .background(Capsule().fill(Color.white.opacity(0.06)))
                            }
                            .buttonStyle(KTVTapStyle())
                            .id(s.name)
                        }
                    }
                    .padding(.horizontal, compact ? 12 : 20)
                    .padding(.bottom, 20)
                }
                .onChange(of: jumpTick) { _ in
                    if let first = SingerData.list(tab: tab).first(where: { $0.letter == jumpLetter }) {
                        withAnimation(.easeInOut(duration: 0.25)) {
                            proxy.scrollTo(first.name, anchor: .top)
                        }
                    }
                }
            }
        }
        .background(KTVBackdrop())
    }
}

// MARK: - 分类页

@MainActor
struct CategoryView: View {
    var onPick: (Song) -> Void

    @State private var selected = CategoryState.shared.selected
    @State private var asGrid = false

    private var keyword: String {
        CategoryData.items.first(where: { $0.title == selected })?.keyword ?? CategoryData.items[0].keyword
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(CategoryData.items) { item in
                        Button {
                            selected = item.title
                            CategoryState.shared.selected = item.title
                        } label: {
                            Text(item.title)
                                .font(.system(size: 13, weight: selected == item.title ? .semibold : .regular))
                                .padding(.horizontal, 15)
                                .padding(.vertical, 8)
                                .background(
                                    Group {
                                        if selected == item.title {
                                            Capsule().fill(KTV.accent)
                                        } else {
                                            Capsule().fill(Color.white.opacity(0.07))
                                        }
                                    }
                                )
                                .foregroundColor(selected == item.title ? .white : .white.opacity(0.7))
                        }
                        .buttonStyle(KTVTapStyle())
                    }
                }
                .padding(.horizontal, 20)
            }
            .padding(.vertical, 14)

            CategoryListPane(keyword: keyword, asGrid: $asGrid, onPick: onPick)
        }
        .background(KTVBackdrop())
    }
}

/// 一个分类的歌：数据放在 FeedRegistry 里，切板块回来还是同一份，不重建、不重搜；
/// 只有下拉刷新才 force 重新取一遍。
@MainActor
private struct CategoryListPane: View {
    let keyword: String
    @Binding var asGrid: Bool
    var onPick: (Song) -> Void

    @ObservedObject private var feed: FeedModel
    @EnvironmentObject var store: QueueStore

    init(keyword: String, asGrid: Binding<Bool>, onPick: @escaping (Song) -> Void) {
        self.keyword = keyword
        self._asGrid = asGrid
        self.onPick = onPick
        self._feed = ObservedObject(wrappedValue: FeedRegistry.shared.model("cat:" + keyword))
    }

    var body: some View {
        Group {
            HStack(spacing: 8) {
                Text("歌曲")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(.white)
                Text(feed.isLoading ? "加载中…" : "\(feed.songs.count) 首")
                    .font(.system(size: 11))
                    .foregroundColor(KTV.dim)
                Spacer()

                if !feed.songs.isEmpty {
                    PlayAllButton(count: feed.songs.count) {
                        store.playAll(feed.songs)
                    }
                }

                HStack(spacing: 10) {
                    Button { asGrid = false } label: {
                        Image(systemName: "list.bullet")
                            .font(.system(size: 15))
                            .foregroundColor(asGrid ? .white.opacity(0.32) : .white.opacity(0.85))
                    }
                    .buttonStyle(KTVTapStyle())
                    Button { asGrid = true } label: {
                        Image(systemName: "square.grid.2x2")
                            .font(.system(size: 14))
                            .foregroundColor(asGrid ? .white.opacity(0.85) : .white.opacity(0.32))
                    }
                    .buttonStyle(KTVTapStyle())
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(KTV.card)
                .cornerRadius(8)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 8)

            ScrollView {
                VStack(spacing: 0) {
                    PullRefreshAnchor(isBusy: { feed.isLoading },
                                      failed: { feed.errorText != nil },
                                      onRefresh: { feed.refresh() })
                    if feed.songs.isEmpty {
                        Text(feed.isLoading ? "正在加载…" : (feed.errorText ?? "这个分类暂时没取到歌"))
                            .font(.system(size: 14))
                            .foregroundColor(KTV.dim)
                            .frame(maxWidth: .infinity)
                            .padding(.top, 100)
                    } else if asGrid {
                        SongGrid(songs: feed.songs, onPick: onPick, onLoadMore: { feed.loadMore() })
                            .padding(.horizontal, 20)
                    } else {
                        VStack(spacing: 0) {
                            ForEach(Array(feed.songs.enumerated()), id: \.element.id) { idx, song in
                                SongRow(index: idx + 1, song: song) { onPick(song) }
                                    .onAppear {
                                        if song.id == feed.songs.last?.id { feed.loadMore() }
                                    }
                            }
                        }
                        .padding(.horizontal, 16)
                    }
                }
            }
            .pullRefreshBadge()
            .padding(.bottom, 12)
        }
        .onAppear {
            if !feed.hasRun { feed.run(keyword, type: 2) }
        }
    }
}

// MARK: - 歌单页

struct PlaylistView: View {
    var onRun: (String) -> Void

    @Environment(\.horizontalSizeClass) private var hSize
    private var compact: Bool { hSize == .compact }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("歌单广场")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(.white)

                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: compact ? 10 : 14), count: compact ? 2 : 5), spacing: compact ? 14 : 18) {
                    ForEach(PlaylistData.items) { item in
                        Button { onRun(item.keyword) } label: {
                            VStack(alignment: .leading, spacing: 7) {
                                ZStack(alignment: .bottomLeading) {
                                    Color.clear
                                    Image(item.cover)
                                        .resizable()
                                        .scaledToFill()
                                    LinearGradient(colors: [Color.black.opacity(0.62), Color.clear],
                                                   startPoint: .bottom, endPoint: .top)
                                        .frame(height: 66)
                                        .frame(maxHeight: .infinity, alignment: .bottom)
                                    HStack(spacing: 4) {
                                        Image(systemName: "music.note")
                                            .font(.system(size: 7, weight: .bold))
                                        Text("随心K")
                                            .font(.system(size: 9, weight: .medium))
                                    }
                                    .foregroundColor(.white.opacity(0.92))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 3)
                                    .background(Capsule().fill(Color.black.opacity(0.32)))
                                    .padding(8)
                                }
                                .aspectRatio(1, contentMode: .fit)
                                .clipped()
                                .clipShape(RoundedRectangle(cornerRadius: 9))
                                .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color.white.opacity(0.06), lineWidth: 1))

                                Text(item.title)
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundColor(.white)
                                    .lineLimit(1)

                                HStack(spacing: 5) {
                                    ForEach(0..<min(2, item.tags.count), id: \.self) { idx in
                                        Text(item.tags[idx])
                                            .font(.system(size: 9))
                                            .lineLimit(1)
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 2)
                                            .background(
                                                RoundedRectangle(cornerRadius: 3)
                                                    .fill(idx == 0 ? Color(red: 1.0, green: 0.55, blue: 0.22).opacity(0.16)
                                                                   : Color(red: 0.62, green: 0.45, blue: 1.0).opacity(0.18))
                                            )
                                            .foregroundColor(idx == 0 ? Color(red: 1.0, green: 0.66, blue: 0.38)
                                                                      : Color(red: 0.74, green: 0.62, blue: 1.0))
                                    }
                                }
                            }
                        }
                        .buttonStyle(KTVTapStyle())
                    }
                }
            }
            .padding(.horizontal, compact ? 14 : 20)
            .padding(.vertical, 18)
        }
        .background(KTVBackdrop())
    }
}

// MARK: - 我的页

struct MineView: View {
    @EnvironmentObject var lib: LibraryStore
    @EnvironmentObject var store: QueueStore
    var onPick: (Song) -> Void

    @Environment(\.horizontalSizeClass) private var hSize
    private var compact: Bool { hSize == .compact }

    private let tabs = ["收藏", "最近唱过"]
    @State private var tab = 0

    private var songs: [Song] {
        tab == 0 ? lib.favorites : lib.history
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                ForEach(0..<tabs.count, id: \.self) { i in
                    Button { tab = i } label: {
                        Text(tabs[i])
                            .font(.system(size: 13, weight: tab == i ? .semibold : .regular))
                            .padding(.horizontal, 18)
                            .padding(.vertical, 8)
                            .background(
                                Group {
                                    if tab == i {
                                        RoundedRectangle(cornerRadius: 6).fill(KTV.accent)
                                    } else {
                                        RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.06))
                                    }
                                }
                            )
                            .foregroundColor(tab == i ? .white : .white.opacity(0.65))
                    }
                    .buttonStyle(KTVTapStyle())
                }
                Spacer()
                Button(tab == 0 ? "清空收藏" : "清空记录") {
                    if tab == 0 { lib.clearFavorites() } else { lib.clearHistory() }
                }
                .font(.system(size: 12))
                .foregroundColor(.white.opacity(0.45))
                .buttonStyle(KTVTapStyle())
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)

            HStack(spacing: 10) {
                Text("歌曲（\(songs.count)）")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(.white)
                Spacer()
                if !songs.isEmpty {
                    PlayAllButton(count: songs.count) {
                        store.playAll(songs)
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 10)

            ScrollView {
                VStack(spacing: 0) {
                    // 本机数据（收藏/最近唱过）：下拉只重读一遍，不发请求
                    PullRefreshAnchor(isBusy: { false }, failed: { false }, onRefresh: { })
                if songs.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: tab == 0 ? "heart" : "clock")
                            .font(.system(size: 34))
                            .foregroundColor(.white.opacity(0.18))
                        Text(tab == 0 ? "还没有收藏的歌" : "唱过的歌会自动记在这里")
                            .font(.system(size: 13))
                            .foregroundColor(KTV.dim)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 110)
                } else {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: compact ? 2 : 5), spacing: 10) {
                        ForEach(Array(songs.enumerated()), id: \.element.bvid) { _, song in
                            SongTextCard(song: song,
                                         isFavorite: lib.isFavorite(song),
                                         onPick: { onPick(song) },
                                         onHeart: { lib.toggleFavorite(song) })
                        }
                    }
                    .padding(.horizontal, compact ? 12 : 20)
                    .padding(.bottom, 16)
                }
                }
            }
            .pullRefreshBadge()
        }
        .background(KTVBackdrop())
    }
}

struct SongTextCard: View {
    let song: Song
    let isFavorite: Bool
    var onPick: () -> Void
    var onHeart: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Text(song.title)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(.white)
                    .lineLimit(1)
                Text("\(song.author)  |  \(song.duration)")
                    .font(.system(size: 11))
                    .foregroundColor(KTV.dim)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Button(action: onHeart) {
                Image(systemName: isFavorite ? "heart.fill" : "heart")
                    .font(.system(size: 15))
                    .foregroundColor(isFavorite ? KTV.accentFlat : .white.opacity(0.28))
            }
            .buttonStyle(KTVTapStyle())
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 11)
        .background(RoundedRectangle(cornerRadius: 7).fill(Color.white.opacity(0.05)))
        .contentShape(Rectangle())
        .onTapGesture { onPick() }
    }
}

