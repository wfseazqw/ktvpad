import Foundation
import AVFoundation
import Combine

/// 播放方式：跟酷狗一样一组图标轮着换
enum ListenPlayMode: Int, CaseIterable {
    case repeatAll = 0   // 列表循环
    case repeatOne = 1   // 单曲循环
    case order = 2       // 顺序播放（播完最后一首就停）
    case shuffle = 3     // 随机播放

    var icon: String {
        switch self {
        case .repeatAll: return "repeat"
        case .repeatOne: return "repeat.1"
        case .order: return "arrow.right"
        case .shuffle: return "shuffle"
        }
    }

    var label: String {
        switch self {
        case .repeatAll: return "列表循环"
        case .repeatOne: return "单曲循环"
        case .order: return "顺序播放"
        case .shuffle: return "随机播放"
        }
    }
}

/// 听歌模式的数据与播放状态：自己的队列、自己的播放器、自己的最近播放。
///
/// 跟 K 歌那套（`QueueStore` + `PlayerController`）完全隔离：
/// 切模式时各自停掉自己的播放，谁也不去动对方的状态。
final class ListenStore: ObservableObject {
    static let shared = ListenStore()

    @Published var queue: [Song] = []
    @Published var index: Int = -1
    @Published var isPlaying: Bool = false
    @Published var progress: Double = 0
    @Published var duration: Double = 0
    @Published var status: String = ""
    @Published var loading: Bool = false
    @Published var recent: [Song] = []
    /// 收藏（点爱心加进来），存在 ktv.listen.favorites
    @Published var favorites: [Song] = []
    /// 播放方式，存在 ktv.listen.playMode，默认列表循环
    @Published var playMode: ListenPlayMode = .repeatAll {
        didSet { UserDefaults.standard.set(playMode.rawValue, forKey: modeKey) }
    }
    /// 换一次音源加一，界面靠它把旧源的结果（列表、卡片）重新拉一遍
    @Published var sourceVersion: Int = 0

    private let player = ListenPlayer()
    private let recentKey = "ktv.listen.recent"
    private let favKey = "ktv.listen.favorites"
    private let modeKey = "ktv.listen.playMode"
    /// 播放列表和当前第几首：退出 App 再进来要能接着用，不能一退就清空
    private let queueKey = "ktv.listen.queue"
    private let idxKey = "ktv.listen.index"
    /// 每首歌听到第几秒：按 bvid 存，退出前进来的话能接着听
    private let posKey = "ktv.listen.position"
    private var positions: [String: Double] = [:]
    private var lastPosSave = Date.distantPast
    /// 队列一有变化就存一次
    private var queueSaver: AnyCancellable?
    private var playToken = UUID()
    /// 这一首已经试过“回落本地音轨”了没有，避免来回重试
    private var fallbackTried = false
    /// 「只有试听片段」自动跳下一首的连续次数：跳多了就停，免得一路跳到底
    private var skipGuard = 0

    var current: Song? {
        guard index >= 0, index < queue.count else { return nil }
        return queue[index]
    }

    /// 当前这首上次听到第几秒（没记录是 0）
    var savedAt: Double {
        guard let s = current else { return 0 }
        return positions[s.bvid] ?? 0
    }

    /// 有超过 5 秒的进度才算“可以接着听”
    var hasResume: Bool { savedAt > 5 }

    static func timeText(_ s: Double) -> String {
        let t = Int(max(0, s))
        return String(format: "%d:%02d", t / 60, t % 60)
    }

    func clearSavedForCurrent() {
        guard let s = current else { return }
        positions.removeValue(forKey: s.bvid)
        flushPositions()
    }

    /// 接着听：从存下来的位置起播
    func resumeCurrent() {
        playCurrent(startAt: savedAt)
    }

    private func flushPositions() {
        UserDefaults.standard.set(positions, forKey: posKey)
    }

    /// 播放中每 5 秒记一次位置，别一秒一写盘
    private func savePositionTick(_ cur: Double) {
        guard let s = current, cur > 0 else { return }
        guard Date().timeIntervalSince(lastPosSave) > 5 else { return }
        lastPosSave = Date()
        positions[s.bvid] = cur
        flushPositions()
    }

