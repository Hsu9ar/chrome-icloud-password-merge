import Foundation

// 测试程序。所有账号、网址和密码均为虚构。
var passed = 0, failed = 0
func check(_ ok: @autoclosure () throws -> Bool, _ name: String, line: Int = #line) {
    if (try? ok()) == true { passed += 1; print("  通过  \(name)") }
    else { failed += 1; print("  失败  \(name)（main.swift 第 \(line) 行）") }
}
func throwsError<E: Error & Equatable>(_ expected: E, _ body: () throws -> Void) -> Bool {
    do { try body(); return false } catch { return (error as? E) == expected }
}
func section(_ s: String) { print("\n【\(s)】") }

let C = "name,url,username,password,note\n", A = "Title,URL,Username,Password,Notes,OTPAuth\n"
func chrome(_ body: String) throws -> ImportedFile { try Importer.load(Data((C + body).utf8), as: .chrome, fileName: "c.csv") }
func apple(_ body: String) throws -> ImportedFile { try Importer.load(Data((A + body).utf8), as: .apple, fileName: "a.csv") }
func analyze(_ c: String, _ a: String) throws -> Analysis {
    Analyzer.analyze(chrome: try chrome(c).records, apple: try apple(a).records)
}
func item(_ an: Analysis, _ site: String, _ user: String) -> AccountItem? {
    an.items.first { $0.site.display == site && ExactKey($0.username) == ExactKey(user) }
}
func plan(_ c: String, _ a: String, _ decide: (Analysis) -> [AccountKey: Decision] = { _ in [:] }) throws -> ExportPlan {
    let cf = try chrome(c), af = try apple(a)
    let an = Analyzer.analyze(chrome: cf.records, apple: af.records)
    return ExportPlan.build(chrome: cf, apple: af, analysis: an, decisions: decide(an))
}
func bytesEqual(_ a: String, _ b: String) -> Bool { Array(a.utf8) == Array(b.utf8) }

section("CSV 解析")
let tricky = ["a,b", "a\"b", "\"\"", "line1\nline2", "l1\r\nl2", "cr\ronly", " 前后空格 ", "\t制表", "密码🔐👨‍👩‍👧", "e\u{301}", "\u{e9}",
              "=1+1", "'x", "\\n\\", "%20%", ",", "\"", "\u{301}开头组合符", "\u{200B}零宽", "NULL", "0012", "a;b", String(repeating: "长", count: 5000)]
for t in tricky {
    let rows = try CSV.parse(CSV.encode([["前", t, "后"]]))
    check(rows.count == 1 && rows[0].fields.count == 3 && bytesEqual(rows[0].fields[1], t),
          "往返不变：\(t.count > 20 ? "超长内容" : t.debugDescription)")
}
check(try CSV.parse(Data("a,b\r\nc,d\r\n".utf8)).map(\.fields) == [["a", "b"], ["c", "d"]], "CRLF 换行")
check(try CSV.parse(Data("a,b\nc,d".utf8)).map(\.fields) == [["a", "b"], ["c", "d"]], "LF 换行且末尾无换行")
check(try CSV.parse(Data("a,b\rc,d\r".utf8)).map(\.fields) == [["a", "b"], ["c", "d"]], "CR 换行")
check(try CSV.parse(Data([0xEF, 0xBB, 0xBF] + Array("a,b\n".utf8)))[0].fields == ["a", "b"], "UTF-8 BOM 被忽略")
check(try CSV.parse(Data("a,b\n\n\nc,d\n".utf8)).map(\.line) == [1, 4], "空行跳过且行号正确")
check(try CSV.parse(Data("\"x\ny\",b\nc,d\n".utf8)).map(\.line) == [1, 3], "字段内换行后行号正确")
check(try CSV.parse(Data("\"x\r\ny\",b\r\nc,d\r\n".utf8)).map(\.line) == [1, 3], "字段内 CRLF 后行号正确")
check(try CSV.parse(Data(",,\n".utf8))[0].fields == ["", "", ""], "全空字段的行仍被计入")
check(try CSV.parse(Data("\"\"\n".utf8)).count == 1, "只有一对引号的行仍被计入")
check(try CSV.parse(Data("a,\"\",c\n".utf8))[0].fields == ["a", "", "c"], "空引号字段")
check(try CSV.parse(Data("a,\"b\"x,c\n".utf8))[0].defect != nil, "引号后多余字符被标记")
check(try CSV.parse(Data("a,b\"x,c\n".utf8))[0].defect != nil, "未加引号内容中的引号被标记")
check(throwsError(CSV.ParseError.unterminatedQuote(line: 2)) { _ = try CSV.parse(Data("a,b\nc,\"d\ne,f\n".utf8)) }, "未闭合引号拒绝整个文件并给出行号")
check(throwsError(CSV.ParseError.notUTF8) { _ = try CSV.parse(Data([0x61, 0x2C, 0xC3, 0x28, 0x0A])) }, "非 UTF-8 拒绝")
check(throwsError(CSV.ParseError.utf16) { _ = try CSV.parse(Data([0xFF, 0xFE, 0x61, 0])) }, "UTF-16 拒绝")
check(throwsError(CSV.ParseError.nulByte(line: 2)) { _ = try CSV.parse(Data([0x61, 0x0A, 0, 0x0A])) }, "空字节拒绝")

