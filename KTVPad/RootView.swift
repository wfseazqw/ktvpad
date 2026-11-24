import SwiftUI

struct RootView: View {
    @EnvironmentObject var store: QueueStore
    @StateObject private var search = SearchModel()
    @State private var showSettings = false
    @State private var idleCount = 0

    private let ticker = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        ZStack {
            HStack(spacing: 0) {
                LeftRail(search: search, showSettings: $showSettings)
                    .frame(width: 300)
                Divider().overlay(Color.white.opacity(0.08))
                ResultGrid(search: search, onPick: { store.enqueue($0) })
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                Divider().overlay(Color.white.opacity(0.08))
                QueuePanel()
                    .frame(width: 330)
            }

            if let song = store.current, store.isFullscreenPlaying {
                PlayerFullScreenView(song: song, player: store.player.player) {
                    store.isFullscreenPlaying = false
                    resetIdle()
                }
                .transition(.opacity)
            }
        }
        .background(Color(white: 0.07).ignoresSafeArea())
        .overlay(alignment: .bottom) {
            if !store.isFullscreenPlaying {
                BottomBar(player: store.player)
                    .padding(.horizontal, 14)
                    .padding(.bottom, 10)
            }
        }
        .simultaneousGesture(TapGesture().onEnded { resetIdle() })
        .onChange(of: search.keyword) { _ in resetIdle() }
        .onReceive(ticker) { _ in tick() }
        .sheet(isPresented: $showSettings) {
            SettingsView()
                .environmentObject(store)
        }
    }

    /// 无操作计时：到点自动进全屏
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

// MARK: - 左侧：搜索

private struct LeftRail: View {
    @ObservedObject var search: SearchModel
    @Binding var showSettings: Bool

    private let presets = ["伴奏", "KTV", "MV", "现场版", "粤语", "经典老歌"]

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 8) {
                Image(systemName: "music.note.list")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundColor(.pink)
                Text("点歌台")
                    .font(.system(size: 22, weight: .bold))
            }
            .padding(.top, 24)

            VStack(spacing: 10) {
                TextField("歌名、歌手、拼音首字母", text: $search.keyword)
                    .textFieldStyle(.plain)
                    .font(.system(size: 17))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .background(Color(white: 0.15))
                    .cornerRadius(10)
                    .onSubmit { search.search(reset: true) }
                    .submitLabel(.search)

                Button {
                    search.search(reset: true)
                } label: {
                    Text(search.isLoading ? "搜索中…" : "搜 索")
                        .font(.system(size: 17, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(Color.pink.opacity(search.isLoading ? 0.4 : 0.85))
                        .foregroundColor(.white)
                        .cornerRadius(10)
                }
                .disabled(search.isLoading)
            }

            VStack(alignment: .leading, spacing: 10) {
                Text("快捷关键词")
                    .font(.system(size: 13))
                    .foregroundColor(.white.opacity(0.5))
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 80), spacing: 8)], spacing: 8) {
                    ForEach(presets, id: \.self) { p in
                        Button {
                            search.keyword = p
                            search.search(reset: true)
                        } label: {
                            Text(p)
                                .font(.system(size: 14))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                                .background(Color(white: 0.16))
                                .foregroundColor(.white.opacity(0.85))
                                .cornerRadius(8)
                        }
                    }
                }
            }

            if let err = search.errorText {
                Text(err)
                    .font(.system(size: 13))
                    .foregroundColor(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer()

            Button {
                showSettings = true
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "gearshape")
                    Text("设置")
                }
                .font(.system(size: 15))
                .foregroundColor(.white.opacity(0.7))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 12)
            }
        }
        .padding(.horizontal, 20)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color(white: 0.09))
    }
}

// MARK: - 中间：结果

private struct ResultGrid: View {
    @ObservedObject var search: SearchModel
    var onPick: (Song) -> Void

    private let columns = [GridItem(.adaptive(minimum: 190), spacing: 14)]

    var body: some View {
        ScrollView {
            if search.results.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "music.mic")
                        .font(.system(size: 44))
                        .foregroundColor(.white.opacity(0.25))
                    Text(search.isLoading ? "正在搜索…" : "输入歌名或歌手，然后点搜索")
                        .font(.system(size: 16))
                        .foregroundColor(.white.opacity(0.45))
                    Text("提示：加“伴奏”两个字，更容易搜到纯伴奏的版本")
                        .font(.system(size: 13))
                        .foregroundColor(.white.opacity(0.3))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.top, 160)
            } else {
                LazyVGrid(columns: columns, spacing: 16) {
                    ForEach(search.results) { song in
                        SongCell(song: song) { onPick(song) }
                            .onAppear {
                                if song.id == search.results.last?.id {
                                    search.loadMore()
                                }
                            }
                    }
                }
                .padding(18)
            }
        }
        .background(Color(white: 0.07))
    }
}

private struct SongCell: View {
    let song: Song
    var onPick: () -> Void

