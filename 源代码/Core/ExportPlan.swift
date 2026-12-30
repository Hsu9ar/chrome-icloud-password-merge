import Foundation

enum Disposition: String, CaseIterable {
    case csv, manualUpdate, manualAdd, alreadyInApple, mergedDuplicate, notImported, unresolved, problem

    var name: String {
        switch self {
        case .csv: return "写入 CSV，作为新增账号"
        case .manualUpdate: return "进入人工清单：修改 iCloud 现有密码"
        case .manualAdd: return "进入人工清单：手动新增"
        case .alreadyInApple: return "iCloud 已有相同密码，不重复导入"
        case .mergedDuplicate: return "Chrome 内部的重复记录，只保留一条"
        case .notImported: return "您选择了不迁移"
        case .unresolved: return "尚未处理，不会导出"
        case .problem: return "格式异常，需人工处理"
        }
    }
}

struct ManualTask: Identifiable {
    enum Kind: String, CaseIterable {
        case update, add, note, unsupported
        var name: String {
            switch self {
            case .update: return "修改 iCloud 中的现有密码"
            case .add: return "手动新增账号"
            case .note: return "补充备注"
            case .unsupported: return "含有无法迁移的字段"
            }
        }
    }
    let kind: Kind
    let record: PasswordRecord
    let targets: [PasswordRecord]
    let instruction: String
    var id: String { "\(kind.rawValue)-\(record.source.rawValue)-\(record.line)" }
}

extension PasswordRecord { var line: Int { id.line } }

struct Check: Identifiable {
    enum Status { case ok, warning, blocked }
    let status: Status
    let title: String
    let detail: String
    var id: String { title }
}

struct ExportPlan {
    static let header = ["Title", "URL", "Username", "Password", "Notes", "OTPAuth"]

    var csv: [PasswordRecord] = []
    var manual: [ManualTask] = []
    var unresolved: [AccountItem] = []
    var problems: [ProblemRow] = []
    var dispositions: [PasswordRecord.ID: Disposition] = [:]
    var checks: [Check] = []
    var data = Data()

    var blocked: Bool { checks.contains { $0.status == .blocked } }
    func count(_ d: Disposition) -> Int { dispositions.values.count { $0 == d } }

    static func row(_ r: PasswordRecord) -> [String] {
        [r.title, r.url, r.username, r.password.reveal(), r.note.reveal(), r.otpAuth.reveal()]
    }

    /// Apple 能通过 CSV 新增的记录：网页网址且密码非空
    static func csvEligible(_ r: PasswordRecord) -> Bool { r.site.kind == .web && !r.password.isEmpty }

