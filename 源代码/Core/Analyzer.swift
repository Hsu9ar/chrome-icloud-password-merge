import Foundation

struct AccountKey: Hashable {
    let site: ExactKey
    let username: ExactKey
}

enum Category: String, CaseIterable, Hashable {
    case conflict, chromeConflict, needsReview, chromeOnly, appleOnly, identical

    var name: String {
        switch self {
        case .conflict: return "密码冲突"
        case .chromeConflict: return "Chrome 内部冲突"
        case .needsReview: return "需核验"
        case .chromeOnly: return "Chrome 独有"
        case .appleOnly: return "iCloud 独有"
        case .identical: return "完全重复"
        }
    }
    /// 这些类别没有默认处理方式，必须由用户决定
    var needsDecision: Bool { self == .conflict || self == .chromeConflict || self == .needsReview }
}

enum Tag: String, CaseIterable, Hashable {
    case suspected, sameSiteOtherUser, chromeDuplicate, appleDuplicate, appleConflict, emptyUsername, noteDiffers

    var name: String {
        switch self {
        case .suspected: return "疑似同一账号"
        case .sameSiteOtherUser: return "同网站其他用户名"
        case .chromeDuplicate: return "Chrome 内部重复"
        case .appleDuplicate: return "iCloud 内部重复"
        case .appleConflict: return "iCloud 内有多个密码"
        case .emptyUsername: return "用户名为空"
        case .noteDiffers: return "Chrome 备注未在 iCloud 中"
        }
    }
}

enum Choice: Hashable {
    /// 保留 iCloud 现状，不迁移 Chrome 的记录
    case keepApple
    /// 采用 Chrome 密码：iCloud 已有该账号，只能人工修改
    case replaceWithChrome
    /// 全部保留：能新增的写入 CSV，其余进入人工清单
    case keepBoth
    /// 只迁移选中的那个 Chrome 密码
    case importChosen
    /// 暂不处理
    case later
}

struct Decision: Equatable {
    var choice: Choice
    /// Chrome 有多个不同密码时，用户选中的那一条
    var chosen: PasswordRecord.ID?
}

/// 一个账号 =（同一网站，同一用户名）在两边的全部记录
struct AccountItem: Identifiable {
    struct Relation: Hashable {
        let key: AccountKey
        let reason: String
    }

    let id: AccountKey
    let chrome: [PasswordRecord]
    let apple: [PasswordRecord]
    var category: Category = .identical
    var tags: Set<Tag> = []
    var relations: [Relation] = []
    /// 需要核验的原因（不含疑似关系）
    var warnings: [String] = []

    /// 每个不同的 Chrome 密码取一条代表（优先带备注的）
    let chromeDistinct: [PasswordRecord]
    let appleDistinct: [PasswordRecord]

    init(id: AccountKey, chrome: [PasswordRecord], apple: [PasswordRecord]) {
        self.id = id
        self.chrome = chrome
        self.apple = apple
        chromeDistinct = Self.representatives(chrome)
        appleDistinct = Self.representatives(apple)
    }

    var any: PasswordRecord { chrome.first ?? apple[0] }
    var site: Site { any.site }
    var username: String { any.username }
    var title: String { any.displayTitle }

    static func representatives(_ records: [PasswordRecord]) -> [PasswordRecord] {
        var order: [ExactKey] = [], best: [ExactKey: PasswordRecord] = [:]
        for r in records {
            if let current = best[r.password.key] {
                if current.note.isEmpty && !r.note.isEmpty { best[r.password.key] = r }
            } else {
                order.append(r.password.key)
                best[r.password.key] = r
            }
        }
        return order.compactMap { best[$0] }
    }
}

struct Analysis {
    let items: [AccountItem]
    let byKey: [AccountKey: AccountItem]

    func relatedApple(_ item: AccountItem) -> [PasswordRecord] {
        item.relations.compactMap { byKey[$0.key] }.flatMap(\.apple)
    }

    func choices(for item: AccountItem) -> [Choice] {
        switch item.category {
        case .identical, .appleOnly: return []
        case .conflict: return [.keepApple, .replaceWithChrome, .keepBoth, .later]
        case .chromeConflict, .needsReview, .chromeOnly:
            var c: [Choice] = [.keepApple]
            if !relatedApple(item).isEmpty { c.append(.replaceWithChrome) }
            if item.chromeDistinct.count > 1 { c.append(.importChosen) }
            c += [.keepBoth, .later]
            return c
        }
    }

