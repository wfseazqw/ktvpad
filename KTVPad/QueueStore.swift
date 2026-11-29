import Foundation
import Combine

/// 队列 + 播放调度 + 设置
@MainActor
final class QueueStore: ObservableObject {
    @Published var queue: [Song] = []
    @Published var currentIndex: Int = -1
    @Published var status: String = ""
    @Published var isFullscreenPlaying: Bool = false
    @Published var autoFullscreenSeconds: Int = 30 {
        didSet { UserDefaults.standard.set(autoFullscreenSeconds, forKey: "autoFullscreenSeconds") }
    }
    /// 打开 App 时自动接着唱已点列表
    @Published var autoPlayOnLaunch: Bool = true {
        didSet { UserDefaults.standard.set(autoPlayOnLaunch, forKey: "autoPlayOnLaunch") }
    }
    @Published var promptEnabled: Bool = true {
        didSet { UserDefaults.standard.set(promptEnabled, forKey: "promptEnabled") }
    }
    @Published var promptSeconds: Int = 10 {
        didSet { UserDefaults.standard.set(promptSeconds, forKey: "promptSeconds") }
    }
    @Published var startVolume: Double = 0.7 {
        didSet {
            UserDefaults.standard.set(startVolume, forKey: "startVolume")
            player.setVolume(startVolume)
        }
    }
    @Published var defaultSourceType: Int = 0 {
        didSet { UserDefaults.standard.set(defaultSourceType, forKey: "defaultSourceType") }
    }
    /// 当前这首歌升/降了几个半音（0 = 原调）；换歌会自动回 0
    @Published var semitones: Int = 0
    /// 切伴奏时用本机模型真分离（关掉就退回左右声道消音）
    @Published var trueSeparation: Bool = true {
        didSet {
            UserDefaults.standard.set(trueSeparation, forKey: "ktv.trueSeparation")
            if trueSeparation { prefetchUpcomingSeparations() } else { stopPrefetch() }
        }
    }
    /// 自动准备伴奏：把已点列表里正在唱的这首后面最多三首先分离好，轮到它们时秒切。
    /// 光听歌时关掉，省 CPU 和电；要唱歌再打开。手动切伴奏不受这个开关影响。
    @Published var autoSeparate: Bool = true {
        didSet {
            UserDefaults.standard.set(autoSeparate, forKey: "ktv.autoSeparate")
            if autoSeparate { prefetchUpcomingSeparations() } else { stopPrefetch() }
        }
    }

    /// 听歌模式：整 App 换成另一套 UI（ListenRootView），K 歌那套的界面和数据不动、只是不显示。
    /// 两边不能同时出声，所以切过去时先把 K 歌这条播放停掉，切回来时把听歌那条停掉。
    @Published var listenMode: Bool = false {
        didSet {
            UserDefaults.standard.set(listenMode, forKey: "ktv.listenMode")
            if listenMode {
                // 只停声、不作废当前这条：切回来点播放能接着唱，不用重新取地址
                playToken = UUID()   // 还在路上的取流请求作废，别跑到听歌那边开声
                player.pause()
                stopPrefetch()
            } else {
                ListenStore.shared.suspend()
            }
            // 听歌模式锁竖屏；正横着切过去的话顺手把界面转回竖屏
            KTVOrientation.portraitOnly = listenMode
            KTVOrientation.refresh(forcePortrait: listenMode)
        }
    }

    let player = PlayerController()
    private let service = BiliService.shared
    private var playToken = UUID()

    /// 进了 K 歌（1 号楼）之后：按设置里的「自动播放」开关决定要不要接着唱
    func autoPlayOnEntering() {
        guard autoPlayOnLaunch, !queue.isEmpty else { return }
        status = ""
        if let song = current {
            // 刚才在另一栋楼，这边被我停过：接着唱这首
            play(song)
        } else {
            playNext()
        }
    }

    /// 后台预分离的轮次号：换歌 / 手动切伴奏时 +1，旧的那轮立刻作废
    private var prefetchGeneration = 0
    /// 同一时间只跑一个预分离任务
    private var sepPrefetching = false
    /// 这一轮里分离失败过的歌，先跳过，别在它身上反复重试
    private var prefetchFailed: Set<String> = []
    /// 已点列表变化就存一次，下次开 App 恢复
    private var queueSaver: AnyCancellable?

