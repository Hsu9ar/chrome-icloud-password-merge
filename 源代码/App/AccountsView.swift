import SwiftUI

struct AccountRow: Identifiable {
    let item: AccountItem
    let decision: String
    let pending: Bool
    var id: AccountKey { item.id }
    var site: String { item.site.display }
    var title: String { item.title }
    var username: String { item.username }
    var category: String { item.category.name }
}

struct AccountsView: View {
    enum Status: String, CaseIterable { case all = "全部状态", pending = "未处理", done = "已处理" }

    @EnvironmentObject var model: AppModel
    let page: Page
    @State private var search = ""
    @State private var status = Status.all
    @State private var tag: Tag?
    @State private var sort = [KeyPathComparator(\AccountRow.site)]

    private var rows: [AccountRow] {
        model.items(on: page)
            .map { AccountRow(item: $0, decision: model.decisionText($0), pending: Analysis.isPending($0, model.decisions)) }
            .filter { r in
                (status == .all || r.pending == (status == .pending))
                    && (tag == nil || r.item.tags.contains(tag!))
                    && (search.isEmpty || [r.site, r.title, r.username].contains { $0.localizedCaseInsensitiveContains(search) })
            }
            .sorted(using: sort)
    }

    var body: some View {
        let rows = rows
        VSplitView {
          ScrollViewReader { proxy in
            Table(rows, selection: $model.selection, sortOrder: $sort) {
                TableColumn("网站", value: \.site) { r in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(verbatim: r.site).lineLimit(1)
                        if r.title != r.site { Text(verbatim: r.title).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                    }
                }
                .width(min: 160, ideal: 240)
                TableColumn("用户名", value: \.username) { r in
                    Text(verbatim: r.username.isEmpty ? "（空）" : r.username).foregroundStyle(r.username.isEmpty ? .secondary : .primary).lineLimit(1)
                }
                .width(min: 120, ideal: 190)
                TableColumn("类型", value: \.category) { r in
                    Label { Text(r.category) } icon: { Image(systemName: r.item.category.icon).foregroundStyle(r.item.category.color) }
                }
                .width(min: 110, ideal: 140)
                TableColumn("标记") { r in
                    Text(Tag.allCases.filter(r.item.tags.contains).map(\.name).joined(separator: "、"))
                        .foregroundStyle(.secondary).lineLimit(1)
                }
                .width(min: 100, ideal: 180)
                TableColumn("处理方式", value: \.decision) { r in
                    Text(r.decision).foregroundStyle(r.pending ? .orange : .primary)
                }
                .width(min: 90, ideal: 120)
            }
            .overlay { if rows.isEmpty { ContentUnavailableView("没有符合条件的账号", systemImage: "tray") } }
            .onChange(of: model.selection) { _, now in
                if now.count == 1, let id = now.first { proxy.scrollTo(id) }
            }
          }
          .frame(minHeight: 150, idealHeight: 230)

            DetailPane(rows: rows.filter { model.selection.contains($0.id) }.map(\.item), visible: rows.map(\.item))
                .frame(maxWidth: .infinity, minHeight: 400, idealHeight: 480)
                .layoutPriority(1)
        }
        .searchable(text: $search, prompt: "搜索网站或用户名")
        .toolbar {
            ToolbarItemGroup {
                Picker("状态", selection: $status) { ForEach(Status.allCases, id: \.self) { Text($0.rawValue) } }
                Picker("标记", selection: $tag) {
                    Text("全部标记").tag(Tag?.none)
                    ForEach(Tag.allCases, id: \.self) { Text($0.name).tag(Tag?.some($0)) }
                }
            }
        }
        .navigationSubtitle("\(rows.count) 个账号")
    }
}

struct DetailPane: View {
    @EnvironmentObject var model: AppModel
    let rows: [AccountItem]
    /// 列表当前显示的全部账号，按显示顺序
    let visible: [AccountItem]