section("文件格式识别")
check(try chrome("N,https://a.example/,u,p,笔记\n").records[0].note.reveal() == "笔记", "Chrome 五列格式")
check(try Importer.load(Data("name,url,username,password\nN,https://a.example/,u,p\n".utf8), as: .chrome, fileName: "").records.count == 1, "Chrome 旧版四列格式")
check(try apple("T,https://a.example/,u,p,n,otpauth://totp/x?secret=FAKE\n").records[0].otpAuth.reveal() == "otpauth://totp/x?secret=FAKE", "Apple 六列格式")
check(throwsError(ImportError.wrongSide(expected: .chrome)) { _ = try Importer.load(Data((A + "T,u,u,p,,\n").utf8), as: .chrome, fileName: "") }, "Apple 文件放到 Chrome 侧被拒绝")
check(throwsError(ImportError.wrongSide(expected: .apple)) { _ = try Importer.load(Data((C + "T,u,u,p,\n").utf8), as: .apple, fileName: "") }, "Chrome 文件放到 iCloud 侧被拒绝")
check(throwsError(ImportError.empty) { _ = try Importer.load(Data(), as: .chrome, fileName: "") }, "空文件")
check(throwsError(ImportError.missingColumns(["password"])) { _ = try Importer.load(Data("name,url,username\n".utf8), as: .chrome, fileName: "") }, "缺少密码列")
check(throwsError(ImportError.duplicateColumn("password")) { _ = try Importer.load(Data("name,url,username,password,password\n".utf8), as: .chrome, fileName: "") }, "重复列名")
check(throwsError(ImportError.unknownFormat) { _ = try Importer.load(Data("url,username,password\nx,y,z\n".utf8), as: .chrome, fileName: "") }, "未知格式")
check(throwsError(ImportError.missingColumns(["url", "username", "password"])) { _ = try Importer.load(Data("name;url;username;password\n".utf8), as: .chrome, fileName: "") }, "分号分隔的文件被拒绝")
let bad = try chrome("好,https://a.example/,u,p,\n少列,https://b.example/,u\n多列,https://c.example/,u,p,,,\n好,https://d.example/,u,p,\n")
check(bad.records.count == 2 && bad.problems.count == 2 && bad.totalRows == 4, "列数不符的行单列且计入总数")
check(bad.problems[0].line == 3 && bad.problems[0].after == "好", "问题行给出行号和位置")
let extra = try Importer.load(Data("name,url,username,password,note,自定义\nN,https://a.example/,u,p,,内容\n".utf8), as: .chrome, fileName: "")
check(extra.unknownColumns == ["自定义"] && extra.records[0].unsupportedColumns == ["自定义"], "不支持的列被记录")

