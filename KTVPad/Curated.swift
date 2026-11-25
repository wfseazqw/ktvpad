import SwiftUI

// MARK: - 歌手

struct SingerEntry: Identifiable {
    let id = UUID()
    let name: String
    let letter: String     // 拼音首字母，用于 A-Z 索引
    let group: String      // 推荐歌星 / 华语男星 / 华语女星 / 乐队组合 / 歌坛巨星
}

enum SingerData {
    static let all: [SingerEntry] = [
        // 推荐歌星
        SingerEntry(name: "周杰伦", letter: "Z", group: "推荐歌星"),
        SingerEntry(name: "林俊杰", letter: "L", group: "推荐歌星"),
        SingerEntry(name: "陈奕迅", letter: "C", group: "推荐歌星"),
        SingerEntry(name: "张学友", letter: "Z", group: "推荐歌星"),
        SingerEntry(name: "刘德华", letter: "L", group: "推荐歌星"),
        SingerEntry(name: "邓紫棋", letter: "D", group: "推荐歌星"),
        SingerEntry(name: "薛之谦", letter: "X", group: "推荐歌星"),
        SingerEntry(name: "李荣浩", letter: "L", group: "推荐歌星"),
        SingerEntry(name: "毛不易", letter: "M", group: "推荐歌星"),
        SingerEntry(name: "周深", letter: "Z", group: "推荐歌星"),
        SingerEntry(name: "张碧晨", letter: "Z", group: "推荐歌星"),
        SingerEntry(name: "汪苏泷", letter: "W", group: "推荐歌星"),
        SingerEntry(name: "孙燕姿", letter: "S", group: "推荐歌星"),
        SingerEntry(name: "王菲", letter: "W", group: "推荐歌星"),
        SingerEntry(name: "五月天", letter: "W", group: "推荐歌星"),
        SingerEntry(name: "Beyond", letter: "B", group: "推荐歌星"),
        SingerEntry(name: "凤凰传奇", letter: "F", group: "推荐歌星"),
        SingerEntry(name: "许巍", letter: "X", group: "推荐歌星"),
        SingerEntry(name: "朴树", letter: "P", group: "推荐歌星"),
        SingerEntry(name: "梁静茹", letter: "L", group: "推荐歌星"),

        // 华语男星
        SingerEntry(name: "刀郎", letter: "D", group: "华语男星"),
        SingerEntry(name: "伍佰", letter: "W", group: "华语男星"),
        SingerEntry(name: "王杰", letter: "W", group: "华语男星"),
        SingerEntry(name: "谭咏麟", letter: "T", group: "华语男星"),
        SingerEntry(name: "李克勤", letter: "L", group: "华语男星"),
        SingerEntry(name: "张信哲", letter: "Z", group: "华语男星"),
        SingerEntry(name: "任贤齐", letter: "R", group: "华语男星"),
        SingerEntry(name: "赵雷", letter: "Z", group: "华语男星"),
        SingerEntry(name: "祁隆", letter: "Q", group: "华语男星"),
        SingerEntry(name: "郑源", letter: "Z", group: "华语男星"),
        SingerEntry(name: "张宇", letter: "Z", group: "华语男星"),
        SingerEntry(name: "郭少杰", letter: "G", group: "华语男星"),
        SingerEntry(name: "马健涛", letter: "M", group: "华语男星"),
        SingerEntry(name: "高安", letter: "G", group: "华语男星"),
        SingerEntry(name: "海来阿木", letter: "H", group: "华语男星"),
        SingerEntry(name: "腾格尔", letter: "T", group: "华语男星"),
        SingerEntry(name: "韩磊", letter: "H", group: "华语男星"),
        SingerEntry(name: "刘和刚", letter: "L", group: "华语男星"),
        SingerEntry(name: "阎维文", letter: "Y", group: "华语男星"),
        SingerEntry(name: "小沈阳", letter: "X", group: "华语男星"),
        SingerEntry(name: "阿宝", letter: "A", group: "华语男星"),
        SingerEntry(name: "李宗盛", letter: "L", group: "华语男星"),
        SingerEntry(name: "罗大佑", letter: "L", group: "华语男星"),
        SingerEntry(name: "张雨生", letter: "Z", group: "华语男星"),
        SingerEntry(name: "陈百强", letter: "C", group: "华语男星"),
        SingerEntry(name: "周华健", letter: "Z", group: "华语男星"),
        SingerEntry(name: "王琪", letter: "W", group: "华语男星"),

        // 华语女星
        SingerEntry(name: "邓丽君", letter: "D", group: "华语女星"),
        SingerEntry(name: "陈瑞", letter: "C", group: "华语女星"),
        SingerEntry(name: "卓依婷", letter: "Z", group: "华语女星"),
        SingerEntry(name: "刘若英", letter: "L", group: "华语女星"),
        SingerEntry(name: "林忆莲", letter: "L", group: "华语女星"),
        SingerEntry(name: "张惠妹", letter: "Z", group: "华语女星"),
        SingerEntry(name: "蔡依林", letter: "C", group: "华语女星"),
        SingerEntry(name: "莫文蔚", letter: "M", group: "华语女星"),
        SingerEntry(name: "田馥甄", letter: "T", group: "华语女星"),
        SingerEntry(name: "杨丞琳", letter: "Y", group: "华语女星"),
        SingerEntry(name: "张靓颖", letter: "Z", group: "华语女星"),
        SingerEntry(name: "李宇春", letter: "L", group: "华语女星"),
        SingerEntry(name: "韩红", letter: "H", group: "华语女星"),
        SingerEntry(name: "祖海", letter: "Z", group: "华语女星"),
        SingerEntry(name: "宋祖英", letter: "S", group: "华语女星"),
        SingerEntry(name: "乌兰图雅", letter: "W", group: "华语女星"),
        SingerEntry(name: "降央卓玛", letter: "J", group: "华语女星"),
        SingerEntry(name: "乌兰托娅", letter: "W", group: "华语女星"),
        SingerEntry(name: "云朵", letter: "Y", group: "华语女星"),
        SingerEntry(name: "张韶涵", letter: "Z", group: "华语女星"),
        SingerEntry(name: "杨钰莹", letter: "Y", group: "华语女星"),

        // 乐队组合
        SingerEntry(name: "苏打绿", letter: "S", group: "乐队组合"),
        SingerEntry(name: "逃跑计划", letter: "T", group: "乐队组合"),
        SingerEntry(name: "痛仰乐队", letter: "T", group: "乐队组合"),
        SingerEntry(name: "黑豹乐队", letter: "H", group: "乐队组合"),
        SingerEntry(name: "唐朝乐队", letter: "T", group: "乐队组合"),
        SingerEntry(name: "二手玫瑰", letter: "E", group: "乐队组合"),
        SingerEntry(name: "房东的猫", letter: "F", group: "乐队组合"),
        SingerEntry(name: "好妹妹", letter: "H", group: "乐队组合"),
        SingerEntry(name: "玖月奇迹", letter: "J", group: "乐队组合"),
        SingerEntry(name: "S.H.E", letter: "S", group: "乐队组合"),

        // 歌坛巨星
        SingerEntry(name: "梅艳芳", letter: "M", group: "歌坛巨星"),
        SingerEntry(name: "张国荣", letter: "Z", group: "歌坛巨星"),
        SingerEntry(name: "黄家驹", letter: "H", group: "歌坛巨星"),
        SingerEntry(name: "徐小凤", letter: "X", group: "歌坛巨星"),
        SingerEntry(name: "甄妮", letter: "Z", group: "歌坛巨星"),
        SingerEntry(name: "叶倩文", letter: "Y", group: "歌坛巨星"),
        SingerEntry(name: "陈慧娴", letter: "C", group: "歌坛巨星"),
        SingerEntry(name: "关淑怡", letter: "G", group: "歌坛巨星")
    ]

