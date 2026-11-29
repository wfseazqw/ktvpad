import SwiftUI
import UIKit

struct SettingsView: View {
    @EnvironmentObject var store: QueueStore
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var lib = LibraryStore.shared

    private let sections = ["模式", "播放设置", "全屏", "数据", "关于"]
    @State private var section = 0
    /// 进设置页时从右边滑进来
    @State private var entered = false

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
                .buttonStyle(KTVTapStyle())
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
                            .buttonStyle(KTVTapStyle())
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
                            .buttonStyle(KTVTapStyle())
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
        .ktvEdgeBack { dismiss() }
        .opacity(entered ? 1 : 0)
        .offset(x: entered ? 0 : 26)
        .onAppear {
            guard !entered else { return }
            if UIAccessibility.isReduceMotionEnabled {
                entered = true
            } else {
                withAnimation(.easeOut(duration: 0.26)) { entered = true }
            }
        }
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
                case 0: modeSection
                case 1: playSection
                case 2: fullscreenSection
                case 3: dataSection
                default: aboutSection
                }
            }
        }
    }

    // MARK: - 模式

    private var modeSection: some View {
        VStack(alignment: .leading, spacing: 18) {
            row("当前模式", detail: "点一下立刻换一套界面；切过去时另一边正在放的歌会先停下") {
                radios(["K 歌", "听歌"], selected: store.listenMode ? 1 : 0) { i in
                    store.listenMode = (i == 1)
                    // 换楼同理：按「自动播放」开关决定要不要在那边起播
                    if store.listenMode {
                        ListenStore.shared.autoPlayOnEntering()
                    } else {
                        store.autoPlayOnEntering()
                    }
                }
            }

            Text("K 歌模式：点歌、看画面、切伴奏、升降调，跟以前一样。\n听歌模式：另做的一套独立界面，只拉纯音频流，不出视频画面，也不带 K 歌那些控件；省流量，专门用来听歌。")
                .font(.system(size: KTV.fsBody))
                .foregroundColor(KTV.dim)
        }
        .padding(.top, 16)
    }

    // MARK: - 播放设置

    private var playSection: some View {
        VStack(alignment: .leading, spacing: 18) {
            row("音量（启动时）", detail: "\(Int(store.startVolume * 100))%") {
                HStack(spacing: 10) {
                    Button { store.startVolume = max(0, store.startVolume - 0.1) } label: { minusBox }
                        .buttonStyle(KTVTapStyle())
                    Button { store.startVolume = min(1, store.startVolume + 0.1) } label: { plusBox }
                        .buttonStyle(KTVTapStyle())
                }
            }

            row("默认搜索类型", detail: "开 App 时搜索默认用哪个") {
                radios(["伴奏", "原唱", "不限"], selected: store.defaultSourceType) { store.defaultSourceType = $0 }
            }

            row("进入板块自动播放", detail: "开着：进 K 歌就接着唱已点列表那首，进听歌就接着放上一次那首；关着：进去先停着，等你自己点") {
                Toggle("", isOn: $store.autoPlayOnLaunch)
                    .labelsHidden()
                    .toggleStyle(SwitchToggleStyle(tint: KTV.accentFlat))
            }

            row("真分离伴奏（默认）", detail: "切伴奏面板里的默认选项：开着用人声分离，关掉用人声消除") {
                Toggle("", isOn: $store.trueSeparation)
                    .labelsHidden()
                    .toggleStyle(SwitchToggleStyle(tint: KTV.accentFlat))
            }

            row("自动准备伴奏", detail: "开着：自动把已点列表里这次之后的三首先分离好，轮到它们时秒切；光听歌可以关掉") {
                Toggle("", isOn: $store.autoSeparate)
                    .labelsHidden()
                    .toggleStyle(SwitchToggleStyle(tint: KTV.accentFlat))
            }

            Text("第一次切伴奏会先下 28MB 的分离模型，之后离线可用；分离按 5 秒一段算，界面上会显示进度。这里只决定默认值——点“切伴奏”弹出的面板里，随时能改选人声消除（快，但会漏人声）或人声分离。\n“自动准备伴奏”只影响后台提前算：关掉以后不会偷偷跑分离，但仍然可以随时点“切伴奏”手动分离当前这首。")
                .font(.system(size: KTV.fsBody))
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
                        .buttonStyle(KTVTapStyle())
                    Button { store.autoFullscreenSeconds = min(300, store.autoFullscreenSeconds + 10) } label: { plusBox }
                        .buttonStyle(KTVTapStyle())
                }
            }

            row("轻点退出全屏", detail: "碰一下屏幕就退回点歌界面") {
                Text("固定开启")
                    .font(.system(size: 12))
                    .foregroundColor(KTV.dim)
            }

            Text("全屏时歌不会停，只是把点歌界面藏起来。")
                .font(.system(size: KTV.fsBody))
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
                    .buttonStyle(KTVTapStyle())
            }
            row("最近唱过", detail: "\(lib.history.count) 首") {
                Button("清空") { lib.clearHistory() }
                    .font(.system(size: 12))
                    .foregroundColor(.white.opacity(0.6))
                    .buttonStyle(KTVTapStyle())
            }
            row("已点列表", detail: "\(store.queue.count) 首") {
                Button("清空待唱") { store.clearPending() }
                    .font(.system(size: 12))
                    .foregroundColor(.white.opacity(0.6))
                    .buttonStyle(KTVTapStyle())
            }
        }
        .padding(.top, 16)
    }

    // MARK: - 关于

    /// 版本号直接读包里的 Info.plist，不写死：以后每次改版本号这里自动跟着变
    private var versionText: String {
        let info = Bundle.main.infoDictionary
        let ver = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(ver)（build \(build)）"
    }

    private var aboutSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            infoLine("版本", versionText)

            VStack(alignment: .leading, spacing: 6) {
                Text("版本说明")
                    .font(.system(size: 14))
                    .foregroundColor(.white.opacity(0.9))
                Text("这个 App 只用来自己练歌，没有内置曲库。K 歌和听歌是同一份安装包里的两套界面，顶部按钮随时能切。")
                    .font(.system(size: KTV.fsBody))
                    .foregroundColor(KTV.dim)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 8)

            VStack(alignment: .leading, spacing: 9) {
                Text("更新内容")
                    .font(.system(size: 14))
                    .foregroundColor(.white.opacity(0.9))
                changelog("1.12.57", "统一按压反馈、页面底色加层次；听歌换成金色系；关于页重写")
                changelog("1.12.56", "开屏动画整体放慢一倍")
                changelog("1.12.55", "开屏页加入场动画：两张模式卡左右滑入、轻微倾斜后回正")
                changelog("1.12.54", "开屏页重做：铺音乐背景图，标题与卡片重排版")
                changelog("1.12.53", "推荐页横幅改成连续缩放，停稳不再突然放大")
                changelog("1.12.52", "横滑不再带动竖滚；去掉调试用的测量条")
                changelog("1.12.51", "修 iPhone 横屏时横幅只剩上方一条能滑的问题")
            }
            .padding(.top, 8)

            // 1.12.46：扫码联系作者。图打包在 Assets 里（author_qr），黑底上套一层白底才扫得出来
            VStack(spacing: 10) {
                Text("扫码联系作者")
                    .font(.system(size: 13))
                    .foregroundColor(.white.opacity(0.85))
                Image("author_qr")
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: 160, height: 160)
                    .padding(10)
                    .background(Color.white)
                    .cornerRadius(10)
                Text("微信扫码，问题直接说")
                    .font(.system(size: KTV.fsAux))
                    .foregroundColor(KTV.dim)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 14)
        }
        .padding(.top, 16)
    }

    private func changelog(_ ver: String, _ note: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(ver)
                .font(.system(size: KTV.fsBody, weight: .semibold))
                .foregroundColor(KTV.goldFlat)
                .frame(width: 62, alignment: .leading)
            Text(note)
                .font(.system(size: KTV.fsBody))
                .foregroundColor(.white.opacity(0.72))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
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
                        .font(.system(size: KTV.fsBody))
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
                .buttonStyle(KTVTapStyle())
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