section("域名匹配")
func same(_ a: String, _ b: String) -> Bool { Site(url: a, title: "").key == Site(url: b, title: "").key }
check(same("https://EXAMPLE.com/login?x=1#y", "https://example.com/"), "忽略大小写、路径、参数")
check(same("http://example.com", "https://example.com/"), "http 与 https 视为同一网站")
check(same("https://example.com:443/", "https://example.com/"), "默认端口")
check(same("example.com/login", "https://example.com/"), "省略协议头")
check(same("https://user@example.com/", "https://example.com/"), "网址内含用户名")
check(same("https://例子.example/", "https://xn--fsqu00a.example/"), "中文域名与 punycode")
check(!same("https://www.example.com/", "https://example.com/"), "www 不自动合并")
check(!same("https://mail.example.com/", "https://example.com/"), "子域名不自动合并")
check(!same("https://example.com:8443/", "https://example.com/"), "端口不同不合并")
check(!same("https://example.com.evil.test/", "https://example.com/"), "仿冒域名不合并")
check(!same("https://example.com@evil.test/", "https://example.com/"), "@ 伪装不合并")
check(!same("https://notexample.com/", "https://example.com/"), "相似域名不合并")
check(!same("", "https://example.com/"), "空网址不匹配")
check(!same("https://example.com\\@evil.test/", "https://evil.test/"), "反斜杠伪装不合并")
check(Site.registrable("a.b.example.co.uk") == "example.co.uk", "co.uk 主域名")
check(Site.registrable("shop.example.com.cn") == "example.com.cn", "com.cn 主域名")
check(Site.registrable("alice.github.io") == "alice.github.io", "github.io 用户站点彼此独立")
check(Site.registrable("192.168.1.1") == nil, "IP 地址没有主域名")
check(Site(url: "https://[::1]:8080/x", title: "").display == "[::1]:8080", "IPv6")
check(Site(url: "android://AbC==@com.example.app/", title: "").kind == .androidApp, "安卓应用")
check(Site(url: "ftp://example.com/", title: "").kind == .other, "其他协议单独标记")
check(Site(url: "https://example.com:99999/", title: "").kind == .other, "非法端口不猜测")

section("分类")
let an = try analyze("""
同,https://same.example/login,u,p1,
独,https://onlychrome.example/,u,p1,
冲,https://conflict.example/,u,新,
多,https://multi.example/,u1,p1,
多,https://multi.example/,u2,p2,
重,https://dup.example/,u,p1,
重,https://dup.example/other,u,p1,
内,https://inner.example/,u,p1,
内,https://inner.example/x,u,p2,
子,https://www.sub.example/,u,p1,
空,https://nopass.example/,u,,
安,android://h==@com.androidonly.app/,u,p1,
写,https://unicode.example/,u,e\u{301},
后缀,https://brandx.com/,u,p1,
后缀2,https://brandy.com/,u,p1,
大小写,https://case.example/,Alice,p1,
无名,https://blank.example/,,p1,

""", """
同,https://same.example/,u,p1,,
独,https://onlyapple.example/,u,p1,,
冲,https://conflict.example/,u,旧,,
多,https://multi.example/,u3,p3,,
子,https://sub.example/,u,p1,,
写,https://unicode.example/,u,\u{e9},,
后缀,https://brandx.co.uk/,u,p1,,
后缀2,https://brandy.co.uk/,u,p9,,
大小写,https://case.example/,alice,p1,,
无名,https://blank.example/,someone,p1,,
多密,https://appletwo.example/,u,p1,,
多密,https://appletwo.example/,u,p2,,

""")
func cat(_ s: String, _ u: String = "u") -> Category? { item(an, s, u)?.category }
check(cat("same.example") == .identical, "两边一致 → 完全重复")
check(cat("onlychrome.example") == .chromeOnly, "仅 Chrome")
check(cat("onlyapple.example") == .appleOnly, "仅 iCloud")
check(cat("conflict.example") == .conflict, "密码不同 → 冲突")
check(["u1", "u2", "u3"].allSatisfy { item(an, "multi.example", $0)?.tags.contains(.sameSiteOtherUser) == true } && cat("multi.example", "u1") == .chromeOnly, "同网站不同用户名分别保留")
check(item(an, "dup.example", "u")?.tags.contains(.chromeDuplicate) == true && cat("dup.example") == .chromeOnly, "Chrome 内部重复单独标记")
check(cat("inner.example") == .chromeConflict, "Chrome 内部同账号不同密码 → 人工决定")
check(cat("www.sub.example") == .needsReview, "www 与裸域名 → 提示核验")
check(cat("nopass.example") == .needsReview, "空密码 → 核验")
check(an.items.first { $0.site.kind == .androidApp }?.category == .needsReview, "安卓条目 → 核验")
check(cat("unicode.example") == .conflict, "é 的两种写法不当作相同密码")
check(cat("brandx.com") == .needsReview, "同名不同后缀且密码相同 → 提示核验")
check(cat("brandy.com") == .chromeOnly, "同名不同后缀但密码不同 → 不提示")
check(cat("case.example", "Alice") == .needsReview, "用户名仅大小写不同 → 提示核验，不合并")
check(cat("blank.example", "") == .needsReview, "用户名为空但密码相同 → 提示核验")
check(item(an, "appletwo.example", "u")?.tags.contains(.appleConflict) == true && cat("appletwo.example") == .appleOnly, "iCloud 内部多密码只标记不改动")
check(try analyze("a,https://x.example/,u,p1,\n", "a,https://x.example/,u,p1,,\na,https://x.example/,u,p2,,\n").items[0].category == .conflict, "Chrome 与 iCloud 多个密码之一相同 → 仍需人工")