    var body: some View {
        if rows.count == 1, let item = rows.first {
            ItemDetail(item: item, visible: visible).id(item.id)
        } else if rows.count > 1 {
            BatchDetail(items: rows)
        } else {
            ContentUnavailableView("选择一个账号查看详情", systemImage: "sidebar.squares.left", description: Text("按住 Command 键可以选择多个账号。"))
        }
    }
}

struct BatchDetail: View {
    @EnvironmentObject var model: AppModel
    let items: [AccountItem]

    var body: some View {
        // 密码冲突必须逐条确认，不提供批量操作
        let eligible = items.filter { ($0.category == .chromeOnly || $0.category == .needsReview) && $0.chromeDistinct.count == 1 }
        VStack(spacing: 14) {
            Text("已选择 \(items.count) 个账号").font(.title3.bold())
            if eligible.isEmpty {
                Text("这些账号不能批量处理。密码冲突需要逐个确认。").foregroundStyle(.secondary)
            } else {
                Text(eligible.count == items.count ? "可以一次处理全部所选账号，操作可撤销。" : "其中 \(eligible.count) 个可以批量处理，其余需要逐个确认。")
                    .foregroundStyle(.secondary)
                HStack {
                    Button("导入 iCloud") { apply(.keepBoth, eligible, "批量导入") }
                    Button("不导入") { apply(.keepApple, eligible, "批量不导入") }
                    Button("暂不处理") { apply(.later, eligible, "批量暂不处理") }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func apply(_ c: Choice, _ items: [AccountItem], _ name: String) {
        model.decide(items.map(\.id), Decision(choice: c), name: "\(name) \(items.count) 个账号")
    }
}

struct ItemDetail: View {
    @EnvironmentObject var model: AppModel
    let item: AccountItem
    let visible: [AccountItem]
    @State private var chosen: PasswordRecord.ID?
    @State private var appeared = Date()
    /// 唯一保存到磁盘的设置：一个开关，不含任何账号信息
    @AppStorage("autoAdvance") private var autoAdvance = false

    private var decision: Decision? { Analysis.effective(item, model.decisions) }
    private var currentChosen: PasswordRecord.ID? { model.decisions[item.id]?.chosen ?? chosen ?? item.chromeDistinct.first?.id }

    var body: some View {
        let analysis = model.analysis
        let related = analysis.map { a in item.relations.compactMap { r in a.byKey[r.key].map { (r.reason, $0) } } } ?? []
        // iCloud 里没有完全相同的账号时，把疑似的 iCloud 记录直接放到右栏对照
        let candidates = item.apple.isEmpty ? related.filter { !$0.1.apple.isEmpty } : []
        let others = item.apple.isEmpty ? related.filter { !$0.1.chrome.isEmpty } : related
        let choices = analysis?.choices(for: item) ?? []
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(verbatim: item.site.display).font(.title3.bold()).lineLimit(1).truncationMode(.middle)
                        Label(item.category.name, systemImage: item.category.icon).foregroundStyle(.secondary)
                    }
                    ForEach(notes, id: \.self) { n in
                        Label { Text(n) } icon: { Image(systemName: "info.circle").foregroundStyle(.orange) }
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    HStack(alignment: .top, spacing: 14) {
                        column("Chrome", item.chromeDistinct, all: item.chrome, pickable: item.chromeDistinct.count > 1)
                        if candidates.isEmpty { column("iCloud", item.appleDistinct, all: item.apple, pickable: false) }
                        else {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("iCloud 中疑似的账号").font(.headline)
                                ForEach(Array(candidates.enumerated()), id: \.offset) { _, pair in
                                    Label { Text(pair.0) } icon: { Image(systemName: "questionmark.circle").foregroundStyle(.orange) }
                                        .font(.callout).fixedSize(horizontal: false, vertical: true)
                                    ForEach(pair.1.appleDistinct) { RecordCard(record: $0, showSource: false) }
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .topLeading)
                        }
                    }
                    if !others.isEmpty {
                        Text(candidates.isEmpty ? "疑似同一账号的其他记录" : "Chrome 中疑似同一账号的其他记录").font(.headline)
                        ForEach(Array(others.enumerated()), id: \.offset) { _, pair in
                            VStack(alignment: .leading, spacing: 6) {
                                Text(pair.0).font(.callout).foregroundStyle(.secondary)
                                ForEach(pair.1.chromeDistinct + (candidates.isEmpty ? pair.1.appleDistinct : [])) { RecordCard(record: $0, showSource: true) }
                            }
                        }
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if !choices.isEmpty, let analysis {
                Divider()
                HStack(spacing: 10) {
                    ForEach(choices, id: \.self) { c in
                        let on = decision?.choice == c
                        Button { decide(c, analysis.label(c, for: item)) } label: {
                            Label(analysis.label(c, for: item), systemImage: on ? "checkmark.circle.fill" : "circle").padding(.vertical, 2)
                        }
                        .tint(on ? Color.accentColor : nil)
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 4) {
                        Text(consequence).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.trailing).lineLimit(2)
                        Toggle("选择后自动跳到下一个", isOn: $autoAdvance).font(.callout)
                            .help("选好处理方式后，自动打开列表中下一个还没决定的账号")
                    }
                }
                .padding(12)
            }
        }
    }

    private var notes: [String] {
        var out = item.warnings
        if item.category == .conflict, let c = item.chromeDistinct.first(where: { r in !item.appleDistinct.contains { $0.password == r.password } }),
           let a = item.appleDistinct.first, let hint = Analyzer.passwordHint(c.password, a.password) { out.append(hint) }
        if item.category == .conflict { out.append("应用无法判断哪个密码是最新的，请根据您的记忆选择，或先暂不处理。") }
        if item.chromeDistinct.count > 1 { out.append("Chrome 中这个账号有 \(item.chromeDistinct.count) 个不同的密码，请在左侧选中要采用的一个。") }
        if item.tags.contains(.appleConflict) { out.append("iCloud 中这个账号有 \(item.appleDistinct.count) 个不同的密码，请之后在 Apple 密码 App 中核对。") }
        if item.tags.contains(.sameSiteOtherUser) { out.append("这个网站还有其他用户名，会分别保留。") }
        if item.tags.contains(.noteDiffers) { out.append("Chrome 的备注不在 iCloud 中，会列入人工清单。") }
        return out
    }

    private var consequence: String {
        switch decision?.choice {
        case nil: return "请选择处理方式"
        case .later: return "不导出，列为未解决"
        case .keepApple: return item.apple.isEmpty ? "不会迁移这条 Chrome 记录" : "iCloud 保持不变"
        case .replaceWithChrome: return "加入人工清单：导入 CSV 不能覆盖已有密码"
        case .importChosen: return "只迁移左侧选中的密码"
        case .keepBoth:
            if !item.apple.isEmpty { return "加入人工清单，需要手动新增" }
            guard let r = item.chromeDistinct.first(where: { $0.id == currentChosen }), ExportPlan.csvEligible(r) else { return "加入人工清单，不适合用 CSV 导入" }
            return item.chromeDistinct.count > 1 ? "选中的写入 CSV，其余进入人工清单" : "写入 CSV，作为新增账号"
        }
    }

    private func decide(_ c: Choice, _ label: String) {
        // 自动跳转后按钮位置不变：忽略刚跳转时的点击，防止双击误选下一个账号
        if autoAdvance, Date().timeIntervalSince(appeared) < 0.5 { return }
        // 有多个 Chrome 密码而用户还没亲自选过时留在原处，避免带着默认选中的密码跳走
        let mustPick = item.chromeDistinct.count > 1 && [.replaceWithChrome, .importChosen, .keepBoth].contains(c)
            && chosen == nil && model.decisions[item.id]?.chosen == nil
        model.decide([item.id], Decision(choice: c, chosen: item.chromeDistinct.count > 1 ? currentChosen : nil), name: label)
        if autoAdvance, !mustPick, let next = Analysis.nextUndecided(after: item.id, in: visible, model.decisions) {
            model.selection = [next]
        }
    }

    private func pick(_ id: PasswordRecord.ID) {
        chosen = id
        if var d = model.decisions[item.id] {
            d.chosen = id
            model.decide([item.id], d, name: "选择密码")
        }
    }

    private func column(_ title: String, _ records: [PasswordRecord], all: [PasswordRecord], pickable: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title).font(.headline)
                if all.count > records.count { Text("共 \(all.count) 条，重复的已合并显示").font(.caption).foregroundStyle(.secondary) }
            }
            if records.isEmpty { Text("没有这个账号").foregroundStyle(.secondary).padding(.vertical, 8) }
            ForEach(records) { r in
                HStack(alignment: .top) {
                    if pickable {
                        Button { pick(r.id) } label: { Image(systemName: currentChosen == r.id ? "largecircle.fill.circle" : "circle") }
                            .buttonStyle(.plain).foregroundStyle(currentChosen == r.id ? Color.accentColor : .secondary)
                            .padding(.top, 12).accessibilityLabel("选中第 \(r.line) 行的密码")
                    }
                    RecordCard(record: r, showSource: false)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}

struct RecordCard: View {
    let record: PasswordRecord
    let showSource: Bool

    var body: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 6) {
            if showSource { line("来源", record.source.name) }
            if !record.title.isEmpty && record.title != record.site.display { line("名称", record.title) }
            line("网址", record.url.isEmpty ? "（空）" : record.url)
            line("用户名", record.username.isEmpty ? "（空）" : record.username)
            GridRow { label("密码"); SecretField(secret: record.password, emptyText: "（空）") }
            if !record.note.isEmpty { GridRow { label("备注"); SecretField(secret: record.note, emptyText: "") } }
            if !record.otpAuth.isEmpty { line("验证码", "iCloud 中已设置，不受影响") }
            line("位置", "导出文件第 \(record.line) 行")
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
    }

    private func label(_ s: String) -> some View { Text(s).foregroundStyle(.secondary).gridColumnAlignment(.trailing) }
    private func line(_ name: String, _ value: String) -> some View {
        GridRow { label(name); Text(verbatim: value).lineLimit(2).truncationMode(.middle).help(Text(verbatim: value)) }
    }
}

/// 默认隐藏；切换账号、切换页面或应用失去焦点时自动重新隐藏
struct SecretField: View {
    let secret: Secret
    let emptyText: String
    var copyable = false
    @State private var shown = false
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline) {
                if secret.isEmpty { Text(emptyText).foregroundStyle(.secondary) }
                else if shown { Text(verbatim: secret.reveal()).font(.body.monospaced()).fixedSize(horizontal: false, vertical: true) }
                else { Text("••••••••").accessibilityLabel("已隐藏") }
                if !secret.isEmpty {
                    Button { shown.toggle() } label: { Image(systemName: shown ? "eye.slash" : "eye") }
                        .buttonStyle(.borderless).help(shown ? "隐藏" : "显示").accessibilityLabel(shown ? "隐藏" : "显示")
                    if copyable {
                        Button { Clipboard.copy(secret); copied = true } label: { Image(systemName: copied ? "checkmark" : "doc.on.doc") }
                            .buttonStyle(.borderless).help("复制到剪贴板，60 秒后自动清除").accessibilityLabel("复制")
                    }
                }
            }
            if shown, let hint = invisibleHint { Text(hint).font(.caption).foregroundStyle(.orange) }
            if copied { Text("已复制，60 秒后自动清除").font(.caption).foregroundStyle(.secondary) }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in shown = false }
        .task(id: copied) {
            guard copied else { return }
            try? await Task.sleep(for: .seconds(60))
            copied = false
        }
    }

    private var invisibleHint: String? {
        let s = secret.reveal()
        var parts: [String] = []
        if s.first?.isWhitespace == true || s.last?.isWhitespace == true { parts.append("首尾有空格或空白字符") }
        if s.contains(where: \.isNewline) { parts.append("含有换行") }
        if s.unicodeScalars.contains(where: { $0.properties.generalCategory == .format && $0 != "\u{200D}" }) { parts.append("含有不可见字符") }
        return parts.isEmpty ? nil : "注意：" + parts.joined(separator: "，")
    }
}