    init() {
        let d = UserDefaults.standard
        if d.object(forKey: "autoFullscreenSeconds") != nil {
            autoFullscreenSeconds = d.integer(forKey: "autoFullscreenSeconds")
        }
        if d.object(forKey: "promptEnabled") != nil {
            promptEnabled = d.bool(forKey: "promptEnabled")
        }
        if d.object(forKey: "promptSeconds") != nil {
            promptSeconds = d.integer(forKey: "promptSeconds")
        }
        if d.object(forKey: "startVolume") != nil {
            startVolume = d.double(forKey: "startVolume")
        }
        if d.object(forKey: "defaultSourceType") != nil {
            defaultSourceType = d.integer(forKey: "defaultSourceType")
        }
        if let saved = d.object(forKey: "ktv.trueSeparation") {
            trueSeparation = d.bool(forKey: "ktv.trueSeparation")
        }
        if let saved = d.object(forKey: "ktv.autoSeparate") {
            autoSeparate = d.bool(forKey: "ktv.autoSeparate")
        }
        if d.object(forKey: "ktv.listenMode") != nil {
            listenMode = d.bool(forKey: "ktv.listenMode")
        }
        if let saved = d.dictionary(forKey: "ktv.paired") {
            var m: [String: String] = [:]
            for (k, v) in saved { if let s = v as? String { m[k] = s } }
            pairedBvid = m
        }
        player.setVolume(startVolume)
        if d.object(forKey: "autoPlayOnLaunch") != nil {
            autoPlayOnLaunch = d.bool(forKey: "autoPlayOnLaunch")
        }
        // 上次退出的已点列表接着用，除非用户自己清空
        if let data = d.data(forKey: "ktv.queue"),
           let songs = try? JSONDecoder().decode([Song].self, from: data),
           !songs.isEmpty {
            queue = songs
            currentIndex = -1
            // 启动先停在入口页选 1/2 号楼，这里不抢先开唱；进了 K 歌再按开关决定（autoPlayOnEntering）
            status = "已恢复上次的已点列表：\(songs.count) 首"
        }
        // 之后列表一有变化就存起来
        queueSaver = $queue.sink { [weak self] songs in
            Task { @MainActor in self?.saveQueue(songs) }
        }
        player.onFinish = { [weak self] in
            Task { @MainActor in
                // 听歌模式下 K 歌这条本来就不该出声：切过去的时候已经 stop()
                guard let self = self, !self.listenMode else { return }
                self.playNext(auto: true)
            }
        }
        player.onFailure = { [weak self] in
            Task { @MainActor in
                guard let self = self, !self.listenMode else { return }
                self.playNext(auto: true)
            }
        }
        player.onPitchError = { [weak self] msg in
            Task { @MainActor in self?.handlePitchError(msg) }
        }
        player.onPitchPreparing = { [weak self] msg in
            Task { @MainActor in self?.status = msg }
        }
    }

    var current: Song? {
        guard currentIndex >= 0, currentIndex < queue.count else { return nil }
        return queue[currentIndex]
    }

    var nextSong: Song? {
        let n = currentIndex + 1
        guard n >= 0, n < queue.count else { return nil }
        return queue[n]
    }

    // MARK: - 队列操作

    /// 把已点列表存进本地，下次开 App 直接恢复
    private func saveQueue(_ songs: [Song]) {
        guard let data = try? JSONEncoder().encode(songs) else { return }
        UserDefaults.standard.set(data, forKey: "ktv.queue")
    }

    func enqueue(_ song: Song) {
        queue.append(unique(song))
        if currentIndex < 0 {
            playNext()
        } else {
            status = "已加入：\(song.title)"
            // 新歌进来了，“后面三首”可能变了，重新规划一次预分离
            prefetchUpcomingSeparations()
        }
    }

    /// 同一首歌可以点两次，但 id 要岔开，不然列表会串
    private func unique(_ song: Song) -> Song {
        guard queue.contains(where: { $0.id == song.id }) else { return song }
        var copy = song
        copy.id = UUID()
        return copy
    }