section("自动跳到下一个")
do {
    let an = try analyze("a,https://a.example/,u,1,\nb,https://b.example/,u,1,\nc,https://c.example/,u,1,\nd,https://d.example/,u,1,\ne,https://e.example/,u,1,\nf,https://f.example/,u,1,\n",
                         "a,https://a.example/,u,2,,\nb,https://b.example/,u,1,,\nd,https://d.example/,u,2,,\ne,https://e.example/,u,2,,\ng,https://g.example/,u,2,,\n")
    let key = { (s: String) in item(an, s + ".example", "u")!.id }   // a d e 冲突；b 重复；c f Chrome 独有；g iCloud 独有
    let next = { (from: String, d: [AccountKey: Decision]) in Analysis.nextUndecided(after: key(from), in: an.items, d) }
    let done = Decision(choice: .keepApple)
    check(next("a", [key("a"): done]) == key("d"), "跳过无需决定的账号")
    check(next("e", [key("e"): done]) == key("a"), "到末尾后从头继续")
    check(next("a", [key("a"): done, key("d"): Decision(choice: .later)]) == key("e"), "“暂不处理”的账号不再跳回")
    check(next("e", [key("a"): done, key("d"): done, key("e"): done]) == nil, "全部决定后停在原处")
    check(next("c", [key("c"): done]) == key("f"), "Chrome 独有只跳到同类账号")
    check(Analysis.nextUndecided(after: key("a"), in: an.items.reversed(), [key("a"): done]) == key("e"), "遵循列表当前的排序")
    check(Analysis.nextUndecided(after: key("a"), in: an.items.filter { $0.id != key("d") }, [key("a"): done]) == key("e"), "不会跳到被筛选隐藏的账号")
}

