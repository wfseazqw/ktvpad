import SwiftUI
import UIKit

struct SettingsView: View {
    @EnvironmentObject var store: QueueStore
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var lib = LibraryStore.shared
    /// 换音源后要立刻反映到这颗三选一上
    @ObservedObject private var listen = ListenStore.shared

    private let sections = ["通用设置", "说明", "关于"]
    @State private var section = 0
    @State private var cacheText: String = ""
    @State private var cacheTip: String = ""
    /// 进设置页时从右边滑进来
    @State private var entered = false

    /// 横屏时左右两侧的留白（灵动岛那一块），从窗口安全区量
    @State private var sidePad: CGFloat = 0

    @Environment(\.horizontalSizeClass) private var hSize
    @Environment(\.verticalSizeClass) private var vSize
    private var compact: Bool { hSize == .compact }
    /// 横屏时高度只有 400 出头，横向放不下列表：直接用左边竖排那套
    private var wideLayout: Bool { !compact || vSize == .compact }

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
            .padding(.leading, 18 + sidePad)
            .padding(.trailing, 18 + sidePad)
            .padding(.vertical, 14)

            Rectangle().fill(Color.white.opacity(0.07)).frame(height: 1)

            if compact && vSize != .compact {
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
                    // 三个分区按钮贴左，跟标题、内容左边缘对齐
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                }

                Rectangle().fill(Color.white.opacity(0.07)).frame(height: 1)

                ScrollView {
                    sectionContent
                        .frame(maxWidth: 640, alignment: .leading)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 18)
                        .frame(maxWidth: .infinity)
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
                    .padding(.leading, (wideLayout && compact ? 14 : 20) + sidePad)
                    .padding(.trailing, wideLayout && compact ? 14 : 20)
                    .padding(.top, wideLayout && compact ? 14 : 28)
                    .frame(width: compact ? 130 : 190)

                    Rectangle().fill(Color.white.opacity(0.07)).frame(width: 1)