    /// 播放全部：把整页歌单排到待唱列表，并立刻从第一首开唱
    func playAll(_ songs: [Song]) {
        guard !songs.isEmpty else { return }
        if currentIndex >= 0 {
            // 正在唱：这批歌插到当前曲后面，接着唱
            var at = currentIndex + 1
            for song in songs {
                queue.insert(unique(song), at: min(at, queue.count))
                at += 1
            }
            currentIndex += 1
        } else {
            for song in songs { queue.append(unique(song)) }
            currentIndex = 0
        }
        playCurrent()
        status = "播放全部：\(songs.count) 首"
    }

    func remove(_ song: Song) {
        if song.id == current?.id {
            status = "正在唱的歌不能删，先点“下一首”"
            return
        }
        guard let idx = queue.firstIndex(where: { $0.id == song.id }) else { return }
        queue.remove(at: idx)
        if idx < currentIndex { currentIndex -= 1 }
    }

    func clearPending() {
        guard let keep = current else {
            queue.removeAll()
            currentIndex = -1
            player.stop()
            status = "已清空待唱列表"
            return
        }
        queue = [keep]
        currentIndex = 0
        status = "已清空待唱列表"
    }

    /// 顶歌：插到“下一首”的位置
    func topNext(_ song: Song) {
        guard currentIndex >= 0 else {
            enqueue(song)
            return
        }
        let idx = min(currentIndex + 1, queue.count)
        queue.insert(unique(song), at: idx)
        status = "顶歌：\(song.title) 排到下一首"
    }

    /// 直接从已点列表里的这一首开唱（长按菜单里的「播放」）
    func play(_ song: Song) {
        guard let idx = queue.firstIndex(where: { $0.id == song.id }) else { return }
        currentIndex = idx
        playCurrent()
    }

    /// 把已点列表里的某首挪到“下一首”
    func moveToNext(_ song: Song) {
        guard let idx = queue.firstIndex(where: { $0.id == song.id }) else { return }
        if idx == currentIndex {
            status = "这首正在唱，不用顶"
            return
        }
        let s = queue.remove(at: idx)
        if idx < currentIndex { currentIndex -= 1 }
        let target = min(currentIndex + 1, queue.count)
        queue.insert(s, at: target)
        status = "已顶歌：\(s.title)"
    }

    func restart() {
        player.restart()
    }

    func toggleMute() {
        player.toggleMute()
        status = player.isMuted ? "静音了" : "取消静音，音量 \(Int((player.volume * 100).rounded()))%"
    }

    /// 音量键：给个明确反馈，别让人以为没反应
    func volumeUp() {
        player.volumeUp()
        reportVolume()
    }

    func volumeDown() {
        player.volumeDown()
        reportVolume()
    }

    private func reportVolume() {
        let pct = Int((player.volume * 100).rounded())
        status = player.isMuted ? "音量 \(pct)%（现在是静音的）" : "音量 \(pct)%"
    }

    // MARK: - 升降调 / 原伴唱

    /// 升/降调：每次 1 个半音，范围 -6…+6，回到 0 就是原调
    func transpose(_ delta: Int) {
        guard current != nil else {
            status = "先点一首歌再调"
            return
        }
        let v = max(-6, min(6, semitones + delta))
        guard v != semitones else {
            status = semitones >= 6 ? "已经升到底了（+6）" : "已经降到底了（-6）"
            return
        }
        semitones = v
        player.setSemitones(v)
        if v == 0 {
            status = "回到原调"
        } else {
            status = v > 0 ? "升 \(v) 个半音" : "降 \(-v) 个半音"
        }
    }

    private func handlePitchError(_ msg: String) {
        semitones = 0
        player.setSemitones(0)
        status = "\(msg)，已按原调放"
    }

    private var switchingVocal = false
    /// 正在算本机分离的那首歌（bvid），避免重复开任务
    private var separatingBvid: String?
    /// 播放时顺手把“另一版”预取好，切原伴唱就能秒换
    private var altCache: [String: (song: Song, info: BiliService.StreamInfo, at: Date)] = [:]
    private var prefetching: Set<String> = []
    /// 当前这首歌正在用的直链（用来给“反向切换”存底）
    private var currentStream: BiliService.StreamInfo?
    /// 记录“谁和谁是同一首歌的两版”，下次还能优先挑回同一个
    private var pairedBvid: [String: String] = [:] {
        didSet { UserDefaults.standard.set(pairedBvid, forKey: "ktv.paired") }
    }