    static func build(chrome: ImportedFile, apple: ImportedFile, analysis: Analysis,
                      decisions: [AccountKey: Decision]) -> ExportPlan {
        var plan = ExportPlan()
        var assignedTwice = false
        func assign(_ r: PasswordRecord.ID, _ d: Disposition) {
            if plan.dispositions.updateValue(d, forKey: r) != nil { assignedTwice = true }
        }

        for item in analysis.items where !item.chrome.isEmpty {
            let decision = Analysis.effective(item, decisions)
            let choice = decision?.choice
            let applePasswords = Set(item.apple.map(\.password.key))
            let chosen = item.chromeDistinct.first { $0.id == decision?.chosen } ?? item.chromeDistinct[0]
            if Analysis.isPending(item, decisions) { plan.unresolved.append(item) }

            func add(_ r: PasswordRecord, csvAllowed: Bool) {
                if csvAllowed && csvEligible(r) {
                    plan.csv.append(r)
                    assign(r.id, .csv)
                } else {
                    let why = !item.apple.isEmpty
                        ? "iCloud 已有同网站、同用户名的账号，CSV 导入不会再新增一条。请在 Apple 密码 App 中手动新增；如果 App 不允许重复，可把这个密码记在原账号的备注里。"
                        : csvEligible(r)
                            ? "同一账号的另一个密码已写入 CSV，这一个请手动新增；如果 App 不允许重复，可记在备注里。"
                            : "这条记录不是普通网页账号，或密码为空，不适合用 CSV 导入，请手动处理。"
                    plan.manual.append(.init(kind: .add, record: r, targets: item.apple, instruction: why))
                    assign(r.id, .manualAdd)
                }
            }

            for rep in item.chromeDistinct {
                let inApple = applePasswords.contains(rep.password.key)
                switch choice {
                case .replaceWithChrome where rep.id == chosen.id:
                    let targets = item.apple.isEmpty ? analysis.relatedApple(item) : item.apple
                    var text = "在 Apple 密码 App 中找到该账号，把密码改为 Chrome 中的密码。"
                    if inApple { text = "iCloud 中已有一条使用这个密码的记录，同时还有其他不同的密码。请核对后只保留正确的一条。" }
                    if item.apple.isEmpty { text += "两边的网址或用户名不完全相同，请先确认是同一个账号。" }
                    if rep.password.isEmpty { text = "Chrome 中的密码是空的，请先核对，不要直接修改 iCloud。" }
                    plan.manual.append(.init(kind: .update, record: rep, targets: targets, instruction: text))
                    assign(rep.id, .manualUpdate)
                case _ where inApple:
                    assign(rep.id, .alreadyInApple)
                case nil, .later:
                    assign(rep.id, .unresolved)
                case .keepApple, .replaceWithChrome:
                    assign(rep.id, .notImported)
                case .importChosen:
                    if rep.id == chosen.id { add(rep, csvAllowed: item.apple.isEmpty) } else { assign(rep.id, .notImported) }
                case .keepBoth:
                    add(rep, csvAllowed: item.apple.isEmpty && rep.id == chosen.id)
                }
            }

            let representatives = Set(item.chromeDistinct.map(\.id))
            for r in item.chrome where !representatives.contains(r.id) { assign(r.id, .mergedDuplicate) }

            // 备注：凡是不会随 CSV 或人工清单带走、iCloud 里也没有的，都单独提醒
            var carried = Set(item.apple.map(\.note.key))
            for r in item.chrome {
                if let d = plan.dispositions[r.id], [.csv, .manualUpdate, .manualAdd].contains(d) { carried.insert(r.note.key) }
            }
            for r in item.chrome where !r.note.isEmpty && !carried.contains(r.note.key) {
                guard plan.dispositions[r.id] != .unresolved else { continue }
                carried.insert(r.note.key)
                plan.manual.append(.init(kind: .note, record: r, targets: item.apple,
                    instruction: "这条 Chrome 记录的备注不在 iCloud 中，也不会随 CSV 迁移。需要的话请手动补充。"))
            }
            for r in item.chrome where !r.unsupportedColumns.isEmpty {
                plan.manual.append(.init(kind: .unsupported, record: r, targets: item.apple,
                    instruction: "以下字段无法迁移：\(r.unsupportedColumns.joined(separator: "、"))。请查看原始文件。"))
            }
        }

        plan.problems = chrome.problems + apple.problems
        for p in chrome.problems { assign(p.id, .problem) }
        plan.data = CSV.encode([header] + plan.csv.map(row))
        plan.runChecks(chrome: chrome, apple: apple, analysis: analysis, assignedTwice: assignedTwice)
        return plan
    }

    private mutating func runChecks(chrome: ImportedFile, apple: ImportedFile, analysis: Analysis, assignedTwice: Bool) {
        let expected = Set(chrome.records.map(\.id) + chrome.problems.map(\.id))
        let complete = expected == Set(dispositions.keys) && !assignedTwice && expected.count == chrome.totalRows
        checks.append(complete
            ? .init(status: .ok, title: "记录数量核对", detail: "Chrome 的 \(chrome.totalRows) 条记录都有唯一去向，没有遗漏。iCloud 的 \(apple.totalRows) 条记录不会被改动。")
            : .init(status: .blocked, title: "记录数量核对", detail: "有记录没有明确去向。为避免丢失，已禁止导出。"))

        let analysed = analysis.items.reduce(0) { $0 + $1.chrome.count + $1.apple.count }
        if analysed != chrome.records.count + apple.records.count {
            checks.append(.init(status: .blocked, title: "分类数量核对", detail: "分类后的记录数与原始文件不一致，已禁止导出。"))
        }

        checks.append(Self.verify(data, equals: csv)
            ? .init(status: .ok, title: "内容回读核对", detail: "已重新解析将要导出的内容，\(csv.count) 条记录的每个字段都与原始文件逐字节一致。")
            : .init(status: .blocked, title: "内容回读核对", detail: "重新解析后内容不一致，已禁止导出。"))

        let keys = csv.map { AccountKey(site: $0.site.key, username: ExactKey($0.username)) }
        let clashes = keys.contains { !(analysis.byKey[$0]?.apple.isEmpty ?? true) }
        checks.append(Set(keys).count == keys.count && !clashes
            ? .init(status: .ok, title: "重复项核对", detail: "CSV 内部没有重复账号，也没有与 iCloud 相同的网站和用户名。")
            : .init(status: .blocked, title: "重复项核对", detail: "CSV 中存在重复账号，已禁止导出。"))

        let suspected = keys.count { analysis.byKey[$0]?.tags.contains(.suspected) ?? false }
        if suspected > 0 {
            checks.append(.init(status: .warning, title: "潜在重复", detail: "CSV 中有 \(suspected) 个账号与其他记录疑似相同，您已选择分别保留。"))
        }
        if !unresolved.isEmpty {
            checks.append(.init(status: .warning, title: "未解决的账号", detail: "还有 \(unresolved.count) 个账号没有处理。它们不会写入 CSV，会列在人工清单里。"))
        }
        if !problems.isEmpty {
            checks.append(.init(status: .warning, title: "格式异常的行", detail: "有 \(problems.count) 行无法安全读取，不会写入 CSV，请按行号人工核对。"))
        }
        let columns = Set(chrome.unknownColumns + apple.unknownColumns)
        if !columns.isEmpty {
            checks.append(.init(status: .warning, title: "不支持的列", detail: "文件中有本应用不认识的列：\(columns.sorted().joined(separator: "、"))。这些内容不会迁移。"))
        }
        if csv.isEmpty {
            checks.append(.init(status: .warning, title: "没有新增账号", detail: "目前没有需要写入 CSV 的账号。"))
        }
    }

