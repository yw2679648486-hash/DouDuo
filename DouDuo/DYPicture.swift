import Foundation

/// 图文分很多种，只记「喜不喜欢图文」没有用：爱看动漫图的人不一定爱看穿搭图。
/// 每条图文认出两样：拍的画的是什么（动漫、萌宠…）、是哪种形式（梗图、壁纸、漫画…），喜好分开记。
/// 依据：话题最准，其次是抖音自己分的类，再次是标题里的字。
enum DYPicture {
    struct Kind {
        let name: String
        /// 对应抖音的大类：没看过这种图时，先按对这一大类视频的喜好来猜
        var tops: [String] = []
        /// 看到就能认定的词；开头带 = 的要整个话题一模一样
        let words: [String]
        /// 只能算有点像的词
        var hints: [String] = []
        /// 去搜图文时用的词，轮着用
        let searches: [String]
    }

    /// 「我的喜好」和「不感兴趣」里指所有图文
    static let all = "p:图文"
    static let other = "其他图文"

    /// 形式。认定了就按形式归类：动漫梗图算梗图
    static let forms: [Kind] = [
        Kind(name: "梗图", words: ["梗图", "表情包", "沙雕图", "搞笑图", "神图", "聊天记录", "神评", "斗图", "meme", "玩梗", "热梗", "笑话", "地狱笑话"],
             hints: ["搞笑", "沙雕", "抽象", "段子", "整活", "离谱", "笑死"], searches: ["梗图", "搞笑图片", "沙雕图"]),
        Kind(name: "漫画", words: ["漫画", "条漫", "四格", "韩漫"], searches: ["漫画", "条漫"]),
        Kind(name: "cos图", words: ["cosplay", "=cos", "cos正片", "cos返图", "漫展返图", "coser"], hints: ["漫展"], searches: ["cos正片", "漫展返图"]),
        Kind(name: "壁纸头像", words: ["壁纸", "头像", "背景图", "屏保", "锁屏", "情头", "取图", "抱图"], hints: ["高清图", "美图", "主页背景"],
             searches: ["高清壁纸", "头像", "手机壁纸"]),
        Kind(name: "文案语录", words: ["文案", "语录", "句子", "书摘", "摘抄", "小说推文", "金句"], hints: ["诗词", "治愈系"], searches: ["文案图片", "句子摘抄"]),
        Kind(name: "绘画手作", words: ["插画", "绘画", "画画", "手绘", "板绘", "临摹", "速写", "素描", "水彩", "手作", "手工", "拼豆", "钩织", "手账", "粘土"],
             searches: ["插画", "手绘"]),
        Kind(name: "教程干货", words: ["教程", "干货", "知识点", "保姆级", "学习笔记", "避坑"], hints: ["攻略", "技巧", "清单", "方法"], searches: ["干货图文", "教程图文"]),
        Kind(name: "好物测评", words: ["好物", "测评", "开箱", "种草", "红黑榜", "平替"], searches: ["好物分享图文"])
    ]
    /// 这几种形式本身就是看点；绘画、教程、测评主要还是看内容（美食教程算美食图）
    private static let leading: Set<String> = ["梗图", "漫画", "cos图", "壁纸头像", "文案语录"]

    /// 内容
    static let subjects: [Kind] = [
        Kind(name: "动漫图", tops: ["二次元"], words: ["动漫", "二次元", "番剧", "新番", "同人", "手办", "谷子", "吃谷", "痛包", "日漫", "国漫", "纸片人", "初音", "鬼灭", "海贼王", "火影", "柯南", "咒术回战", "芙莉莲", "哆啦a梦", "吉伊卡哇", "vtuber", "虚拟主播", "漫画", "cosplay"],
             hints: ["动画", "三丽鸥", "漫展", "插画"], searches: ["动漫图片", "二次元图片", "动漫插画"]),
        Kind(name: "游戏图", tops: ["游戏"], words: ["游戏", "原神", "崩坏", "星穹铁道", "鸣潮", "绝区零", "王者荣耀", "和平精英", "英雄联盟", "我的世界", "明日方舟", "蔚蓝档案", "光遇", "蛋仔派对", "第五人格", "steam", "燕云十六声", "三角洲行动", "无畏契约", "恋与深空"],
             searches: ["游戏图文", "游戏截图"]),
        Kind(name: "萌宠图", tops: ["萌宠"], words: ["萌宠", "宠物", "猫咪", "小猫", "猫猫", "狗狗", "小狗", "修勾", "铲屎官", "仓鼠", "柯基", "金毛", "布偶猫", "=猫", "=狗"], searches: ["猫咪图片", "萌宠图片"]),
        Kind(name: "美食图", tops: ["美食"], words: ["美食", "菜谱", "食谱", "家常菜", "甜品", "烘焙", "探店", "减脂餐", "奶茶", "咖啡"], hints: ["早餐", "晚餐"], searches: ["美食图片", "食谱图文"]),
        Kind(name: "穿搭美妆图", tops: ["时尚"], words: ["穿搭", "ootd", "美妆", "化妆", "妆容", "美甲", "发型", "护肤", "口红"], hints: ["显瘦"], searches: ["穿搭图片", "妆容图文"]),
        Kind(name: "风景旅行图", tops: ["旅游"], words: ["风景", "旅行", "旅游", "日落", "晚霞", "星空", "雪山", "大海", "扫街", "胶片"], hints: ["摄影", "随手拍"], searches: ["风景图片", "旅行摄影"]),
        Kind(name: "人像图", tops: ["随拍"], words: ["写真", "自拍", "人像", "拍照姿势", "颜值"], hints: ["氛围感", "小姐姐", "帅哥", "美女"], searches: ["写真", "人像摄影"]),
        Kind(name: "明星影视图", tops: ["明星八卦", "影视", "综艺"], words: ["明星", "爱豆", "追星", "路透", "生图", "剧照", "电影", "电视剧", "追剧", "kpop", "饭拍"], searches: ["明星图片", "剧照"]),
        Kind(name: "知识图", tops: ["科普", "校园教育", "人文社科", "医疗健康", "财经", "个人管理"], words: ["考研", "高考", "英语", "历史", "科普", "冷知识", "法律", "理财", "职场", "面试", "养生"], hints: ["学习", "健康"], searches: ["冷知识图文", "知识图文"]),
        Kind(name: "数码图", tops: ["科技"], words: ["数码", "手机推荐", "iphone", "电脑", "相机", "耳机"], hints: ["科技"], searches: ["数码图文"]),
        Kind(name: "汽车图", tops: ["汽车"], words: ["汽车", "跑车", "机车", "摩托", "改装车"], searches: ["汽车图片"]),
        Kind(name: "运动健身图", tops: ["体育", "健身"], words: ["健身", "跑步", "篮球", "足球", "nba", "瑜伽", "减肥"], searches: ["健身图文", "球星图片"]),
        Kind(name: "居家图", tops: ["居家"], words: ["家居", "装修", "收纳", "租房改造", "绿植", "养花"], searches: ["家居图片", "收纳图文"]),
        Kind(name: "情感生活图", tops: ["情感", "亲子"], words: ["恋爱", "情侣", "情感", "婚姻", "闺蜜"], hints: ["日常", "生活碎片", "生活记录"], searches: ["情感图文", "生活碎片"])
    ]