section("导出方案")
let conflictC = "冲,https://conflict.example/,u,新密码,\n", conflictA = "冲,https://conflict.example/,u,旧密码,,\n"
func decideAll(_ choice: Choice) -> (Analysis) -> [AccountKey: Decision] {
    { an in Dictionary(uniqueKeysWithValues: an.items.map { ($0.id, Decision(choice: choice)) }) }
}
do {
    let p = try plan(conflictC, conflictA)
    check(p.csv.isEmpty && p.unresolved.count == 1 && p.count(.unresolved) == 1 && !p.blocked, "未决定的冲突不导出并列为未解决")
    let later = try plan(conflictC, conflictA, decideAll(.later))
    check(later.csv.isEmpty && later.unresolved.count == 1, "暂不处理 → 仍为未解决")
    let use = try plan(conflictC, conflictA, decideAll(.replaceWithChrome))
    check(use.csv.isEmpty && use.manual.count == 1 && use.manual[0].kind == .update, "采用 Chrome → 人工修改清单，不进 CSV")
    let both = try plan(conflictC, conflictA, decideAll(.keepBoth))
    check(both.csv.isEmpty && both.manual.map(\.kind) == [.add], "两条均保留 → 人工新增，不进 CSV")
    let keep = try plan(conflictC, conflictA, decideAll(.keepApple))
    check(keep.csv.isEmpty && keep.manual.isEmpty && keep.count(.notImported) == 1, "保留 iCloud → 不迁移，去向有记录")
}
do {
    let c = "内,https://i.example/,u,p1,\n内,https://i.example/x,u,p2,\n内,https://i.example/y,u,p2,\n"
    let choose: (Choice) -> (Analysis) -> [AccountKey: Decision] = { ch in { an in
        [an.items[0].id: Decision(choice: ch, chosen: an.items[0].chromeDistinct[1].id)] } }
    let one = try plan(c, "", choose(.importChosen))
    check(one.csv.count == 1 && one.csv[0].password.reveal() == "p2" && one.count(.notImported) == 1 && one.count(.mergedDuplicate) == 1, "内部冲突：只导入所选密码")
    let all = try plan(c, "", choose(.keepBoth))
    check(all.csv.count == 1 && all.csv[0].password.reveal() == "p2" && all.manual.map { $0.record.password.reveal() } == ["p1"], "内部冲突：全部保留时第二个密码进入人工清单")
}
do {
    let p = try plan("甲,https://n.example/,u,p,只在Chrome的备注\n乙,https://m.example/,u,p,备注甲\n乙,https://m.example/2,u,p,备注乙\n", "甲,https://n.example/,u,p,,\n")
    check(p.manual.filter { $0.kind == .note }.count == 2 && p.csv.count == 1 && p.csv[0].note.reveal() == "备注甲", "去重时丢不掉备注：列入人工清单")
    let sub = try plan("子,https://www.s.example/,u,新,\n", "子,https://s.example/,u,旧,,\n", decideAll(.replaceWithChrome))
    check(sub.manual.first?.targets.first?.site.display == "s.example", "疑似账号采用 Chrome 时指明 iCloud 目标")
    let empty = try plan("空,https://e.example/,u,,\n安,android://h==@com.zz.app/,u,p,\n", "", decideAll(.keepBoth))
    check(empty.csv.isEmpty && empty.count(.manualAdd) == 2, "空密码和安卓条目不写入 CSV")
    let probs = try plan("坏,https://b.example/\n好,https://g.example/,u,p,\n", "")
    check(probs.count(.problem) == 1 && probs.csv.count == 1 && probs.problems.count == 1, "问题行计入去向")
}
do {
    let secret = "S3cret,\"x\"\n二行 "
    let p = try plan("名,\"https://f.example/a,b\",\"u,1\",\"S3cret,\"\"x\"\"\n二行 \",\"备,注\"\n", "")
    let back = try Importer.load(p.data, as: .apple, fileName: "")
    check(bytesEqual(back.records[0].password.reveal(), secret) && back.records[0].url == "https://f.example/a,b" && back.records[0].username == "u,1", "导出内容可按 Apple 格式读回且逐字节一致")
    check(String(decoding: p.data, as: UTF8.self).hasPrefix("Title,URL,Username,Password,Notes,OTPAuth\r\n"), "导出表头符合 Apple 格式")
    var tampered = p.data; tampered[tampered.count - 5] ^= 1
    check(!ExportPlan.verify(tampered, equals: p.csv), "内容被改动一位时核对会失败")
}
do {
    let p = try plan(conflictC, conflictA, decideAll(.replaceWithChrome))
    let hidden = String(decoding: p.manualText(includePasswords: false), as: UTF8.self)
    let shown = String(decoding: p.manualText(includePasswords: true), as: UTF8.self)
    check(!hidden.contains("新密码") && !hidden.contains("旧密码"), "人工清单默认不含密码")
    check(shown.contains("新密码") && !shown.contains("旧密码"), "选择包含时只写入需要的 Chrome 密码")
}

section("敏感信息不外泄")
check(Secret("\u{e9}") != Secret("e\u{301}") && Secret("a") == Secret("a"), "Secret 按字节比较")
check(Analyzer.passwordHint(Secret("\u{e9}"), Secret("e\u{301}")) != nil && Analyzer.passwordHint(Secret("a "), Secret("a"))!.contains("空格") && Analyzer.passwordHint(Secret("x"), Secret("y")) == nil, "差异提示不含密码内容")
do {
    let r = try chrome("名,https://z.example/,u,TOPSECRET,NOTESECRET\n").records[0]
    var dumped = ""; dump(r, to: &dumped)
    let text = "\(r) \(String(reflecting: r)) \(r.password) \(dumped)"
    check(!text.contains("TOPSECRET") && !text.contains("NOTESECRET"), "打印、插值、dump 均不会显示密码和备注")
    var messages = ""
    for body in ["名,https://z.example/,u,\"TOPSECRET\n", "名,https://z.example/,u,\"TOP\"SECRET,\n"] {
        do { messages += try chrome(body).problems.map { "\($0)" }.joined() } catch { messages += error.localizedDescription }
    }
    check(!messages.isEmpty && !messages.contains("SECRET"), "错误信息不含文件内容")
}

