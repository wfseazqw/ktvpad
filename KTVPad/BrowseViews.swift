import SwiftUI

// MARK: - 配色

enum KTV {
    static let bg = Color(red: 0.055, green: 0.062, blue: 0.092)
    static let panel = Color(red: 0.085, green: 0.094, blue: 0.13)
    static let card = Color(red: 0.125, green: 0.135, blue: 0.18)
    static let cardHi = Color(red: 0.17, green: 0.18, blue: 0.235)
    static let dim = Color.white.opacity(0.45)
    static let accent = LinearGradient(
        colors: [Color(red: 1.0, green: 0.58, blue: 0.24), Color(red: 0.95, green: 0.30, blue: 0.50)],
        startPoint: .leading, endPoint: .trailing)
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

// MARK: - 歌曲方块

struct SongTile: View {
    let song: Song
    var onPick: () -> Void
    var onTop: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ZStack(alignment: .bottomTrailing) {
                CoverImage(urlString: song.cover)
                    .frame(height: 104)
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
        .onLongPressGesture(minimumDuration: 0.5) { onTop?() }
    }
}

struct SongGrid: View {
    let songs: [Song]
    var onPick: (Song) -> Void
    var onTop: ((Song) -> Void)? = nil
    var onLoadMore: (() -> Void)? = nil

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 14)], spacing: 16) {
            ForEach(songs) { song in
                SongTile(song: song, onPick: { onPick(song) }, onTop: { onTop?(song) })
                    .onAppear {
                        if song.id == songs.last?.id { onLoadMore?() }
                    }
            }
        }
    }
}

// MARK: - 搜索结果页

struct FeedResultView: View {
    @ObservedObject var feed: FeedModel
    var onBack: () -> Void
    var onPick: (Song) -> Void
    var onTop: (Song) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Button(action: onBack) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 15, weight: .semibold))
                        .frame(width: 34, height: 34)
                        .background(KTV.card)
                        .foregroundColor(.white)
                        .cornerRadius(9)
                }
                .buttonStyle(.plain)

                Text(feed.keyword)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(.white)
                    .lineLimit(1)

                Text("轻点加入已点 · 长按顶到下一首")
                    .font(.system(size: 11))
                    .foregroundColor(KTV.dim)

                Spacer()

                if feed.isLoading {
                    Text("搜索中…")
                        .font(.system(size: 12))
                        .foregroundColor(KTV.dim)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)

            ScrollView {
                if feed.songs.isEmpty && !feed.isLoading {
                    VStack(spacing: 10) {
                        Image(systemName: "music.mic")
                            .font(.system(size: 40))
                            .foregroundColor(.white.opacity(0.2))
                        Text(feed.errorText ?? "没有结果")
                            .font(.system(size: 15))
                            .foregroundColor(KTV.dim)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 120)
                } else {
                    SongGrid(songs: feed.songs, onPick: onPick, onTop: onTop) {
                        feed.loadMore()
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 20)
                }
            }
        }
        .background(KTV.bg)
    }
}

// MARK: - 推荐页

struct RecommendView: View {
    var onRun: (String) -> Void
    var onPick: (Song) -> Void

    private let banners: [(String, String, String, [Color])] = [
        ("团建必点", "一开嗓就能把气氛拉起来的歌", "聚会",
         [Color(red: 0.13, green: 0.24, blue: 0.68), Color(red: 0.55, green: 0.20, blue: 0.62)]),
        ("经典老歌", "爸妈都会哼的那一批", "经典老歌",
         [Color(red: 0.55, green: 0.18, blue: 0.20), Color(red: 0.20, green: 0.22, blue: 0.48)]),
        ("粤语金曲", "港乐现场感，一唱就有味道", "粤语",
         [Color(red: 0.10, green: 0.36, blue: 0.40), Color(red: 0.16, green: 0.22, blue: 0.42)])
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 16) {
                        ForEach(banners.indices, id: \.self) { i in
                            BannerCard(title: banners[i].0,
                                       subtitle: banners[i].1,
                                       colors: banners[i].3) { onRun(banners[i].2) }
                        }
                    }
                    .padding(.horizontal, 20)
                }

                RankBlock(title: "本周热门伴奏", keyword: "热门伴奏", onPick: onPick)
                RankBlock(title: "新歌速递", keyword: "新歌 伴奏", onPick: onPick)
            }
            .padding(.vertical, 18)
            .padding(.bottom, 10)
        }
        .background(KTV.bg)
    }
}