    /// 进了听歌（2 号楼）之后：按设置里的「自动播放」开关决定要不要接着放
    func autoPlayOnEntering() {
        guard UserDefaults.standard.bool(forKey: "autoPlayOnLaunch") else { return }
        if let song = current {
            // 刚才在另一栋楼，这边被我停过：接着放这首（有进度就从进度起）
            play(song, in: queue, startAt: savedAt)
            return
        }
        guard let last = recent.first else { return }
        play(last, in: recent)
    }

    init() {
        if let raw = UserDefaults.standard.dictionary(forKey: posKey) {
            positions = raw.compactMapValues { ($0 as? NSNumber)?.doubleValue }
        }
        // 2 号楼只留自己的歌：早期版本存下来的 B 站条目（几十上百分的长音频）/ 伴奏一律清掉，
        // 免得从“最近播放”“我的收藏”又混回 1 号楼的歌源
        recent = ListenStore.loadRecent().filter { ListenSource.shared.isMine($0.bvid) }
        favorites = ListenStore.loadFavorites().filter { ListenSource.shared.isMine($0.bvid) }
        // 上次退出的播放列表接着用；只恢复列表和“停在哪一首”，不自动出声
        if let data = UserDefaults.standard.data(forKey: queueKey),
           let songs = try? JSONDecoder().decode([Song].self, from: data) {
            let kept = songs.filter { ListenSource.shared.isMine($0.bvid) }
            if !kept.isEmpty {
                queue = kept
                let saved = UserDefaults.standard.integer(forKey: idxKey)
                index = (saved >= 0 && saved < kept.count) ? saved : (kept.isEmpty ? -1 : 0)
            }
        }
        if let v = UserDefaults.standard.object(forKey: modeKey) as? Int,
           let m = ListenPlayMode(rawValue: v) {
            playMode = m
        }
        // 之后队列或“当前第几首”一变就写盘
        queueSaver = Publishers.CombineLatest($queue, $index)
            .sink { [weak self] songs, idx in
                Task { @MainActor in self?.saveQueue(songs, idx) }
            }
        player.onProgress = { [weak self] cur, dur in
            guard let self = self else { return }
            self.progress = cur
            if dur > 0.5 { self.duration = dur }
            self.savePositionTick(cur)
        }
        player.onEnded = { [weak self] in self?.advanceAuto() }
        player.onFailed = { [weak self] msg in self?.handlePlaybackFailure(msg) }
    }

    // MARK: - 播放

    /// 在某一份列表里点某一首：整份列表成为播放队列
    func play(_ song: Song, in list: [Song]? = nil, startAt: Double = 0) {
        skipGuard = 0
        if let list = list, let i = list.firstIndex(where: { $0.id == song.id }) {
            queue = list
            index = i
        } else if let i = queue.firstIndex(where: { $0.id == song.id }) {
            index = i
        } else {
            queue = [song]
            index = 0
        }
        playCurrent(startAt: startAt)
    }

    /// 点列表里的某一首：只把这一首放进队列（已有的队列不动），并切到它播
    /// 想听一整份列表用列表页的「全部播放」
    func playAppended(_ song: Song) {
        skipGuard = 0
        if let i = queue.firstIndex(where: { $0.id == song.id }) {
            index = i
        } else {
            queue.append(song)
            index = queue.count - 1
        }
        playCurrent()
    }

    /// 只加进队列末尾，不当场放
    func appendToQueue(_ song: Song) {
        guard !queue.contains(where: { $0.id == song.id }) else { return }
        queue.append(song)
    }

    /// 插到当前这首后面（下一首就是它），不当场放
    func insertAfterCurrent(_ song: Song) {
        guard !queue.contains(where: { $0.id == song.id }) || queue.firstIndex(where: { $0.id == song.id }) != index else {
            return
        }
        guard index >= 0 else {
            queue.append(song)
            return
        }
        var q = queue
        if let i = q.firstIndex(where: { $0.id == song.id }) {
            q.remove(at: i)
            if i < index { index -= 1 }
        }
        let at = min(index + 1, q.count)
        q.insert(song, at: at)
        queue = q
    }