section("文件读写")
do {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("pwmerge-test-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let source = dir.appendingPathComponent("原始.csv"), content = Data("虚构原始内容".utf8)
    try content.write(to: source)
    let protected: Set<String> = [SafeFile.identity(source)!]
    let link = dir.appendingPathComponent("link.csv"), hard = dir.appendingPathComponent("hard.csv")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: source)
    try FileManager.default.linkItem(at: source, to: hard)
    for (u, n) in [(source, "原路径"), (link, "符号链接"), (hard, "硬链接")] {
        var refused = false
        do { try SafeFile.write(Data("x".utf8), to: u, protecting: protected) } catch SafeFile.WriteError.wouldOverwriteSource { refused = true }
        check(try refused && Data(contentsOf: source) == content, "拒绝通过\(n)覆盖原始文件，内容完好")
    }
    let out = dir.appendingPathComponent("输出 文件.csv")
    try SafeFile.write(Data(repeating: 65, count: 300_000), to: out, protecting: protected)
    try SafeFile.write(Data("短".utf8), to: out, protecting: protected)
    check(try Data(contentsOf: out) == Data("短".utf8), "覆盖较长旧文件时不残留旧内容")
    check(try (FileManager.default.attributesOfItem(atPath: out.path)[.posixPermissions] as? Int) == 0o600, "导出文件仅当前用户可读写")
    check(try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted() == ["hard.csv", "link.csv", "原始.csv", "输出 文件.csv"].sorted(), "没有产生额外的临时文件")
    check(throwsError(ImportError.notAFile) { _ = try SafeFile.read(dir) }, "文件夹不能作为导入文件")
    let cloud = ["/Users/x/Library/Mobile Documents/com~apple~CloudDocs/a.csv", "/Users/x/Library/CloudStorage/Dropbox/a.csv",
                 "/Users/x/Dropbox/a.csv", "/Users/x/OneDrive/a.csv", "/Users/x/Google Drive/a.csv", "/Users/x/Desktop/a.csv", "/Users/x/Documents/b/a.csv"]
    check(cloud.allSatisfy { SafeFile.cloudWarning(URL(fileURLWithPath: $0)) != nil }, "识别常见云同步目录、桌面和文稿")
    check(SafeFile.cloudWarning(URL(fileURLWithPath: "/Users/x/Downloads/a.csv")) == nil, "“下载”文件夹不误报")
}

