import Foundation

/// Single-syllable conversion works entirely inside the extension. No history
/// or document context is needed for candidate ranking.
struct PinyinIndex {
    private let table: [String: String]
    private let phrases = [
        "nihao":"你好", "xiexie":"谢谢", "zhongwen":"中文", "shuru":"输入", "zhongguo":"中国",
        "pinyin":"拼音", "pingguo":"苹果", "shouxie":"手写", "chazhao":"查找", "shijian":"时间",
        "dakai":"打开", "sousuo":"搜索", "guanbi":"关闭", "shezhi":"设置", "wenjian":"文件",
        "zaijian":"再见", "youjian":"邮件", "mingtian":"明天",
        "lianjie":"连接", "jianpan":"键盘", "gongzuo":"工作", "tupian":"图片", "beiwanglu":"备忘录"
    ]
    init(contents: String) {
        var map: [String:String] = [:]
        for line in contents.split(separator:"\n") where !line.hasPrefix("#") {
            let parts = line.split(separator:"\t")
            if parts.count == 2 { map[String(parts[0])] = String(parts[1]) }
        }
        table = map
    }

    struct Choice: Hashable {
        let text: String
        let consumed: Int
    }

    /// Commit every remaining syllable before punctuation, preserving any
    /// unrecognized suffix as literal letters rather than reordering it.
    func completion(_ text: String) -> String {
        var rest = text
        var result = ""
        while let first = candidates(rest).first {
            result += first.text
            rest.removeFirst(first.consumed)
        }
        return result + rest
    }

    func candidates(_ text: String) -> [Choice] {
        guard !text.isEmpty, text.utf8.count <= 40,
              text.utf8.allSatisfy({ (97...122).contains($0) }) else { return [] }
        var list: [Choice] = []
        // Keep shorter syllables accessible for ambiguous boundaries such as
        // "fangan" (fang + an or fan + gan).
        var alternatives = [(Int, String)]()
        for length in stride(from:min(text.count,12),through:1,by:-1) {
            let key = String(text.prefix(length))
            if let phrase = phrases[key] { list.append(Choice(text:phrase,consumed:length)) }
            if let values = table[key] { alternatives.append((length,values)) }
        }
        for (length,values) in alternatives {
            list += values.prefix(8).map { Choice(text:String($0),consumed:length) }
        }
        for (length,values) in alternatives {
            list += values.dropFirst(8).map { Choice(text:String($0),consumed:length) }
        }
        return list
    }
}
