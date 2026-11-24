import Foundation

/// 一首歌（来自 B 站搜索结果）
struct Song: Identifiable, Codable, Hashable {
    var id: UUID
    var bvid: String
    var title: String
    var author: String
    var duration: String
    var cover: String

    init(id: UUID = UUID(), bvid: String, title: String, author: String, duration: String, cover: String) {
        self.id = id
        self.bvid = bvid
        self.title = title
        self.author = author
        self.duration = duration
        self.cover = cover
    }

    /// 从 B 站搜索接口的一条结果转换；不是正常视频（没有 bvid）就丢弃
    init?(json d: [String: Any]) {
        guard let bvid = d["bvid"] as? String, !bvid.isEmpty else { return nil }
        var pic = (d["pic"] as? String) ?? ""
        if pic.hasPrefix("//") { pic = "https:" + pic }
        self.init(bvid: bvid,
                  title: Song.cleanTitle((d["title"] as? String) ?? ""),
                  author: (d["author"] as? String) ?? "",
                  duration: (d["duration"] as? String) ?? "",
                  cover: pic)
    }

    /// 搜索结果标题里可能带 <em> 高亮标签和 HTML 实体，清掉
    static func cleanTitle(_ raw: String) -> String {
        var text = raw.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        let entities = ["&quot;": "\"", "&#39;": "'", "&amp;": "&", "&lt;": "<", "&gt;": ">", "&nbsp;": " "]
        for (k, v) in entities {
            text = text.replacingOccurrences(of: k, with: v)
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// "4:30" / "1:04:30" 转秒；解析不出来返回 0
    var seconds: Int {
        let parts = duration.split(separator: ":").compactMap { Int($0) }
        switch parts.count {
        case 3: return parts[0] * 3600 + parts[1] * 60 + parts[2]
        case 2: return parts[0] * 60 + parts[1]
        default: return 0
        }
    }
}