    func playIndex(_ i: Int) {
        guard i >= 0, i < queue.count else { return }
        skipGuard = 0
        index = i
        playCurrent()
    }

    /// 手动点“下一曲”
    func next() {
        guard !queue.isEmpty else { return }
        if playMode == .shuffle {
            nextRandom()
            return
        }
        // 顺序播放到最后一首就不再往后走了
        if playMode == .order && index + 1 >= queue.count {
            status = "已经是最后一首了"
            return
        }
        index = (index + 1) % queue.count
        playCurrent()
    }

    func prev() {
        guard !queue.isEmpty else { return }
        if playMode == .order && index <= 0 {
            status = "已经是第一首了"
            return
        }
        index = index <= 0 ? queue.count - 1 : index - 1
        playCurrent()
    }

    /// 一首放完自动接着来（单曲循环就在这儿原地重播）
    private func advanceAuto() {
        guard !queue.isEmpty else { return }
        switch playMode {
        case .repeatOne:
            playCurrent()
        case .order:
            if index + 1 < queue.count {
                index += 1
                playCurrent()
            } else {
                player.pause()
                isPlaying = false
                progress = duration
                status = "已经是最后一首了"
            }
        case .shuffle:
            nextRandom()
        case .repeatAll:
            index = (index + 1) % queue.count
            playCurrent()
        }
    }

    /// 随机挑一首，尽量不要跟正在放的这首重样
    private func nextRandom() {
        guard !queue.isEmpty else { return }
        if queue.count == 1 {
            playCurrent()
            return
        }
        var i = Int.random(in: 0..<queue.count)
        if i == index { i = (i + 1) % queue.count }
        index = i
        playCurrent()
    }

    /// 点播放方式那个图标：按 列表循环 → 单曲循环 → 顺序播放 → 随机播放 轮一圈
    func cyclePlayMode() {
        let all = ListenPlayMode.allCases
        let i = all.firstIndex(of: playMode) ?? 0
        playMode = all[(i + 1) % all.count]
        status = "播放方式：\(playMode.label)"
    }

    func toggle() {
        // 没有载入的音频（刚启动恢复列表 / 切走的路上被停过）：重新取流播这一首
        if !player.hasItem {
            guard current != nil else { return }
            playCurrent(startAt: savedAt)
            return
        }
        if player.isPlaying {
            player.pause()
            isPlaying = false
        } else {
            player.play()
            isPlaying = true
        }
    }

    func seek(ratio: Double) {
        guard duration > 0 else { return }
        let target = min(max(ratio, 0), 1) * duration
        player.seek(to: target)
        progress = target
    }

    /// 切回 K 歌模式时调：立刻停声、清掉当前 item（清空列表 / 删歌时也用它）
    func stop() {
        playToken = UUID()
        player.stop()
        isPlaying = false
        loading = false
    }

    /// 设置里换了音源：当场停声、清空队列 / 进度，旧源的歌一首都不带过来，
    /// “最近播放”“我的收藏”按新源重新筛一遍（只有新源的歌会留下）
    func sourceChanged() {
        stop()
        queue = []
        index = -1
        progress = 0
        duration = 0
        positions = [:]
        flushPositions()
        recent = ListenStore.loadRecent().filter { ListenSource.shared.isMine($0.bvid) }
        favorites = ListenStore.loadFavorites().filter { ListenSource.shared.isMine($0.bvid) }
        status = "已切到\(ListenSource.current.title)，播放列表清空了"
        sourceVersion += 1
        KTVLog.add("listen: 切换音源 \(ListenSource.current.title)")
    }