struct BannerCard: View {
    let title: String
    let subtitle: String
    let colors: [Color]
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack(alignment: .bottomLeading) {
                LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
                VStack(alignment: .leading, spacing: 6) {
                    Text(title)
                        .font(.system(size: 26, weight: .heavy))
                        .foregroundColor(.white)
                    Text(subtitle)
                        .font(.system(size: 12))
                        .foregroundColor(.white.opacity(0.85))
                }
                .padding(18)
            }
            .frame(width: 400, height: 158)
            .clipShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
    }
}

struct RankBlock: View {
    let title: String
    let keyword: String
    var onPick: (Song) -> Void

    @StateObject private var feed = FeedModel()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                ZStack(alignment: .bottomLeading) {
                    LinearGradient(colors: [Color(red: 0.62, green: 0.12, blue: 0.30),
                                            Color(red: 0.20, green: 0.16, blue: 0.45)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title)
                            .font(.system(size: 17, weight: .bold))
                            .foregroundColor(.white)
                        Text("HOT LIST")
                            .font(.system(size: 9, weight: .medium))
                            .foregroundColor(.white.opacity(0.7))
                    }
                    .padding(12)
                }
                .frame(width: 132, height: 96)
                .clipShape(RoundedRectangle(cornerRadius: 9))

                VStack(spacing: 0) {
                    if feed.songs.isEmpty {
                        Text(feed.isLoading ? "榜单加载中…" : (feed.errorText ?? "暂无数据"))
                            .font(.system(size: 13))
                            .foregroundColor(KTV.dim)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        ForEach(Array(feed.songs.prefix(3).enumerated()), id: \.element.id) { idx, song in
                            RankRow(index: idx + 1, song: song) { onPick(song) }
                        }
                    }
                }
                .frame(height: 96)
            }
            .padding(.horizontal, 20)

            if feed.songs.count > 3 {
                HStack(spacing: 0) {
                    VStack(spacing: 0) {
                        ForEach(Array(feed.songs.dropFirst(3).prefix(3).enumerated()), id: \.element.id) { idx, song in
                            RankRow(index: idx + 4, song: song) { onPick(song) }
                        }
                    }
                    if feed.songs.count > 6 {
                        VStack(spacing: 0) {
                            ForEach(Array(feed.songs.dropFirst(6).prefix(3).enumerated()), id: \.element.id) { idx, song in
                                RankRow(index: idx + 7, song: song) { onPick(song) }
                            }
                        }
                    }
                }
                .padding(.horizontal, 20)
            }
        }
        .onAppear {
            if !feed.hasRun { feed.run(keyword, type: 2) }
        }
    }
}

struct RankRow: View {
    let index: Int
    let song: Song
    var onTap: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Text(String(format: "%02d", index))
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .foregroundColor(index <= 3 ? Color(red: 1.0, green: 0.6, blue: 0.3) : KTV.dim)
                .frame(width: 22, alignment: .leading)

            Text(song.title)
                .font(.system(size: 13))
                .foregroundColor(.white.opacity(0.9))
                .lineLimit(1)

            Spacer(minLength: 6)

            Text(song.author)
                .font(.system(size: 11))
                .foregroundColor(KTV.dim)
                .lineLimit(1)
                .frame(maxWidth: 96, alignment: .trailing)
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 6)
        .contentShape(Rectangle())
        .onTapGesture { onTap() }
    }
}

// MARK: - 歌星页

struct SingerView: View {
    var onRun: (String) -> Void

    private let singers = ["周杰伦", "林俊杰", "陈奕迅", "张学友", "刘德华", "邓紫棋",
                           "薛之谦", "李荣浩", "毛不易", "周深", "张碧晨", "汪苏泷",
                           "孙燕姿", "王菲", "五月天", "Beyond", "凤凰传奇", "韩红",
                           "张信哲", "任贤齐", "张韶涵", "梁静茹", "S.H.E", "刀郎",
                           "李克勤", "谭咏麟", "腾格尔", "杨钰莹", "许巍", "朴树"]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("点歌手，直接搜他的伴奏")
                    .font(.system(size: 12))
                    .foregroundColor(KTV.dim)
                    .padding(.horizontal, 20)

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 118), spacing: 12)], spacing: 12) {
                    ForEach(singers, id: \.self) { name in
                        Button { onRun(name) } label: {
                            VStack(spacing: 8) {
                                Circle()
                                    .fill(KTV.cardHi)
                                    .frame(width: 46, height: 46)
                                    .overlay(
                                        Text(String(name.prefix(1)))
                                            .font(.system(size: 18, weight: .bold))
                                            .foregroundColor(.white.opacity(0.85))
                                    )
                                Text(name)
                                    .font(.system(size: 13))
                                    .foregroundColor(.white.opacity(0.9))
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(KTV.card)
                            .cornerRadius(10)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 20)
            }
            .padding(.vertical, 18)
            .padding(.bottom, 20)
        }
        .background(KTV.bg)
    }
}