    func label(_ choice: Choice, for item: AccountItem) -> String {
        let hasApple = !item.apple.isEmpty || !relatedApple(item).isEmpty
        switch choice {
        case .keepApple: return hasApple ? "保留 iCloud" : "不导入"
        case .replaceWithChrome: return "采用 Chrome"
        case .importChosen: return "只导入所选密码"
        case .keepBoth:
            if item.chromeDistinct.count > 1 && item.apple.isEmpty { return "全部保留" }
            return hasApple ? "两条均保留" : "导入 iCloud"
        case .later: return "暂不处理"
        }
    }

    /// 只有“Chrome 独有”带默认建议；其余需要人工决定的类别返回 nil
    static func effective(_ item: AccountItem, _ decisions: [AccountKey: Decision]) -> Decision? {
        if let d = decisions[item.id] { return d }
        return item.category == .chromeOnly ? Decision(choice: .keepBoth) : nil
    }

    /// “自动跳到下一个”的目标：按列表当前顺序向后找，到末尾后从头继续。
    /// 只找同一性质（需要决定 / 已有默认建议）且用户还没碰过的账号；“暂不处理”算已经看过，不会反复跳回。
    static func nextUndecided(after current: AccountKey, in list: [AccountItem], _ decisions: [AccountKey: Decision]) -> AccountKey? {
        guard let i = list.firstIndex(where: { $0.id == current }) else { return nil }
        let kind = list[i].category.needsDecision
        return (list[(i + 1)...] + list[..<i]).first {
            $0.category.needsDecision == kind && $0.category != .identical && $0.category != .appleOnly && decisions[$0.id] == nil
        }?.id
    }

    static func isPending(_ item: AccountItem, _ decisions: [AccountKey: Decision]) -> Bool {
        guard item.category != .identical, item.category != .appleOnly else { return false }
        guard let d = effective(item, decisions) else { return true }
        return d.choice == .later
    }
}

