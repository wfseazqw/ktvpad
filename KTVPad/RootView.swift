import SwiftUI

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

    @StateObject private var feed = FeedModel()
    @State private var tab: Tab = .recommend
    @State private var searchText = ""
    @State private var showSettings = false
    @State private var showQueue = false
    @State private var toast: String = ""
    @State private var idleCount = 0

    private let ticker = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        ZStack {
            HStack(spacing: 0) {
                SideNav(tab: $tab,
                        onSettings: { showSettings = true },
                        onClearQueue: { store.clearPending() }) { newTab in
                    feed.clear()
                    tab = newTab
                }
                .frame(width: 158)

                VStack(spacing: 0) {
                    TopBar(searchText: $searchText,
                           sourceType: Binding(get: { store.defaultSourceType },
                                               set: { store.defaultSourceType = $0 }),
                           feedActive: feed.hasRun,
                           onBack: { feed.clear() },
                           onSubmit: runSearch,
                           onTypeChange: { _ in
                               if feed.hasRun, !searchText.isEmpty { runSearch() }
                           },
                           onSettings: { showSettings = true })
                    Rectangle().fill(Color.white.opacity(0.06)).frame(height: 1)
                    content
                }
            }
            .background(KTV.bg)
            .overlay(alignment: .trailing) {
                if showQueue {
                    QueuePanel(onClose: { showQueue = false })
                        .frame(width: 296)
                        .transition(.move(edge: .trailing))
                        .shadow(color: .black.opacity(0.45), radius: 12, x: -4, y: 0)
                }
            }

            if let song = store.current, store.isFullscreenPlaying {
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
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !store.isFullscreenPlaying {
                PlayerBar(player: store.player, showQueue: $showQueue)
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
            if opening { toast = "" }
        }
        .onReceive(ticker) { _ in tick() }
        .fullScreenCover(isPresented: $showSettings) {
            SettingsView()
                .environmentObject(store)
                .preferredColorScheme(.dark)
        }
    }

    // MARK: - 内容区

    @ViewBuilder private var content: some View {
        if feed.hasRun {
            FeedResultView(feed: feed, onBack: { feed.clear() }, onPick: pick)
        } else {
            switch tab {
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
    }

    private func runSearch() {
        let kw = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !kw.isEmpty else { return }
        feed.run(kw, type: store.defaultSourceType)
    }

    private func runFromTab(_ keyword: String) {
        searchText = keyword
        feed.run(keyword, type: store.defaultSourceType)
    }

    private func pick(_ song: Song) {
        store.enqueue(song)
    }

    // MARK: - 闲置计时

    private func tick() {
        guard store.current != nil, !store.isFullscreenPlaying else { return }
        guard store.autoFullscreenSeconds > 0 else { return }
        idleCount += 1
        if idleCount >= store.autoFullscreenSeconds {
            idleCount = 0
            withAnimation(.easeInOut(duration: 0.25)) {
                store.isFullscreenPlaying = true
            }
        }
    }

    private func resetIdle() {
        idleCount = 0
    }
}

// MARK: - 左侧导航

private struct SideNav: View {
    @Binding var tab: Tab
    var onSettings: () -> Void
    var onClearQueue: () -> Void
    var onSelect: (Tab) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                Circle()
                    .fill(KTV.cardHi)
                    .frame(width: 42, height: 42)
                    .overlay(
                        Image(systemName: "music.mic")
                            .font(.system(size: 18))
                            .foregroundColor(KTV.dim)
                    )
                Text("点歌台")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(.white)
                Text("iPad KTV")
                    .font(.system(size: 10))
                    .foregroundColor(KTV.dim)

                Menu {
                    Button("设置") { onSettings() }
                    Button("清空已点") { onClearQueue() }
                } label: {
                    Text("···")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(.white.opacity(0.7))
                        .frame(width: 44, height: 24)
                        .background(Color.white.opacity(0.08))
                        .cornerRadius(5)
                }
                .padding(.top, 2)
            }
            .padding(.top, 20)
            .padding(.horizontal, 16)

            VStack(spacing: 6) {
                ForEach(Tab.allCases, id: \.self) { item in
                    Button {
                        onSelect(item)
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: item.icon)
                                .font(.system(size: 15))
                                .frame(width: 20)
                            Text(item.rawValue)
                                .font(.system(size: 14, weight: tab == item ? .semibold : .regular))
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 11)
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
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.top, 22)

            Spacer()

            Text("歌源：B 站")
                .font(.system(size: 10))
                .foregroundColor(.white.opacity(0.25))
                .padding(.horizontal, 16)
                .padding(.bottom, 14)
        }
        .frame(maxHeight: .infinity)
        .background(KTV.panel)
    }
}

// MARK: - 顶部搜索条

private struct TopBar: View {
    @Binding var searchText: String
    @Binding var sourceType: Int
    let feedActive: Bool
    var onBack: () -> Void
    var onSubmit: () -> Void
    var onTypeChange: (Int) -> Void
    var onSettings: () -> Void

    private let types = ["伴奏", "原唱", "不限"]