// MARK: - 分类页

struct CategoryView: View {
    var onRun: (String) -> Void

    private let groups: [(String, [String])] = [
        ("语种", ["国语", "粤语", "闽南语", "英文", "日语", "韩语"]),
        ("年代", ["80年代", "90年代", "00年代", "10年代", "2025新歌"]),
        ("风格", ["流行", "经典老歌", "民歌", "摇滚", "伤感", "欢快", "戏曲"]),
        ("场合", ["聚会", "生日", "婚礼", "校园", "励志", "儿歌"])
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                ForEach(groups, id: \.0) { group in
                    VStack(alignment: .leading, spacing: 10) {
                        Text(group.0)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(.white)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 10)], spacing: 10) {
                            ForEach(group.1, id: \.self) { item in
                                Button { onRun(item) } label: {
                                    Text(item)
                                        .font(.system(size: 13))
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 11)
                                        .background(KTV.card)
                                        .foregroundColor(.white.opacity(0.88))
                                        .cornerRadius(9)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 18)
        }
        .background(KTV.bg)
    }
}

// MARK: - 歌单页

struct PlaylistView: View {
    @EnvironmentObject var lib: LibraryStore
    var onPick: (Song) -> Void
    var onTop: (Song) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                SectionBlock(title: "我的收藏", count: lib.favorites.count, empty: "还没收藏歌。底部控制条点小心心就能收藏") {
                    SongGrid(songs: lib.favorites, onPick: onPick, onTop: onTop)
                }
                SectionBlock(title: "最近唱过", count: lib.history.count, empty: "唱过的歌会自动记在这里") {
                    SongGrid(songs: lib.history, onPick: onPick, onTop: onTop)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 18)
        }
        .background(KTV.bg)
    }
}

struct SectionBlock<Content: View>: View {
    let title: String
    let count: Int
    let empty: String
    let content: Content

    init(title: String, count: Int, empty: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.count = count
        self.empty = empty
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text(title)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(.white)
                Text("\(count) 首")
                    .font(.system(size: 12))
                    .foregroundColor(KTV.dim)
            }
            if count == 0 {
                Text(empty)
                    .font(.system(size: 13))
                    .foregroundColor(KTV.dim)
                    .padding(.vertical, 8)
            } else {
                content
            }
        }
    }
}

// MARK: - 我的

struct MineView: View {
    @EnvironmentObject var store: QueueStore
    @EnvironmentObject var lib: LibraryStore

    private let seconds = [10, 15, 30, 60, 90, 0]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("无操作自动全屏")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(.white)
                    HStack(spacing: 10) {
                        ForEach(seconds, id: \.self) { s in
                            Button {
                                store.autoFullscreenSeconds = s
                            } label: {
                                Text(s == 0 ? "关闭" : "\(s) 秒")
                                    .font(.system(size: 13))
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 9)
                                    .background(
                                        Group {
                                            if store.autoFullscreenSeconds == s {
                                                RoundedRectangle(cornerRadius: 8).fill(KTV.accent)
                                            } else {
                                                RoundedRectangle(cornerRadius: 8).fill(KTV.card)
                                            }
                                        }
                                    )
                                    .foregroundColor(.white)
                                    .cornerRadius(8)
                            }
                            .buttonStyle(.plain)
                        }
                        Spacer()
                    }
                    Text("到时间没碰屏幕就自动进全屏；碰一下屏幕就退回点歌界面，歌不停。")
                        .font(.system(size: 11))
                        .foregroundColor(KTV.dim)
                }

                VStack(alignment: .leading, spacing: 10) {
                    Text("数据")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(.white)
                    HStack(spacing: 10) {
                        Button("清空收藏") { lib.clearFavorites() }
                            .buttonStyle(MiniButton())
                        Button("清空最近唱过") { lib.clearHistory() }
                            .buttonStyle(MiniButton())
                        Button("清空已点") { store.clearPending() }
                            .buttonStyle(MiniButton())
                    }
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("关于")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(.white)
                    Text("点歌台 1.1 · 歌源 B 站（搜索公开结果，不登录、不下载）")
                        .font(.system(size: 12))
                        .foregroundColor(KTV.dim)
                    Text("升调降调（不改速度）还没做，留到下一版。")
                        .font(.system(size: 12))
                        .foregroundColor(KTV.dim)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 18)
        }
        .background(KTV.bg)
    }
}

struct MiniButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13))
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(KTV.card)
            .foregroundColor(.white.opacity(0.85))
            .cornerRadius(8)
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}