enum Analyzer {
    static func analyze(chrome: [PasswordRecord], apple: [PasswordRecord]) -> Analysis {
        var order: [AccountKey] = []
        var groups: [AccountKey: (chrome: [PasswordRecord], apple: [PasswordRecord])] = [:]
        for r in chrome + apple {
            let key = AccountKey(site: r.site.key, username: ExactKey(r.username))
            if groups[key] == nil { order.append(key); groups[key] = ([], []) }
            if r.source == .chrome { groups[key]!.chrome.append(r) } else { groups[key]!.apple.append(r) }
        }
        var items = order.map { AccountItem(id: $0, chrome: groups[$0]!.chrome, apple: groups[$0]!.apple) }

        var relations: [Int: [AccountKey: String]] = [:]
        func relate(_ buckets: [[Int]], _ reason: String, where valid: (AccountItem, AccountItem) -> Bool) {
            for bucket in buckets where bucket.count > 1 {
                for a in bucket {
                    for b in bucket where a != b && valid(items[a], items[b]) {
                        if relations[a, default: [:]][items[b].id] == nil { relations[a, default: [:]][items[b].id] = reason }
                    }
                }
            }
        }
        func buckets(_ keys: (AccountItem) -> [String]) -> [[Int]] {
            var map: [ExactKey: [Int]] = [:]
            for (i, item) in items.enumerated() {
                for k in Set(keys(item).map(ExactKey.init)) { map[k, default: []].append(i) }
            }
            return Array(map.values)
        }
        func siteText(_ item: AccountItem) -> String { String(decoding: item.id.site.bytes, as: UTF8.self) }
        func passwords(_ item: AccountItem) -> Set<ExactKey> {
            Set((item.chrome + item.apple).filter { !$0.password.isEmpty }.map(\.password.key))
        }
        func sharesPassword(_ a: AccountItem, _ b: AccountItem) -> Bool { !passwords(a).isDisjoint(with: passwords(b)) }

        // 同网站，用户名只有大小写、空格或字符写法不同
        relate(buckets { [siteText($0) + "\0" + looseUsername($0.username)] },
               "同一网站，用户名仅大小写、空格或字符写法不同") { _, _ in true }
        // 同网站，一方没有用户名，但密码相同
        relate(buckets { item in passwords(item).map { siteText(item) + "\0" + String(decoding: $0.bytes, as: UTF8.self) } },
               "同一网站且密码相同，其中一条没有用户名") { $0.username.isEmpty != $1.username.isEmpty }
        // 同主域名的不同子域名 / 端口 / 安卓应用
        relate(buckets { item in item.site.baseDomain.map { [$0 + "\0" + looseUsername(item.username)] } ?? [] },
               "主域名相同但子域名、端口或应用不同，用户名相同") { a, b in
            a.id.site != b.id.site && (!a.username.isEmpty || sharesPassword(a, b))
        }
        // 同一主机名、不同端口（没有主域名的 IP、localhost 等）
        relate(buckets { item in
            guard item.site.kind == .web, item.site.baseDomain == nil else { return [] }
            let host = item.site.display.replacingOccurrences(of: #":\d+$"#, with: "", options: .regularExpression)
            return [host + "\0" + looseUsername(item.username)]
        }, "地址相同但端口不同，用户名相同") { a, b in
            a.id.site != b.id.site && (!a.username.isEmpty || sharesPassword(a, b))
        }
        // 同品牌不同后缀，要求用户名与密码都相同
        relate(buckets { item in item.site.brand.map { [$0 + "\0" + looseUsername(item.username)] } ?? [] },
               "域名后缀不同但名称相同，用户名和密码也相同") { a, b in
            a.site.baseDomain != b.site.baseDomain && !a.username.isEmpty && sharesPassword(a, b)
        }

        let usersPerSite = Dictionary(grouping: items.filter { $0.site.kind == .web || $0.site.kind == .androidApp }, by: \.id.site)
            .mapValues(\.count)

        for i in items.indices {
            items[i].relations = (relations[i] ?? [:]).map { .init(key: $0.key, reason: $0.value) }
                .sorted { ($0.reason, $0.key.site.bytes.count) < ($1.reason, $1.key.site.bytes.count) }
            classify(&items[i], usersOnSite: usersPerSite[items[i].id.site] ?? 1)
        }
        return Analysis(items: items, byKey: Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) }))
    }

    static func looseUsername(_ s: String) -> String {
        s.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCompatibilityMapping.lowercased()
    }

    private static func classify(_ item: inout AccountItem, usersOnSite: Int) {
        let c = Set(item.chromeDistinct.map(\.password.key)), a = Set(item.appleDistinct.map(\.password.key))

        if !item.relations.isEmpty { item.tags.insert(.suspected) }
        if usersOnSite > 1 { item.tags.insert(.sameSiteOtherUser) }
        if item.chrome.count > c.count { item.tags.insert(.chromeDuplicate) }
        if item.apple.count > a.count { item.tags.insert(.appleDuplicate) }
        if a.count > 1 { item.tags.insert(.appleConflict) }
        if item.username.isEmpty { item.tags.insert(.emptyUsername) }
        if !item.apple.isEmpty {
            let appleNotes = Set(item.apple.map(\.note.key))
            if item.chrome.contains(where: { !$0.note.isEmpty && !appleNotes.contains($0.note.key) }) {
                item.tags.insert(.noteDiffers)
            }
        }
        if !item.chrome.isEmpty {
            switch item.site.kind {
            case .web: break
            case .androidApp: item.warnings.append("这是安卓应用的密码，不是网站，Apple 密码 App 可能无法导入")
            case .missing: item.warnings.append("没有网址，无法判断属于哪个网站")
            case .other: item.warnings.append("网址格式特殊，无法可靠识别网站")
            }
            if item.chrome.contains(where: \.password.isEmpty) { item.warnings.append("密码为空") }
        }

        if item.chrome.isEmpty { item.category = .appleOnly }
        else if item.apple.isEmpty {
            if c.count > 1 { item.category = .chromeConflict }
            else if !item.relations.isEmpty || !item.warnings.isEmpty { item.category = .needsReview }
            else { item.category = .chromeOnly }
        }
        else if c.count == 1 && c == a { item.category = .identical }
        else { item.category = .conflict }
    }

    /// 不显示密码也能给出的差异提示
    static func passwordHint(_ a: Secret, _ b: Secret) -> String? {
        let x = a.reveal(), y = b.reveal()
        if a == b { return nil }
        if x == y { return "两个密码看起来相同，但字符的内部写法不同" }
        if x.trimmingCharacters(in: .whitespacesAndNewlines) == y.trimmingCharacters(in: .whitespacesAndNewlines) {
            return "两个密码只差首尾的空格或换行"
        }
        if x.lowercased() == y.lowercased() { return "两个密码只差大小写" }
        return nil
    }
}