    /// 切原唱 / 伴奏：去 B 站找同一个歌名的另一版，换成它的直链接着唱。
    /// B 站一个视频只有一条音轨，不存在“双声道一键切换”，所以这里是换源；
    /// 播放时会先把另一版预取好，所以切起来一般是秒换。
    /// 切伴奏的两种方式：消音（左右声道，秒切）/ 分离（本机模型，最干净）
    enum VocalMethod: Equatable { case cut, separate }

    func switchVocal() { switchVocal(method: nil) }

    func switchVocal(method: VocalMethod?) {
        guard let song = current else {
            status = "先点一首歌"
            return
        }
        // 正在放真分离的伴奏：点一下还回原唱
        if player.sepMode {
            player.stopSeparation()
            status = "已还原人声（原唱）"
            return
        }
        let knownKind = song.kind ?? (Song.looksLikeAccompaniment(song.title) ? 0 : 1)

        // 左右声道消音开着：先关掉
        if player.vocalCut {
            _ = player.toggleVocalCut()
            status = "已还原人声（原唱）"
            return
        }

        // 原唱版：按按钮上选的方式走。没指定就看设置里的默认（人声分离）
        if knownKind != 0 {
            let wantSeparate = method.map { $0 == .separate } ?? trueSeparation
            if wantSeparate {
                startTrueSeparation(for: song)
                return
            }
            let cut = player.toggleVocalCut()
            status = cut ? "已消除人声（伴奏模式）" : "已还原人声（原唱）"
            return
        }

        guard !switchingVocal else { return }
        switchingVocal = true

        let target = 1
        let targetName = "原唱"


        // 1) 播放时已经预取好了：直接用，秒换
        if let ready = altCache[song.bvid],
           ready.song.bvid != song.bvid,
           Date().timeIntervalSince(ready.at) < 300 {
            applyAlternate(ready.song, ready.info, from: song, target: target, targetName: targetName)
            switchingVocal = false
            return
        }

        // 2) 没预取到（刚点歌就切、或者预取失败）：现找
        status = "正在切到\(targetName)版…"
        Task { @MainActor in
            defer { self.switchingVocal = false }
            do {
                guard let found = try await self.findAlternate(for: song, target: target) else {
                    self.status = "B 站上没找到这首歌的\(targetName)版，先接着放现在这版"
                    return
                }
                guard self.current?.id == song.id else { return }
                self.altCache[song.bvid] = (found.song, found.info, Date())
                self.applyAlternate(found.song, found.info, from: song, target: target, targetName: targetName)
            } catch {
                self.status = error.localizedDescription
            }
        }
    }

    /// 本机模型分离：有缓存就秒切；没有就下音轨 + 跑模型，算完从当前位置接上
    private func startTrueSeparation(for song: Song) {
        // 手动切的优先级最高：先把后台预分离停掉，别让它占着引擎让这首干等
        stopPrefetch()
        if let file = VocalSeparator.shared.cachedInstrumental(for: song.bvid) {
            player.startSeparation(file: file, at: player.progress)
            status = "已切到伴奏（本机分离）"
            return
        }
        guard separatingBvid == nil else {
            status = "这首歌的伴奏还在算，先等等（算完自动接上）"
            return
        }
        separatingBvid = song.bvid
        status = "正在准备伴奏…"
        Task { @MainActor in
            defer { self.separatingBvid = nil }
            do {
                let file = try await VocalSeparator.shared.instrumental(for: song.bvid) { msg in
                    Task { @MainActor in
                        if self.current?.bvid == song.bvid, self.separatingBvid == song.bvid {
                            self.status = msg
                        }
                    }
                }
                guard self.current?.bvid == song.bvid else { return }
                self.player.startSeparation(file: file, at: self.player.progress)
                self.status = "已切到伴奏（本机分离）"
            } catch {
                guard self.current?.bvid == song.bvid else { return }
                self.status = "分离没成（\(error.localizedDescription)），先用左右声道消音顶上"
                _ = self.player.toggleVocalCut()
            }
        }
    }