    var body: some View {
        Button(action: onPick) {
            VStack(alignment: .leading, spacing: 8) {
                ZStack(alignment: .bottomTrailing) {
                    AsyncImage(url: URL(string: song.cover)) { phase in
                        if let image = phase.image {
                            image.resizable().aspectRatio(contentMode: .fill)
                        } else {
                            Color(white: 0.18)
                        }
                    }
                    .frame(height: 108)
                    .clipped()
                    .cornerRadius(10)

                    Text(song.duration)
                        .font(.system(size: 12, weight: .medium))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.black.opacity(0.6))
                        .foregroundColor(.white)
                        .cornerRadius(4)
                        .padding(6)
                }

                Text(song.title)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(.white)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(height: 38, alignment: .top)

                Text(song.author)
                    .font(.system(size: 12))
                    .foregroundColor(.white.opacity(0.45))
                    .lineLimit(1)
            }
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 右侧：已点

private struct QueuePanel: View {
    @EnvironmentObject var store: QueueStore

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("已点")
                    .font(.system(size: 18, weight: .semibold))
                Text("\(store.queue.count) 首")
                    .font(.system(size: 13))
                    .foregroundColor(.white.opacity(0.45))
                Spacer()
                if !store.queue.isEmpty {
                    Button("清空") { store.clearPending() }
                        .font(.system(size: 13))
                        .foregroundColor(.white.opacity(0.55))
                }
            }
            .padding(.top, 24)

            if store.queue.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "list.bullet")
                        .font(.system(size: 30))
                        .foregroundColor(.white.opacity(0.2))
                    Text("还没点歌")
                        .font(.system(size: 14))
                        .foregroundColor(.white.opacity(0.4))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(Array(store.queue.enumerated()), id: \.element.id) { idx, song in
                            QueueRow(index: idx, song: song, isCurrent: idx == store.currentIndex) {
                                store.remove(song)
                            }
                        }
                    }
                }
            }

            if !store.status.isEmpty {
                Text(store.status)
                    .font(.system(size: 12))
                    .foregroundColor(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 8)
            }
        }
        .padding(.horizontal, 16)
        .background(Color(white: 0.09))
    }
}

private struct QueueRow: View {
    let index: Int
    let song: Song
    let isCurrent: Bool
    var onDelete: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Text(isCurrent ? "唱" : "\(index + 1)")
                .font(.system(size: 12, weight: .bold))
                .foregroundColor(isCurrent ? .white : .white.opacity(0.5))
                .frame(width: 26, height: 26)
                .background(isCurrent ? Color.pink : Color(white: 0.18))
                .cornerRadius(13)

            VStack(alignment: .leading, spacing: 2) {
                Text(song.title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(.white)
                    .lineLimit(2)
                Text(song.author)
                    .font(.system(size: 11))
                    .foregroundColor(.white.opacity(0.4))
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            if !isCurrent {
                Button(action: onDelete) {
                    Image(systemName: "minus.circle")
                        .font(.system(size: 16))
                        .foregroundColor(.white.opacity(0.35))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(white: isCurrent ? 0.16 : 0.12)))
    }
}

// MARK: - 底部控制条

private struct BottomBar: View {
    @ObservedObject var player: PlayerController
    @EnvironmentObject var store: QueueStore
    @State private var dragging = false
    @State private var dragValue: Double = 0

    var body: some View {
        HStack(spacing: 14) {
            if let song = store.current {
                VStack(alignment: .leading, spacing: 3) {
                    Text(song.title)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(.white)
                        .lineLimit(1)
                    Text(player.duration > 0
                         ? "\(timeText(dragging ? dragValue : player.progress)) / \(timeText(player.duration))"
                         : "正在准备…")
                        .font(.system(size: 11))
                        .foregroundColor(.white.opacity(0.45))
                }
                .frame(width: 260, alignment: .leading)

                Slider(value: Binding(
                    get: { dragging ? dragValue : player.progress },
                    set: { if dragging { dragValue = $0 } }
                ), in: 0...(max(player.duration, 1))) { editing in
                    dragging = editing
                    if !editing { player.seek(to: dragValue) }
                }
                .tint(.pink)

                Button {
                    store.togglePlay()
                } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 20))
                        .frame(width: 44, height: 44)
                        .foregroundColor(.white)
                }
                .buttonStyle(.plain)

                Button {
                    store.playNext()
                } label: {
                    Image(systemName: "forward.end.fill")
                        .font(.system(size: 18))
                        .frame(width: 44, height: 44)
                        .foregroundColor(.white.opacity(0.9))
                }
                .buttonStyle(.plain)

                Button {
                    withAnimation(.easeInOut(duration: 0.25)) {
                        store.isFullscreenPlaying = true
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                        Text("全屏")
                    }
                    .font(.system(size: 14, weight: .medium))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(Color(white: 0.2))
                    .foregroundColor(.white)
                    .cornerRadius(9)
                }
                .buttonStyle(.plain)
            } else {
                Text("点一首歌开始唱")
                    .font(.system(size: 14))
                    .foregroundColor(.white.opacity(0.4))
                Spacer()
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color(white: 0.13)))
    }

    private func timeText(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "00:00" }
        let s = Int(seconds)
        return String(format: "%02d:%02d", s / 60, s % 60)
    }
}
