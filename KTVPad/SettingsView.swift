import SwiftUI
import UIKit

struct SettingsView: View {
    @EnvironmentObject var store: QueueStore
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var lib = LibraryStore.shared
    /// 换音源后要立刻反映到这颗三选一上
    @ObservedObject private var listen = ListenStore.shared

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

            Text("K 歌模式：点歌、看画面、切伴奏、升降调。\n听歌模式：另做的一套独立界面，只拉纯音频流，不出视频画面，也不带 K 歌那些控件；省流量，专门用来听歌。")
                .font(.system(size: KTV.fsBody))
                .foregroundColor(KTV.dim)

            row("听歌模式 · 音乐源", detail: "换个曲库听歌：搜索、首页歌单、播放、歌词都跟着换，换的当下会把正在放的歌和播放列表清空") {
                radios(ListenSourceKind.allCases.map { $0.title },
                       selected: ListenSourceKind.allCases.firstIndex(of: ListenSource.current) ?? 0) { i in
                    let kind = ListenSourceKind.allCases[i]
                    guard kind != ListenSource.current else { return }
                    ListenSource.current = kind
                    ListenListCache.shared.clear()
                    ListenStore.shared.sourceChanged()
                }
            }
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

            row("自动播放", detail: "开着：进 K 歌就接着唱已点列表那首，进听歌就接着放上一次那首；关着：进去先停着，等你自己点") {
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

    /// 只取版本号，给“更新说明”旁边挂个标
    private var shortVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
    }

    private var aboutSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            infoLine("版本", versionText)

            // 只留“当前版本更新了什么”，旧的版本说明和更新列表都撤了
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 8) {
                    Text("更新说明")
                        .font(.system(size: 14))
                        .foregroundColor(.white.opacity(0.9))
                    Text(shortVersion)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(KTV.goldFlat)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(KTV.goldFlat.opacity(0.14)))
                }
                bullet("修掉播放页整页被撑宽、内容跑出屏幕：模糊封面（等比 fill 的图）不再参与布局，歌词框 / 进度条 / 循环按钮 / 底部 tab 都回到屏幕内；底部「首页 / 我的」也回来了")
                bullet("左缘右滑返回重新可靠：手势挂到整页外框上，从左边 44pt 内任意高度起步都接得住（原来是 24pt 透明条，容易被内容层抢走）")
                bullet("上下滑切歌更跟手：整列铺满触摸（空白处也能滑）、阈值 70→55pt、斜一点也认，过阈值当场切不再等松手")
                bullet("修掉左缘右滑返回“抖着往右走”：模糊背景和左缘手势层不再跟着整页偏移，拖动期间也不再逐帧改暗度，只挪内容那一层")
                bullet("听歌播放页整页支持上下滑切歌：页面上任何位置上滑切下一首、下滑切上一首（纵向过 70pt 才认，横滑仍是唱片/歌词来回切；展开歌词时面板那块留给歌词滚动）")
                bullet("网易云一次取到接口上限 100 条（原来 50），结果多的关键词列表直接翻倍；结果本来就少的关键词（如“热歌”全网只有几十条）不会再涨")
                bullet("修掉选酷我时一首歌都拿不到的问题：酷我取直链的接口改成 https（原来走的明文 http 被系统 ATS 拦了，逐首校验全部失败、整份列表被剔空）")
                bullet("酷我 / B 站一次取数加量：酷我一页 60 条、B 站连取 3 页约 60 条、网易 50 条，列表不再翻到底就没")
                bullet("新增「听歌模式 · 音乐源」：酷我 / 网易云 / B 站三选一，搜索、首页歌单、播放、歌词整条链路跟着换；换的当下正在放的歌和播放列表会清空")
                bullet("K 歌 ↔ 听歌换模式改成两页一起整屏平移（以前只有新页面从右边盖上来，看着不齐）")
                bullet("播放页没有歌时，“还没有在放的歌”改成居中；tab 栏上方那条多余的窄边去掉")
                bullet("底部「迷你播放条 + tab 栏」钉在屏幕最底部，首页 / 播放 / 我的三页位置完全一致")
                bullet("播放页整列按实际可用高度排布，不再超出屏幕被上下各摊一半（整页不再被拉伸）")
                bullet("歌词面板的底边往下延伸 55pt，展开整页歌词时下边不再空一条，面板也不会压到歌名")
                bullet("修掉从歌词页关回唱片页后黑胶唱片不再旋转的问题")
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

    private func bullet(_ note: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text("·")
                .font(.system(size: KTV.fsBody))
                .foregroundColor(KTV.goldFlat)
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