    struct Labels: Equatable {
        /// 内容、形式，认不出就是空的
        var subject: String?
        var form: String?
        /// 归到哪一种：打散、提问都按它算
        var main: String
        var top: String?
    }

    static func labels(_ a: DYAweme) -> Labels {
        let tags = a.hashtagNames ?? [], cats = a.categories ?? []
        let key = "\(a.id)|\(a.desc.utf8.count)|\(tags.first ?? "")|\(cats.first ?? "")"
        lock.lock()
        if let hit = cache[key] { lock.unlock(); return hit }
        lock.unlock()
        let out = read(tags: tags, title: a.desc, categories: cats)
        lock.lock()
        if cache.count > 1500 { cache = [:] }
        cache[key] = out
        lock.unlock()
        return out
    }
    private static let lock = NSLock()
    nonisolated(unsafe) private static var cache: [String: Labels] = [:]

    private static func read(tags: [String], title: String, categories: [String]) -> Labels {
        // 标题里也带着「#话题」，先去掉，不然同一个词算两遍
        var text = title.lowercased()
        for t in tags.map({ $0.lowercased() }).sorted(by: { $0.count > $1.count }) { text = text.replacingOccurrences(of: "#" + t, with: " ") }
        let tagText = "#" + tags.map { $0.lowercased() }.joined(separator: "#") + "#"
        let form = best(forms, tagText, text, [])
        let subject = best(subjects, tagText, text, categories)
        let top = categories.first ?? subject?.kind.tops.first
        let name = subject?.kind.name ?? categories.first.map { $0 + "图" }
        let leads = form.map { leading.contains($0.kind.name) && $0.score >= 2 } ?? false
        return Labels(subject: name, form: form?.kind.name, main: (leads ? form?.kind.name : nil) ?? name ?? form?.kind.name ?? other, top: top)
    }

    private static func best(_ kinds: [Kind], _ tags: String, _ title: String, _ categories: [String]) -> (kind: Kind, score: Double)? {
        var out: (kind: Kind, score: Double)?
        for k in kinds {
            var s = 0.0
            for w in k.words {
                if w.hasPrefix("=") { if tags.contains("#" + w.dropFirst() + "#") { s += 3 } }
                else if tags.contains(w) { s += 3 } else if title.contains(w) { s += 2 }
                if s >= 6 { break }
            }
            for w in k.hints where tags.contains(w) || title.contains(w) { s += 1; break }
            if let c = categories.first, k.tops.contains(c) { s += 4 }
            if s > (out?.score ?? 0) { out = (k, s) }
        }
        return out
    }

    /// 某个话题说的是哪种内容（芙莉莲 → 动漫图）
    static func subject(ofTopic name: String) -> String? {
        best(subjects, "#" + name.lowercased() + "#", "", []).flatMap { $0.score >= 3 ? $0.kind.name : nil }
    }

    /// 看得多仔细：停的时间和翻了几张各算一半，1 = 每张都正常看过
    static func part(seconds: Double, seen: Int, total: Int) -> Double {
        let time = min(max(seconds, 0) / (2 + 1.5 * Double(min(max(total, 1), 10))), 2)
        guard total > 1 else { return time }
        return 0.5 * time + 0.5 * Double(min(max(seen, 1), total)) / Double(total)
    }
}

extension DYAweme {
    var isPicture: Bool { live == nil && !images.isEmpty }
}