section("随机压力测试（固定种子，可复现）")
struct RNG: RandomNumberGenerator {
    var s: UInt64
    mutating func next() -> UInt64 { s &+= 0x9E3779B97F4A7C15; var z = s; z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9; z = (z ^ (z >> 27)) &* 0x94D049BB133111EB; return z ^ (z >> 31) }
}
var rng = RNG(s: 20261230)
let atoms = ["a", "B", "0", ",", "\"", "\n", "\r", "\r\n", " ", "\t", "é", "e\u{301}", "\u{301}", "中", "🔐", "\\", "'", ";", "=", "\u{FEFF}"]
do {
    var ok = true
    for _ in 0..<20_000 {
        let rows = (0..<Int.random(in: 1...4, using: &rng)).map { _ in
            ["x"] + (0..<4).map { _ in (0..<Int.random(in: 0...6, using: &rng)).map { _ in atoms.randomElement(using: &rng)! }.joined() } }
        let back = try CSV.parse(CSV.encode(rows))
        if back.map({ $0.fields.map(ExactKey.init) }) != rows.map({ $0.map(ExactKey.init) }) || back.contains(where: { $0.defect != nil }) { ok = false; break }
    }
    check(ok, "20,000 组随机内容写出再读入，逐字节一致")
    var safe = true
    for _ in 0..<20_000 {   // 任意字节：只允许成功或明确报错；崩溃会使测试程序直接中止
        let bytes = (0..<Int.random(in: 0...40, using: &rng)).map { _ in [34, 44, 10, 13, 97, 32, 0xE4, 0xB8, 0xAD, 0].randomElement(using: &rng)! as UInt8 }
        do { _ = try CSV.parse(Data(bytes)) } catch is CSV.ParseError {} catch { safe = false }
    }
    check(safe, "20,000 组随机损坏文件：要么成功，要么明确报错")
}
do {
    let sites = ["https://a.example/", "https://www.a.example/x", "http://a.example/", "https://a.co.uk/", "https://a.com/", "https://b.example:8443/", "", "android://h@com.a.app/", "怪异 网址"]
    let users = ["u", "U", "", "v"], passes = ["1", "2", "3", "", "é", "e\u{301}"], notes = ["", "", "n1", "n2"]
    var reason: String?
    var exported = 0
    for round in 0..<3_000 where reason == nil {
        func body(_ appleSide: Bool) -> String {
            let rows = (0..<Int.random(in: 0...12, using: &rng)).map { _ -> [String] in
                var r = ["t", sites.randomElement(using: &rng)!, users.randomElement(using: &rng)!, passes.randomElement(using: &rng)!, notes.randomElement(using: &rng)!]
                if appleSide { r.append("") }
                if Int.random(in: 0..<15, using: &rng) == 0 { r.removeLast() }
                return r }
            return String(decoding: CSV.encode(rows), as: UTF8.self)
        }
        let cf = try chrome(body(false)), af = try apple(body(true))
        let an = Analyzer.analyze(chrome: cf.records, apple: af.records)
        var decisions: [AccountKey: Decision] = [:]
        for i in an.items {
            guard Bool.random(using: &rng), let c = an.choices(for: i).randomElement(using: &rng) else { continue }
            decisions[i.id] = Decision(choice: c, chosen: i.chromeDistinct.randomElement(using: &rng)?.id)
        }
        let p = ExportPlan.build(chrome: cf, apple: af, analysis: an, decisions: decisions)
        exported += p.csv.count
        func fail(_ s: String) { reason = "第 \(round) 轮：\(s)" }
        if p.blocked { fail("被核对拦截") }
        if p.dispositions.count != cf.totalRows { fail("记录遗漏") }
        // 以下用最直接的方式独立复核，不使用被测代码的分组结果
        for r in p.csv where af.records.contains(where: { $0.site.key == r.site.key && bytesEqual($0.username, r.username) }) { _ = r; fail("CSV 含 iCloud 已有账号") }
        let kept = p.csv + p.manual.filter { $0.kind != .note }.map(\.record)
        for r in cf.records {
            let d = p.dispositions[r.id]!
            let sameAccount: (PasswordRecord) -> Bool = { $0.site.key == r.site.key && bytesEqual($0.username, r.username) && bytesEqual($0.password.reveal(), r.password.reveal()) }
            switch d {
            case .alreadyInApple: if !af.records.contains(where: sameAccount) { fail("误判为 iCloud 已有") }
            case .csv, .manualUpdate, .manualAdd: if !kept.contains(where: { $0.id == r.id }) { fail("声称导出但没有导出") }
            case .mergedDuplicate: if !cf.records.contains(where: { $0.id != r.id && sameAccount($0) && p.dispositions[$0.id] != .mergedDuplicate }) { fail("去重后没有保留代表") }
            case .notImported:
                let key = AccountKey(site: r.site.key, username: ExactKey(r.username))
                if ![.keepApple, .replaceWithChrome, .importChosen].contains(decisions[key]?.choice) { fail("未经用户选择就放弃") }
            case .unresolved: if !p.unresolved.contains(where: { $0.chrome.contains { $0.id == r.id } }) { fail("未解决项没有列出") }
            case .problem: fail("正常记录被标为问题行")
            }
            // 备注不得静默丢失
            if !r.note.isEmpty, d != .unresolved {
                let carried = (p.csv + p.manual.map(\.record) + af.records).contains { $0.site.key == r.site.key && bytesEqual($0.username, r.username) && $0.note == r.note }
                if !carried { fail("备注丢失") }
            }
        }
    }
    check(reason == nil, "3,000 轮随机账号与随机决定：无遗漏、无误覆盖、备注不丢失（共导出 \(exported) 条）\(reason ?? "")")
}
do {
    var c = "", a = ""
    for i in 0..<5_000 { c += "n\(i),https://s\(i).example/,user\(i),pw\(i),\n"; if i % 2 == 0 { a += "n\(i),https://s\(i).example/,user\(i),pw\(i % 4 == 0 ? i : -i),,\n" } }
    let start = Date()
    let p = try plan(c, a)
    let t = Date().timeIntervalSince(start)
    check(p.csv.count == 2_500 && t < 5, "5,000 + 2,500 条记录在 \(String(format: "%.2f", t)) 秒内完成")
}

print("\n合计：通过 \(passed) 项，失败 \(failed) 项")
exit(failed == 0 ? 0 : 1)