    /// 真正换源：旧歌继续放，新版备好再切
    private func applyAlternate(_ best: Song, _ info: BiliService.StreamInfo,
                                from old: Song, target: Int, targetName: String) {
        guard currentIndex >= 0, currentIndex < queue.count, queue[currentIndex].id == old.id else { return }
        var newSong = best
        newSong.kind = target
        newSong.id = old.id

        semitones = 0
        player.setSemitones(0)

        // 反向也存一份：换回原来那版时同样秒切
        if let oldInfo = currentStream {
            altCache[best.bvid] = (old, oldInfo, Date())
            pairedBvid[best.bvid] = old.bvid
        }
        pairedBvid[old.bvid] = best.bvid

        queue[currentIndex] = newSong
        let sameLength = old.seconds == 0 || best.seconds == 0 || abs(best.seconds - old.seconds) <= 15
        player.swap(to: info.url, referer: info.referer, bvid: best.bvid,
                    startAt: sameLength ? player.progress : 0)
        currentStream = info
        LibraryStore.shared.record(newSong)
        status = "已换成\(targetName)版：\(best.title)"
    }

    /// 找另一版：搜同名歌、按时长挑最接近的一条，并取好直链
    private func findAlternate(for song: Song, target: Int) async throws -> (song: Song, info: BiliService.StreamInfo)? {
        let base = QueueStore.searchBase(song.title)
        let targetName = target == 0 ? "伴奏" : "原唱"
        let list = try await service.search(keyword: base + " " + targetName, page: 1)
        var candidates = FeedModel.playable(list).filter { $0.bvid != song.bvid }

        // 之前配过对的优先，省得这次挑错
        if let known = pairedBvid[song.bvid],
           let same = candidates.first(where: { $0.bvid == known }) {
            let info = try await service.stream(for: same.bvid)
            return (same, info)
        }

        let matched = candidates.filter {
            target == 0 ? Song.looksLikeAccompaniment($0.title)
                        : !Song.looksLikeAccompaniment($0.title)
        }
        if !matched.isEmpty { candidates = matched }
        let oldSeconds = song.seconds
        let close = candidates.filter {
            oldSeconds == 0 || $0.seconds == 0 || abs($0.seconds - oldSeconds) <= 60
        }
        let pool = close.isEmpty ? candidates : close
        let best = pool.min {
            abs($0.seconds - oldSeconds) < abs($1.seconds - oldSeconds)
        }
        guard let pick = best else { return nil }
        let info = try await service.stream(for: pick.bvid)
        return (pick, info)
    }

    /// 播放时顺手预取另一版（失败就算了，切的时候再现找）
    private func prefetchAlternate(for song: Song) {
        guard altCache[song.bvid] == nil else { return }
        guard !prefetching.contains(song.bvid) else { return }
        let knownKind = song.kind ?? (Song.looksLikeAccompaniment(song.title) ? 0 : 1)
        let target = knownKind == 0 ? 1 : 0
        prefetching.insert(song.bvid)
        Task { @MainActor in
            defer { self.prefetching.remove(song.bvid) }
            guard let found = try? await self.findAlternate(for: song, target: target) else { return }
            guard self.current?.id == song.id else { return }
            self.altCache[song.bvid] = (found.song, found.info, Date())
        }
    }

    /// 从标题里去掉“伴奏/原唱/【…】”这类词，留着歌名去搜另一版
    static func searchBase(_ title: String) -> String {
        var t = title
        t = t.replacingOccurrences(of: "[【\\[（(].*?[】\\]）)]", with: " ", options: .regularExpression)
        let words = ["原唱", "伴奏", "纯音乐", "消音", "翻唱", "完整版", "高清", "无损",
                     "4K", "1080P", "60帧", "卡拉OK", "KTV", "MV"]
        for w in words {
            t = t.replacingOccurrences(of: w, with: " ", options: .caseInsensitive)
        }
        let parts = t.split(separator: " ").map(String.init)
        return parts.isEmpty ? title : parts.prefix(5).joined(separator: " ")
    }

    // MARK: - 播放

    func playNext(auto: Bool = false) {
        guard !queue.isEmpty else {
            player.stop()
            currentIndex = -1
            status = "队列是空的，先点几首"
            return
        }
        let target = currentIndex + 1
        if target >= queue.count {
            // 唱到最后一首之后绕回第一首接着唱：手动点“切歌”也一样循环，
            // 一直点下去永远有下一首，不会停在“已经是最后一首了”
            currentIndex = 0
            playCurrent()
            return
        }
        currentIndex = target
        playCurrent()
    }