    /// 切去 K 歌模式时调：只停声，不动已经载入的音频。
    /// 切回来点播放就能从停下的地方接着放，不用重新取流。
    func suspend() {
        // 还在路上的取流请求作废，免得跑到另一栋楼里突然开声
        playToken = UUID()
        if player.hasItem, progress > 1, let s = current {
            positions[s.bvid] = progress
            flushPositions()
        }
        player.pause()
        isPlaying = false
        loading = false
    }

    private func playCurrent(startAt: Double = 0) {
        guard let song = current else { return }
        let token = UUID()
        playToken = token
        fallbackTried = false
        progress = 0
        duration = Double(max(song.seconds, 1))
        loading = true
        isPlaying = false
        status = "正在取《\(song.title)》的音频地址…"
        record(song)
        KTVLog.add("listen: 取音频 \(song.bvid)")

        Task { @MainActor in
            let kind = ListenSource.shared.kind(of: song.bvid)
            do {
                if kind == .bili {
                    let info = try await BiliService.shared.audioTrack(for: song.bvid)
                    guard self.playToken == token else { return }
                    self.player.load(url: info.url, referer: info.referer)
                    self.player.play()
                    self.isPlaying = true
                    self.loading = false
                    self.status = ""
                    self.seekAfterLoad(startAt)
                    KTVLog.add("listen: 直连播放 \(song.bvid)")
                } else {
                    // 网易 / 酷我：走各自音源取直链
                    let url = try await ListenSource.shared.streamURL(for: song)
                    guard self.playToken == token else { return }
                    self.player.load(url: url,
                                     referer: ListenSource.headerReferer(kind),
                                     userAgent: ListenSource.userAgent)
                    self.player.play()
                    self.isPlaying = true
                    self.loading = false
                    self.status = ""
                    self.skipGuard = 0
                    self.seekAfterLoad(startAt)
                    KTVLog.add("listen: \(kind.title)直连播放 \(song.bvid)")
                }
            } catch {
                guard self.playToken == token else { return }
                self.loading = false
                self.isPlaying = false
                // 只剩试听片段这类：直接跳下一首，别让用户对着一条放不动的歌发呆
                if let e = error as? ListenSource.ListenError, case .previewOnly = e, self.skipGuard < 4 {
                    self.skipGuard += 1
                    self.status = "这首只有试听片段，已跳下一首"
                    KTVLog.add("listen: 试听片段跳过 \(song.bvid)")
                    self.next()
                    return
                }
                self.status = error.localizedDescription
                KTVLog.add("listen: 取音频失败 \(song.bvid) \(error.localizedDescription)")
            }
        }
    }

    /// 取到音频开播以后，把进度拨到上次停的地方（太靠前就不折腾了）
    private func seekAfterLoad(_ startAt: Double) {
        guard startAt > 5 else { return }
        player.seek(to: startAt)
        progress = startAt
        status = "从上次 \(ListenStore.timeText(startAt)) 接着放"
    }

    /// 直连那条 DASH 音频放不动时，退一步：把音轨下到本地再播
    /// （这是 B 站那套的兜底；网易 / 酷我的歌没有这条退路，取不到就直接报错）
    private func handlePlaybackFailure(_ msg: String) {
        guard let song = current, !fallbackTried else {
            loading = false
            isPlaying = false
            status = msg
            return
        }
        if ListenSource.shared.kind(of: song.bvid) != .bili {
            fallbackTried = true
            loading = false
            isPlaying = false
            status = msg
            return
        }
        fallbackTried = true
        loading = true
        status = "直连放不动，改成先下这条音轨再播…"
        let token = playToken
        KTVLog.add("listen: 直连失败，回落本地音轨 \(song.bvid) \(msg)")

        Task { @MainActor in
            do {
                let file = try await BiliService.shared.audioFile(for: song.bvid)
                guard self.playToken == token else { return }
                self.player.loadLocal(file)
                self.player.play()
                self.isPlaying = true
                self.loading = false
                self.status = ""
                KTVLog.add("listen: 本地音轨播放 \(song.bvid)")
            } catch {
                guard self.playToken == token else { return }
                self.loading = false
                self.isPlaying = false
                self.status = "这条音轨播不了：\(error.localizedDescription)"
            }
        }
    }

