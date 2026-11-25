import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var store: QueueStore
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var lib = LibraryStore.shared

    private let sections = ["播放设置", "全屏", "提示", "数据", "关于"]
    @State private var section = 0

    @Environment(\.horizontalSizeClass) private var hSize
    private var compact: Bool { hSize == .compact }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundColor(.white.opacity(0.85))
                }
                .buttonStyle(.plain)
                Text("设置")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundColor(.white)
                Spacer()
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)

            Rectangle().fill(Color.white.opacity(0.07)).frame(height: 1)

            if compact {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(0..<sections.count, id: \.self) { i in
                            Button {
                                section = i
                            } label: {
                                Text(sections[i])
                                    .font(.system(size: 13, weight: section == i ? .semibold : .regular))
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 7)
                                    .background(
                                        Group {
                                            if section == i {
                                                Capsule().fill(KTV.accent)
                                            } else {
                                                Capsule().fill(Color.white.opacity(0.06))
                                            }
                                        }
                                    )
                                    .foregroundColor(section == i ? .white : .white.opacity(0.6))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                }

                Rectangle().fill(Color.white.opacity(0.07)).frame(height: 1)

                ScrollView {
                    sectionContent
                        .padding(.horizontal, 16)
                        .padding(.vertical, 18)
                }
            } else {
                HStack(spacing: 0) {
                    VStack(alignment: .trailing, spacing: 4) {
                        ForEach(0..<sections.count, id: \.self) { i in
                            Button {
                                section = i
                            } label: {
                                HStack(spacing: 10) {
                                    Spacer(minLength: 0)
                                    Text(sections[i])
                                        .font(.system(size: 15, weight: section == i ? .semibold : .regular))
                                        .foregroundColor(section == i ? .white : .white.opacity(0.55))
                                    Circle()
                                        .fill(section == i ? KTV.accentFlat : Color.clear)
                                        .frame(width: 7, height: 7)
                                }
                                .padding(.vertical, 13)
                            }
                            .buttonStyle(.plain)
                        }
                        Spacer()
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 28)
                    .frame(width: 190)

                    Rectangle().fill(Color.white.opacity(0.07)).frame(width: 1)

                    ScrollView {
                        sectionContent
                            .padding(.horizontal, 26)
                            .padding(.vertical, 24)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(KTV.panel)
    }

    @ViewBuilder private var sectionContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(sections[section])
                .font(.system(size: 17, weight: .semibold))
                .foregroundColor(.white)
                .padding(.bottom, 14)

            Rectangle().fill(Color.white.opacity(0.07)).frame(height: 1)

            Group {
                switch section {
                case 0: playSection
                case 1: fullscreenSection
                case 2: promptSection
                case 3: dataSection
                default: aboutSection
                }
            }
        }
    }

    // MARK: - 播放设置

    private var playSection: some View {
        VStack(alignment: .leading, spacing: 18) {
            row("音量（启动时）", detail: "\(Int(store.startVolume * 100))%") {
                HStack(spacing: 10) {
                    Button { store.startVolume = max(0, store.startVolume - 0.1) } label: { minusBox }
                        .buttonStyle(.plain)
                    Button { store.startVolume = min(1, store.startVolume + 0.1) } label: { plusBox }
                        .buttonStyle(.plain)
                }
            }

            row("默认搜索类型", detail: "开 App 时搜索默认用哪个") {
                radios(["伴奏", "原唱", "不限"], selected: store.defaultSourceType) { store.defaultSourceType = $0 }
            }

            row("闲置播放", detail: "播完已点后自动接着播推荐") {
                Toggle("", isOn: $store.idlePlayEnabled)
                    .labelsHidden()
                    .toggleStyle(SwitchToggleStyle(tint: KTV.accentFlat))
            }

            Text("打开后，已点列表唱完不会停，会从热门伴奏里续几首接着放。")
                .font(.system(size: 11))
                .foregroundColor(KTV.dim)
        }
        .padding(.top, 16)
    }

    // MARK: - 全屏

    private var fullscreenSection: some View {
        VStack(alignment: .leading, spacing: 18) {
            row("自动进入全屏", detail: "不操作就自动进播放全屏") {
                Toggle("", isOn: Binding(
                    get: { store.autoFullscreenSeconds > 0 },
                    set: { store.autoFullscreenSeconds = $0 ? 30 : 0 }
                ))
                .labelsHidden()
                .toggleStyle(SwitchToggleStyle(tint: KTV.accentFlat))
            }

            row("等待秒数", detail: "\(store.autoFullscreenSeconds) 秒") {
                HStack(spacing: 10) {
                    Button { store.autoFullscreenSeconds = max(0, store.autoFullscreenSeconds - 10) } label: { minusBox }
                        .buttonStyle(.plain)
                    Button { store.autoFullscreenSeconds = min(300, store.autoFullscreenSeconds + 10) } label: { plusBox }
                        .buttonStyle(.plain)
                }
            }

            row("轻点退出全屏", detail: "碰一下屏幕就退回点歌界面") {
                Text("固定开启")
                    .font(.system(size: 12))
                    .foregroundColor(KTV.dim)
            }

            Text("全屏时歌不会停，只是把点歌界面藏起来。")
                .font(.system(size: 11))
                .foregroundColor(KTV.dim)
        }
        .padding(.top, 16)
    }

    // MARK: - 提示

    private var promptSection: some View {
        VStack(alignment: .leading, spacing: 18) {
            row("节目提示", detail: "全屏里轮流显示“正在唱”和“下一首”") {
                Toggle("", isOn: $store.promptEnabled)
                    .labelsHidden()
                    .toggleStyle(SwitchToggleStyle(tint: KTV.accentFlat))
            }

            row("轮换秒数", detail: "\(store.promptSeconds) 秒") {
                HStack(spacing: 10) {
                    Button { store.promptSeconds = max(5, store.promptSeconds - 5) } label: { minusBox }
                        .buttonStyle(.plain)
                    Button { store.promptSeconds = min(60, store.promptSeconds + 5) } label: { plusBox }
                        .buttonStyle(.plain)
                }
            }

            Text("提示用的是真实歌名：正在唱的那首，和已点里的下一首。")
                .font(.system(size: 11))
                .foregroundColor(KTV.dim)
        }
        .padding(.top, 16)
    }

    // MARK: - 数据

    private var dataSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            row("收藏", detail: "\(lib.favorites.count) 首") {
                Button("清空") { lib.clearFavorites() }
                    .font(.system(size: 12))
                    .foregroundColor(.white.opacity(0.6))
                    .buttonStyle(.plain)
            }
            row("最近唱过", detail: "\(lib.history.count) 首") {
                Button("清空") { lib.clearHistory() }
                    .font(.system(size: 12))
                    .foregroundColor(.white.opacity(0.6))
                    .buttonStyle(.plain)
            }
            row("已点列表", detail: "\(store.queue.count) 首") {
                Button("清空待唱") { store.clearPending() }
                    .font(.system(size: 12))
                    .foregroundColor(.white.opacity(0.6))
                    .buttonStyle(.plain)
            }
        }
        .padding(.top, 16)
    }

    // MARK: - 关于

    private var aboutSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            infoLine("版本", "1.4（build 6）")
            infoLine("歌源", "B 站公开搜索结果，不登录、不下载")
            infoLine("音源", "360P 视频，边下边播")
            infoLine("升降调", "±6 个半音；非原调时声音走第二路音轨")
            infoLine("原唱/伴唱", "去 B 站换一版接着唱，同一首歌两版都有才行")
            Text("这个 App 只用来自己练歌，歌都来自 B 站公开视频，没有内置曲库。")
                .font(.system(size: 11))
                .foregroundColor(KTV.dim)
                .padding(.top, 6)
        }
        .padding(.top, 16)
    }

    // MARK: - 小组件

    private func row<Content: View>(_ title: String, detail: String, @ViewBuilder trailing: () -> Content) -> some View {
        HStack(alignment: .center, spacing: compact ? 10 : 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 14))
                    .foregroundColor(.white.opacity(0.9))
                if !detail.isEmpty {
                    Text(detail)
                        .font(.system(size: compact ? 10 : 11))
                        .foregroundColor(KTV.dim)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 12)
            trailing()
        }
    }

    private func infoLine(_ key: String, _ value: String) -> some View {
        HStack(spacing: 12) {
            Text(key)
                .font(.system(size: 13))
                .foregroundColor(KTV.dim)
                .frame(width: 74, alignment: .leading)
            Text(value)
                .font(.system(size: 13))
                .foregroundColor(.white.opacity(0.85))
            Spacer()
        }
    }

    private func radios(_ items: [String], selected: Int, onPick: @escaping (Int) -> Void) -> some View {
        HStack(spacing: 16) {
            ForEach(0..<items.count, id: \.self) { i in
                Button { onPick(i) } label: {
                    HStack(spacing: 6) {
                        Circle()
                            .strokeBorder(selected == i ? KTV.accentFlat : Color.white.opacity(0.3),
                                          lineWidth: selected == i ? 4 : 1)
                            .frame(width: 15, height: 15)
                        Text(items[i])
                            .font(.system(size: 13))
                            .foregroundColor(selected == i ? .white : .white.opacity(0.6))
                    }
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var minusBox: some View {
        Text("－")
            .font(.system(size: 14, weight: .medium))
            .frame(width: 34, height: 30)
            .background(KTV.card)
            .foregroundColor(.white.opacity(0.8))
            .cornerRadius(6)
    }

    private var plusBox: some View {
        Text("＋")
            .font(.system(size: 14, weight: .medium))
            .frame(width: 34, height: 30)
            .background(KTV.card)
            .foregroundColor(.white.opacity(0.8))
            .cornerRadius(6)
    }
}