    /// 手动点“上一曲”：车机蓝牙的上一曲也走这里。
    /// 跟 playNext 对称——到头绕回去，不会停在“已经是第一首”。
    func playPrev() {
        guard !queue.isEmpty else {
            player.stop()
            currentIndex = -1
            status = "队列是空的，先点几首"
            return
        }
        if currentIndex < 0 {
            currentIndex = 0
            playCurrent()
            return
        }
        let target = currentIndex - 1
        if target < 0 {
            currentIndex = queue.count - 1
            playCurrent()
            return
        }
        currentIndex = target
        playCurrent()
    }

    /// 手动切伴奏前先让出分离引擎：作废当前那轮预分离，正在算的那首也停掉
    private func stopPrefetch() {
        prefetchGeneration += 1
        VocalSeparator.shared.cancel()
    }

    /// 后台预分离：把正在唱的这首后面最多三首按顺序先分离成伴奏，轮到它们时秒切。
    /// 唱下一首时重新算一遍“后面三首”，所以准备进度是随着播放自动往后的。
    func prefetchUpcomingSeparations() {
        // 只有“人声分离”模式才需要预分离；设成左右声道消音的话没有可提前算的东西
        guard trueSeparation else { return }
        // 设置里关掉“自动准备伴奏”就彻底不预分离：光听歌的时候不该占着分离引擎
        guard autoSeparate else { return }
        // 手动分离正在跑的时候不插队，等它算完（换歌时会重新规划）
        guard separatingBvid == nil else { return }
        guard !queue.isEmpty, currentIndex >= 0, currentIndex < queue.count else { return }
        guard !sepPrefetching else { return }

        prefetchGeneration += 1
        let gen = prefetchGeneration

        sepPrefetching = true
        Task { @MainActor in
            defer {
                self.sepPrefetching = false
                // 这一轮是被换歌 / 手动切伴奏顶掉的，按新状态重新来一轮
                if self.prefetchGeneration != gen { self.prefetchUpcomingSeparations() }
            }
            while self.prefetchGeneration == gen {
                guard self.trueSeparation,
                      self.autoSeparate,
                      self.separatingBvid == nil,
                      self.currentIndex >= 0,
                      self.currentIndex < self.queue.count else { return }
                let upcoming = Array(self.queue.dropFirst(self.currentIndex + 1).prefix(3))
                let pending = upcoming.filter { song in
                    !self.prefetchFailed.contains(song.bvid)
                        && VocalSeparator.shared.cachedInstrumental(for: song.bvid) == nil
                }
                guard let next = pending.first else { return }
                do {
                    _ = try await VocalSeparator.shared.instrumental(for: next.bvid) { _ in }
                    KTVLog.add("prefetch sep ok \(next.bvid)")
                } catch {
                    // 已经换歌 / 已经手动切伴奏，这轮作废，直接退出
                    if self.prefetchGeneration != gen { return }
                    KTVLog.add("prefetch sep fail \(next.bvid) \(error.localizedDescription)")
                    self.prefetchFailed.insert(next.bvid)
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                }
            }
        }
    }

    func playCurrent(startAt: Double = 0) {
        guard let song = current else { return }
        if semitones != 0 {
            semitones = 0
            player.setSemitones(0)
        }
        let token = UUID()
        playToken = token
        currentStream = nil
        stopPrefetch()
        separatingBvid = nil
        status = "正在取《\(song.title)》的播放地址…"
        // 和取地址同时开始预取另一版，别等这首歌起来了才动手
        prefetchAlternate(for: song)

        Task { @MainActor in
            do {
                let info = try await self.service.stream(for: song.bvid)
                guard self.playToken == token else { return }
                self.currentStream = info
                self.player.load(url: info.url, referer: info.referer, bvid: song.bvid)
                if startAt > 1 {
                    self.player.seek(to: startAt)
                }
                LibraryStore.shared.record(song)
                self.status = ""
                // 这首歌起来了，后台开始准备后面三首的伴奏
                self.prefetchUpcomingSeparations()
            } catch {
                guard self.playToken == token else { return }
                self.status = error.localizedDescription
            }
        }
    }

    func togglePlay() {
        if player.player.currentItem == nil, current != nil {
            playCurrent()
            return
        }
        player.toggle()
    }
}