    /// 把生成的字节重新解析，与源记录逐字段、逐字节比较
    static func verify(_ data: Data, equals records: [PasswordRecord]) -> Bool {
        guard let rows = try? CSV.parse(data), rows.count == records.count + 1,
              rows[0].fields == header, rows.allSatisfy({ $0.defect == nil }) else { return false }
        return zip(rows.dropFirst(), records).allSatisfy { parsed, r in
            parsed.fields.map(ExactKey.init) == row(r).map(ExactKey.init)
        }
    }

    func manualText(includePasswords: Bool, decisionsNote: Bool = true) -> Data {
        var out = "密码合并助手 — 人工处理清单\r\n"
        out += includePasswords
            ? "【警告】本文件含有未加密的密码。处理完请立即删除，并清空废纸篓。\r\n"
            : "本文件不含密码。请在应用的“人工清单”页面中点按“显示”查看对应密码。\r\n"
        func describe(_ r: PasswordRecord) -> String {
            "    来源：\(r.source.name) 导出文件第 \(r.line) 行\r\n    网址：\(Self.oneLine(r.url))\r\n    用户名：\(r.username.isEmpty ? "（空）" : Self.oneLine(r.username))\r\n"
        }
        for kind in ManualTask.Kind.allCases {
            let tasks = manual.filter { $0.kind == kind }
            if tasks.isEmpty { continue }
            out += "\r\n==== \(kind.name)（\(tasks.count) 项）====\r\n"
            for (i, t) in tasks.enumerated() {
                out += "\r\n[ ] \(i + 1). \(Self.oneLine(t.record.displayTitle))\r\n" + describe(t.record)
                for target in t.targets {
                    out += "    对应的 iCloud 记录：\(Self.oneLine(target.displayTitle))，用户名 \(target.username.isEmpty ? "（空）" : Self.oneLine(target.username))\r\n"
                }
                out += "    操作：\(t.instruction)\r\n"
                if includePasswords {
                    if kind == .update || kind == .add {
                        out += "    Chrome 密码（在下一行，两端的「」不是密码）：\r\n「\(t.record.password.reveal())」\r\n"
                    }
                    if !t.record.note.isEmpty { out += "    Chrome 备注（两端的「」不是备注）：\r\n「\(t.record.note.reveal())」\r\n" }
                } else if !t.record.note.isEmpty {
                    out += "    该记录有备注，请在应用中查看。\r\n"
                }
            }
        }
        if !unresolved.isEmpty {
            out += "\r\n==== 尚未处理的账号（\(unresolved.count) 项，没有导出）====\r\n"
            for (i, item) in unresolved.enumerated() {
                out += "\r\n[ ] \(i + 1). \(Self.oneLine(item.title))（\(item.category.name)）\r\n" + describe(item.any)
            }
        }
        if !problems.isEmpty {
            out += "\r\n==== 格式异常的行（\(problems.count) 行，没有导出）====\r\n"
            for p in problems {
                out += "\r\n[ ] \(p.source.name) 导出文件第 \(p.line) 行：\(p.reason)"
                if let after = p.after { out += "（位于“\(Self.oneLine(after))”之后）" }
                out += "\r\n"
            }
        }
        out += "\r\n==== 无法通过 CSV 迁移的内容 ====\r\n\r\n通行密钥（Passkey）、“使用 Google / Apple 登录”、信用卡、地址等不在 Chrome 密码 CSV 中，需要在各网站重新设置。\r\n"
        return Data(out.utf8)
    }

    private static func oneLine(_ s: String) -> String {
        s.replacingOccurrences(of: "\r", with: "␍").replacingOccurrences(of: "\n", with: "␊")
    }
}