    static let tabs = ["推荐歌星", "华语男星", "华语女星", "乐队组合", "歌坛巨星", "更多"]

    /// “更多”= 全部歌手；其余按分组过滤。统一按首字母、再按名字排序，A-Z 索引才对得上
    static func list(tab: String) -> [SingerEntry] {
        let base = tab == "更多" ? all : all.filter { $0.group == tab }
        return base.sorted { ($0.letter, $0.name) < ($1.letter, $1.name) }
    }

    static let letters: [String] = "ABCDEFGHIJKLMNOPQRSTUVWXYZ".map { String($0) }
}

// MARK: - 分类

struct CategoryEntry: Identifiable {
    let id = UUID()
    let title: String
    let keyword: String
    let tag: String
}

enum CategoryData {
    static let items: [CategoryEntry] = [
        CategoryEntry(title: "DJ", keyword: "DJ 伴奏", tag: "热门"),
        CategoryEntry(title: "生日", keyword: "生日 歌曲 伴奏", tag: "节日"),
        CategoryEntry(title: "儿歌", keyword: "儿歌 伴奏", tag: "亲子"),
        CategoryEntry(title: "军旅", keyword: "军旅歌曲 伴奏", tag: "军旅"),
        CategoryEntry(title: "影视", keyword: "影视金曲 伴奏", tag: "影视"),
        CategoryEntry(title: "对唱", keyword: "情歌对唱 伴奏", tag: "对唱"),
        CategoryEntry(title: "民歌", keyword: "民歌 伴奏", tag: "民歌"),
        CategoryEntry(title: "戏曲", keyword: "戏曲 伴奏", tag: "戏曲"),
        CategoryEntry(title: "经典老歌", keyword: "经典老歌 伴奏", tag: "怀旧"),
        CategoryEntry(title: "情歌", keyword: "伤感情歌 伴奏", tag: "情歌"),
        CategoryEntry(title: "校园", keyword: "校园民谣 伴奏", tag: "青春"),
        CategoryEntry(title: "摇滚", keyword: "摇滚 伴奏", tag: "摇滚"),
        CategoryEntry(title: "粤语", keyword: "粤语经典 伴奏", tag: "粤语"),
        CategoryEntry(title: "闽南语", keyword: "闽南语 伴奏", tag: "闽南语"),
        CategoryEntry(title: "主旋律", keyword: "主旋律 歌曲 伴奏", tag: "主旋律")
    ]
}