    // MARK: - 最近播放

    private func record(_ song: Song) {
        recent.removeAll { $0.bvid == song.bvid }
        recent.insert(song, at: 0)
        if recent.count > 40 { recent = Array(recent.prefix(40)) }
        saveRecent()
    }

    // MARK: - 收藏

    func isFavorite(_ song: Song) -> Bool {
        favorites.contains { $0.bvid == song.bvid }
    }

    func toggleFavorite(_ song: Song) {
        if favorites.contains(where: { $0.bvid == song.bvid }) {
            favorites.removeAll { $0.bvid == song.bvid }
        } else {
            favorites.insert(song, at: 0)
            if favorites.count > 200 { favorites = Array(favorites.prefix(200)) }
        }
        saveFavorites()
    }

    private func saveFavorites() {
        if let data = try? JSONEncoder().encode(favorites) {
            UserDefaults.standard.set(data, forKey: favKey)
        }
    }

    private func saveRecent() {
        if let data = try? JSONEncoder().encode(recent) {
            UserDefaults.standard.set(data, forKey: recentKey)
        }
    }

    /// 把播放列表和“当前第几首”写进本地，退出 App 再进来还在
    private func saveQueue(_ songs: [Song], _ idx: Int) {
        if let data = try? JSONEncoder().encode(songs) {
            UserDefaults.standard.set(data, forKey: queueKey)
        }
        UserDefaults.standard.set(idx, forKey: idxKey)
    }

    // MARK: - 删除 / 清空 / 排序

    /// 从收藏里删掉这几首
    func removeFavorites(_ bvids: Set<String>) {
        guard !bvids.isEmpty else { return }
        favorites.removeAll { bvids.contains($0.bvid) }
        saveFavorites()
    }

    func clearFavorites() {
        favorites.removeAll()
        saveFavorites()
    }

    /// 从最近播放里删掉这几首
    func removeRecent(_ bvids: Set<String>) {
        guard !bvids.isEmpty else { return }
        recent.removeAll { bvids.contains($0.bvid) }
        saveRecent()
    }

    func clearRecent() {
        recent.removeAll()
        saveRecent()
    }

    /// 从播放列表里删掉这几行（当前这首被删掉就停，别的就顺位往下走）
    func removeFromQueue(_ idxs: Set<Int>) {
        guard !idxs.isEmpty else { return }
        let cur = current
        let ids = idxs.compactMap { (i: Int) -> String? in
            (i >= 0 && i < queue.count) ? queue[i].bvid : nil
        }
        queue.removeAll { ids.contains($0.bvid) }
        if queue.isEmpty {
            index = -1
            player.stop()
            isPlaying = false
            progress = 0
            duration = 0
            return
        }
        if let cur = cur, let ni = queue.firstIndex(where: { $0.bvid == cur.bvid }) {
            index = ni
        } else {
            index = min(max(index, 0), queue.count - 1)
            playCurrent()
        }
    }

    func clearQueue() {
        queue.removeAll()
        index = -1
        player.stop()
        isPlaying = false
        progress = 0
        duration = 0
        status = ""
    }

    /// 播放列表排序：0 原样、1 按歌名、2 按歌手。当前这首留在队列里接着放
    func resortQueue(_ mode: Int) {
        guard queue.count > 1 else { return }
        switch mode {
        case 1: queue.sort { $0.title < $1.title }
        case 2: queue.sort { $0.author < $1.author }
        default: return
        }
        if let cur = current, let ni = queue.firstIndex(where: { $0.bvid == cur.bvid }) {
            index = ni
        }
    }

    static func loadFavorites() -> [Song] {
        guard let data = UserDefaults.standard.data(forKey: "ktv.listen.favorites"),
              let songs = try? JSONDecoder().decode([Song].self, from: data) else { return [] }
        return songs
    }

    static func loadRecent() -> [Song] {
        guard let data = UserDefaults.standard.data(forKey: "ktv.listen.recent"),
              let songs = try? JSONDecoder().decode([Song].self, from: data) else { return [] }
        return songs
    }
}