                    ScrollView {
                        HStack(spacing: 0) {
                            Spacer(minLength: 0)
                            sectionContent
                                .frame(maxWidth: 780, alignment: .leading)
                                .padding(.horizontal, wideLayout && compact ? 18 : 26)
                                .padding(.vertical, wideLayout && compact ? 16 : 24)
                            Spacer(minLength: 0)
                        }
                        // 横屏右边那一侧（灵动岛会落在任意一边）也留出来
                        .padding(.trailing, sidePad)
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
            refreshSidePad()
            cacheText = computeCacheText()
            guard !entered else { return }
            if UIAccessibility.isReduceMotionEnabled {
                entered = true
            } else {
                withAnimation(.easeOut(duration: 0.26)) { entered = true }
            }
        }
        .onChange(of: vSize) { _ in refreshSidePad() }
    }

    /// 横竖屏切了以后重新量一遍两侧留白（刚转过去那一下安全区还是旧的，隔一点再量一次）
    private func refreshSidePad() {
        let apply = {
            if let s = listenWindowInsets() { sidePad = max(s.leading, s.trailing) }
        }
        apply()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: apply)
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
                case 0: generalSection
                case 1: notesSection
                default: aboutSection
                }
            }
        }
    }

    // MARK: - 通用设置（模式 / 播放设置 / 全屏 归成一组）

    private func groupTitle(_ t: String) -> some View {
        Text(t)
            .font(.system(size: 14, weight: .medium))
            .foregroundColor(KTV.dim)
            .padding(.top, 18)
    }

    private var groupDivider: some View {
        Rectangle()
            .fill(Color.white.opacity(0.07))
            .frame(height: 1)
            .padding(.vertical, 4)
    }

    private var generalSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            groupTitle("模式")
            modeSection
            groupDivider
            groupTitle("播放设置")
            playSection
            groupDivider
            groupTitle("全屏")
            fullscreenSection
            groupDivider
            cacheRow
        }
    }

    /// 清理缓存：封面图走系统 URLCache，歌词 / 音轨 / 分离结果在 Caches 下，搜索结果是 UserDefaults
    private var cacheRow: some View {
        row("清理缓存", detail: cacheTip.isEmpty
                ? "封面图、歌词、音轨、搜索结果缓存，共 \(cacheText)"
                : cacheTip) {
            Button {
                clearAllCaches()
            } label: {
                Text("清理")
                    .font(.system(size: 13))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 7)
                    .background(Capsule().fill(KTV.card))
                    .foregroundColor(.white.opacity(0.8))
            }
            .buttonStyle(KTVTapStyle())
        }
        .padding(.top, 16)
    }

    private var cacheDirs: [String] { ["ktv.lyric", "ktv-audio", "KTVSep"] }

    private func computeCacheText() -> String {
        let fm = FileManager.default
        var total: Int64 = 0
        if let caches = fm.urls(for: .cachesDirectory, in: .userDomainMask).first {
            for sub in cacheDirs {
                let dir = caches.appendingPathComponent(sub, isDirectory: true)
                guard let en = fm.enumerator(at: dir,
                                             includingPropertiesForKeys: [.fileSizeKey],
                                             options: [],
                                             errorHandler: nil) else { continue }
                for case let f as URL in en {
                    total += Int64((try? f.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
                }
            }
        }
        total += Int64(URLCache.shared.currentDiskUsage) + Int64(URLCache.shared.currentMemoryUsage)
        if total < 1024 {
            return "\(total) B"
        }
        if total < 1024 * 1024 {
            return "\(total / 1024) KB"
        }
        return String(format: "%.1f MB", Double(total) / 1048576.0)
    }

    private func clearAllCaches() {
        let fm = FileManager.default
        if let caches = fm.urls(for: .cachesDirectory, in: .userDomainMask).first {
            for sub in cacheDirs {
                try? fm.removeItem(at: caches.appendingPathComponent(sub, isDirectory: true))
            }
        }
        URLCache.shared.removeAllCachedResponses()
        SearchCache.shared.clear()
        cacheText = computeCacheText()
        cacheTip = "已清理"
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { cacheTip = "" }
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

    // MARK: - 说明（每个板块怎么用、哪些容易忽略）

    private var notesSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("按板块说怎么用。带 ★ 的是容易没注意到的功能。")
                .font(.system(size: KTV.fsBody))
                .foregroundColor(KTV.dim)

            noteCard("K 歌模式", [
                "顶栏五个页签：推荐 / 歌星 / 分类 / 歌单 / 我的；最上面那条框直接输入歌名或歌星，回车出结果。顶栏右边还有「伴奏 / 原唱 / 不限」三选一，决定搜出来的歌是哪一类。",
                "点一首歌就是「点歌」，进已点列表。",
                "底部播放条那一排键：暂停 / 继续、重唱、切歌、切伴奏、静音、调音、收藏、已点、全屏（屏幕窄的时候这一排可以左右滑）。「调音」面板里是音量和音调，各一对 －＋，能整首升降半音。",
                "★ 伴奏键会按当前这首变：原唱版显示「切伴奏」，伴奏版显示「切原唱」，已经在伴奏里显示「还原人声」。点「切伴奏」会先让你选方式：「人声消除」左右声道相消、秒切，但会漏一点人声；「人声分离」在本机把原唱音轨拆成人声和伴奏，最干净，第一次要算一会儿（先下 28MB 的模型，之后离线能用）。",
                "★ 设置 → 通用设置 → 播放设置里「自动准备伴奏」开着，会把已点列表里后面三首提前分离好，轮到它直接是伴奏；只想听歌就关掉，省电。分离出来的伴奏只留最近 6 首。",
                "★ 已点列表里点某一首，会弹出「播放 / 下一首播放 / 删除」，插队用「下一首播放」。",
                "★ 全屏之后轻点一下屏幕就回到点歌界面，歌不会停。",
                "右上角「设置」「去听歌」随时换另一套界面。"
            ])

            noteCard("听歌模式", [
                "首页：搜索框 + 最近搜过的词 + 6 张推荐歌单卡 + 3 个榜单；点卡片或榜单就进「歌曲列表」。",
                "★ 歌曲列表右上角「全部播放」把整份列表当成播放队列，适合连着听一整份榜单。",
                "播放页：右上角爱心收藏；进度条左上那颗小图标切播放方式（列表循环 / 单曲循环 / 顺序 / 随机）；进度条可以直接拖。",
                "★ 播放页整页上下滑切歌：上滑下一首、下滑上一首，空白处也能滑。",
                "★ 播放页左右滑：左滑展开整页歌词，右滑回唱片。",
                "★ 从屏幕最左边往右滑返回首页（横屏时同样在页面左边缘）。",
                "★ 歌词页点某一句跳那一段；底部「快 1s / 快 0.1s / 慢 0.1s / 慢 1s」给这首歌调歌词提前量（按歌曲记住），「复位」清零。",
                "我的：收藏、最近播放、播放列表；收藏和最近都能展开，最近还能按歌名 / 歌手排序。"
            ])

            noteCard("横屏", [
                "两个模式都能横着用。听歌模式横屏时导航改到左侧竖排，播放页是「左唱片（或整页歌词）/ 右歌名、歌词、进度、按键」两栏；K 歌模式横屏和竖屏同一种排法，只是更宽。"
            ])

            noteCard("通用", [
                "换模式时两个播放器各自独立，切过去时另一边正在放的歌会先停。",
                "★ 设置里「自动播放」开着：进 K 歌接着唱已点列表那首，进听歌接着放上次那首。",
                "★ 听歌曲库在「设置 → 通用设置 → 模式 → 听歌模式 · 音乐源」换（酷我 / 网易云 / B 站），换的当下会清空正在放的歌和播放列表。",
                "★ 退到后台、锁屏也会继续放。",
                "「设置 → 关于」有版本号、本版更新说明和作者二维码。"
            ])
        }
        .padding(.top, 16)
    }

    private func noteCard(_ title: String, _ lines: [String]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(KTV.goldFlat)
            ForEach(lines, id: \.self) { line in
                HStack(alignment: .top, spacing: 7) {
                    Text(line.hasPrefix("★") ? "★" : "·")
                        .font(.system(size: 10))
                        .foregroundColor(line.hasPrefix("★") ? KTV.goldFlat : Color.white.opacity(0.35))
                        .padding(.top, 2)
                    Text(line.hasPrefix("★") ? String(line.dropFirst()) : line)
                        .font(.system(size: KTV.fsBody))
                        .foregroundColor(.white.opacity(0.78))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12).fill(KTV.card.opacity(0.55)))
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

            // 只显示“当前这一版改了什么”：说明内容在 ReleaseNotes 里，发版时整组替换，不往下累加
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 8) {
                    Text("更新说明")
                        .font(.system(size: 14))
                        .foregroundColor(.white.opacity(0.9))
                    Text(ReleaseNotes.version)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(KTV.goldFlat)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(KTV.goldFlat.opacity(0.14)))
                }
                if ReleaseNotes.version == shortVersion {
                    ForEach(ReleaseNotes.lines, id: \.self) { line in
                        bullet(line)
                    }
                } else {
                    Text("当前安装的是 v\(shortVersion)，本版没有单独登记更新说明。")
                        .font(.system(size: KTV.fsBody))
                        .foregroundColor(KTV.dim)
                }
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
        HStack(spacing: compact ? 12 : 16) {
            ForEach(0..<items.count, id: \.self) { i in
                Button { onPick(i) } label: {
                    HStack(spacing: 6) {
                        Circle()
                            .strokeBorder(selected == i ? KTV.accentFlat : Color.white.opacity(0.3),
                                          lineWidth: selected == i ? 4 : 1)
                            .frame(width: 15, height: 15)
                        // 选项文字一律单行：右栏被左栏说明挤窄时会折成两行（网易云 / B 站 / 伴奏都遇过）
                        Text(items[i])
                            .font(.system(size: 13))
                            .foregroundColor(selected == i ? .white : .white.opacity(0.6))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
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