// MARK: - 歌单

struct PlaylistEntry: Identifiable {
    let id = UUID()
    let title: String
    let keyword: String
    let tags: [String]
    let colors: [Color]
}

enum PlaylistData {
    static let items: [PlaylistEntry] = [
        PlaylistEntry(title: "抖音热歌", keyword: "抖音热歌 伴奏", tags: ["抖音", "热门"],
                      colors: [Color(red: 0.10, green: 0.55, blue: 0.52), Color(red: 0.09, green: 0.33, blue: 0.45)]),
        PlaylistEntry(title: "把人生揉进一张歌单", keyword: "人生 感悟 歌曲 伴奏", tags: ["必点", "精选"],
                      colors: [Color(red: 0.20, green: 0.24, blue: 0.32), Color(red: 0.10, green: 0.13, blue: 0.20)]),
        PlaylistEntry(title: "经典老歌100首", keyword: "经典老歌 伴奏", tags: ["怀旧", "必点"],
                      colors: [Color(red: 0.30, green: 0.42, blue: 0.50), Color(red: 0.13, green: 0.20, blue: 0.30)]),
        PlaylistEntry(title: "恭喜发财", keyword: "恭喜发财 伴奏", tags: ["节日", "新年", "祝福"],
                      colors: [Color(red: 0.72, green: 0.12, blue: 0.15), Color(red: 0.45, green: 0.08, blue: 0.16)]),
        PlaylistEntry(title: "歌剧·音乐剧", keyword: "音乐剧 选段 伴奏", tags: ["影视", "音乐剧"],
                      colors: [Color(red: 0.32, green: 0.30, blue: 0.28), Color(red: 0.14, green: 0.14, blue: 0.16)]),
        PlaylistEntry(title: "怀念青春", keyword: "青春 校园 歌曲 伴奏", tags: ["怀旧"],
                      colors: [Color(red: 0.62, green: 0.52, blue: 0.30), Color(red: 0.34, green: 0.27, blue: 0.16)]),
        PlaylistEntry(title: "新年新气象", keyword: "新年 歌曲 伴奏", tags: ["新年", "祝福"],
                      colors: [Color(red: 0.70, green: 0.16, blue: 0.18), Color(red: 0.38, green: 0.10, blue: 0.14)]),
        PlaylistEntry(title: "一个城市一首歌", keyword: "城市 民谣 伴奏", tags: ["民谣", "情怀"],
                      colors: [Color(red: 0.36, green: 0.34, blue: 0.31), Color(red: 0.16, green: 0.16, blue: 0.17)]),
        PlaylistEntry(title: "一唱就老了", keyword: "岁月 老歌 伴奏", tags: ["怀旧", "岁月"],
                      colors: [Color(red: 0.20, green: 0.42, blue: 0.55), Color(red: 0.10, green: 0.22, blue: 0.33)]),
        PlaylistEntry(title: "当年红遍大街小巷的歌", keyword: "网络神曲 伴奏", tags: ["必点", "神曲"],
                      colors: [Color(red: 0.28, green: 0.28, blue: 0.30), Color(red: 0.12, green: 0.12, blue: 0.14)]),
        PlaylistEntry(title: "圣诞快乐", keyword: "圣诞 歌曲 伴奏", tags: ["节日", "圣诞"],
                      colors: [Color(red: 0.16, green: 0.34, blue: 0.55), Color(red: 0.08, green: 0.18, blue: 0.35)]),
        PlaylistEntry(title: "团建必点", keyword: "团建 歌曲 伴奏", tags: ["团建", "活动"],
                      colors: [Color(red: 0.20, green: 0.22, blue: 0.48), Color(red: 0.10, green: 0.12, blue: 0.30)]),
        PlaylistEntry(title: "锦绣中华", keyword: "我爱你中国 伴奏", tags: ["主旋律", "合唱"],
                      colors: [Color(red: 0.66, green: 0.12, blue: 0.12), Color(red: 0.33, green: 0.06, blue: 0.12)]),
        PlaylistEntry(title: "花好月圆", keyword: "花好月圆 伴奏", tags: ["民歌", "喜庆"],
                      colors: [Color(red: 0.28, green: 0.36, blue: 0.55), Color(red: 0.13, green: 0.18, blue: 0.32)]),
        PlaylistEntry(title: "儿童节", keyword: "儿歌 伴奏", tags: ["亲子", "节日"],
                      colors: [Color(red: 0.26, green: 0.55, blue: 0.62), Color(red: 0.12, green: 0.26, blue: 0.36)]),
        PlaylistEntry(title: "无奋斗不青春", keyword: "励志 歌曲 伴奏", tags: ["励志", "青春"],
                      colors: [Color(red: 0.16, green: 0.30, blue: 0.60), Color(red: 0.08, green: 0.14, blue: 0.33)]),
        PlaylistEntry(title: "劳动节·劳动者之歌", keyword: "劳动者 歌曲 伴奏", tags: ["节日", "劳动"],
                      colors: [Color(red: 0.70, green: 0.40, blue: 0.10), Color(red: 0.38, green: 0.20, blue: 0.08)])
    ]
}