    var body: some View {
        HStack(spacing: 12) {
            if feedActive {
                Button(action: onBack) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 15, weight: .semibold))
                        .frame(width: 32, height: 32)
                        .foregroundColor(.white.opacity(0.8))
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 14))
                    .foregroundColor(KTV.dim)
                TextField("搜索歌曲、歌星", text: $searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 15))
                    .submitLabel(.search)
                    .onSubmit { onSubmit() }
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 14))
                            .foregroundColor(.white.opacity(0.3))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(KTV.card)
            .cornerRadius(9)

            HStack(spacing: 2) {
                ForEach(0..<types.count, id: \.self) { i in
                    Button {
                        guard sourceType != i else { return }
                        sourceType = i
                        onTypeChange(i)
                    } label: {
                        Text(types[i])
                            .font(.system(size: 12, weight: sourceType == i ? .semibold : .regular))
                            .padding(.horizontal, 11)
                            .padding(.vertical, 7)
                            .background(sourceType == i ? Color.white.opacity(0.14) : Color.clear)
                            .foregroundColor(sourceType == i ? .white : KTV.dim)
                            .cornerRadius(7)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(2)
            .background(KTV.card.opacity(0.7))
            .cornerRadius(9)

            Button(action: onSubmit) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 15, weight: .semibold))
                    .frame(width: 40, height: 36)
                    .background(KTV.accent)
                    .foregroundColor(.white)
                    .cornerRadius(9)
            }
            .buttonStyle(.plain)

            Button(action: onSettings) {
                Image(systemName: "gearshape")
                    .font(.system(size: 16))
                    .frame(width: 34, height: 34)
                    .foregroundColor(.white.opacity(0.7))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(KTV.panel)
    }
}

// MARK: - 右侧已点列表

private struct QueuePanel: View {
    @EnvironmentObject var store: QueueStore
    var onClose: () -> Void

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
                    .buttonStyle(.plain)
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(.white.opacity(0.5))
                }
                .buttonStyle(.plain)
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
                        ForEach(Array(store.queue.enumerated()), id: \.element.id) { idx, song in
                            QueueRow(index: idx, song: song, isCurrent: idx == store.currentIndex)
                        }
                    }
                    .padding(.bottom, 8)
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
                .buttonStyle(.plain)

                Button { store.remove(song) } label: {
                    Image(systemName: "minus.circle")
                        .font(.system(size: 13))
                        .foregroundColor(.white.opacity(0.32))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 7)
        .padding(.horizontal, 9)
        .background(RoundedRectangle(cornerRadius: 8)
            .fill(isCurrent ? Color.white.opacity(0.09) : Color.white.opacity(0.04)))
    }
}

// MARK: - 底部控制条

private struct PlayerBar: View {
    @EnvironmentObject var store: QueueStore
    @EnvironmentObject var lib: LibraryStore
    @ObservedObject var player: PlayerController
    @Binding var showQueue: Bool

    @State private var dragging = false
    @State private var dragValue: Double = 0

    var body: some View {
        VStack(spacing: 6) {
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
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundColor(KTV.dim)
                        .frame(width: 82, alignment: .trailing)
                }
                .padding(.horizontal, 16)

                HStack(spacing: 8) {
                    CoverImage(urlString: song.cover)
                        .frame(width: 88, height: 50)
                        .clipped()
                        .cornerRadius(6)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(song.title)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(.white)
                            .lineLimit(1)
                        Text(song.author)
                            .font(.system(size: 11))
                            .foregroundColor(KTV.dim)
                            .lineLimit(1)
                    }
                    .frame(width: 150, alignment: .leading)

                    Spacer(minLength: 4)

                    barButton(player.isPlaying ? "暂停" : "继续",
                              icon: player.isPlaying ? "pause.fill" : "play.fill") {
                        store.togglePlay()
                    }
                    barButton("重唱", icon: "arrow.counterclockwise") { store.restart() }
                    barButton("切歌", icon: "forward.end.fill") { store.playNext() }
                    barButton(player.isMuted ? "取消静音" : "静音",
                              icon: player.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill") {
                        store.toggleMute()
                    }
                    barButton("音－", icon: "speaker.wave.1.fill", width: 40) {
                        player.volumeDown()
                    }
                    barButton("音＋", icon: "speaker.wave.3.fill", width: 40) {
                        player.volumeUp()
                    }
                    barButton(lib.isFavorite(song) ? "已收藏" : "收藏",
                              icon: lib.isFavorite(song) ? "heart.fill" : "heart") {
                        lib.toggleFavorite(song)
                    }
                    barButton("已点 \(store.queue.count)", icon: "list.bullet") {
                        withAnimation(.easeInOut(duration: 0.2)) { showQueue.toggle() }
                    }
                    barButton("全屏", icon: "arrow.up.left.and.arrow.down.right") {
                        withAnimation(.easeInOut(duration: 0.25)) { store.isFullscreenPlaying = true }
                    }

                    Spacer(minLength: 4)
                }
                .padding(.horizontal, 16)
            } else {
                HStack {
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
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
            }
        }
        .padding(.vertical, 8)
        .background(KTV.panel.opacity(0.98).ignoresSafeArea(edges: .bottom))
    }

    private func barButton(_ title: String, icon: String, width: CGFloat = 50, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .medium))
                Text(title)
                    .font(.system(size: 10))
                    .lineLimit(1)
            }
            .foregroundColor(.white.opacity(0.85))
            .frame(width: width, height: 50)
            .background(KTV.card.opacity(0.55))
            .cornerRadius(8)
        }
        .buttonStyle(.plain)
    }

    private func timeText(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "00:00" }
        let s = Int(seconds)
        return String(format: "%02d:%02d", s / 60, s % 60)
    }
}
