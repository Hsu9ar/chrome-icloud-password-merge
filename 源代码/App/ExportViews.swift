import SwiftUI

struct ManualView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        let tasks = model.plan?.manual ?? []
        if tasks.isEmpty {
            ContentUnavailableView("没有需要人工处理的账号", systemImage: "checklist", description: Text("选择“采用 Chrome”或“两条均保留”的账号会出现在这里。"))
        } else {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("以下账号需要您在 Apple 密码 App 中手动处理。")
                    Text("导入 CSV 时，Apple 密码 App 不会覆盖已有的密码。勾选记录只在本次使用中有效。").foregroundStyle(.secondary)
                }
                .padding()
                List {
                    ForEach(ManualTask.Kind.allCases, id: \.self) { kind in
                        let group = tasks.filter { $0.kind == kind }
                        if !group.isEmpty {
                            Section("\(kind.name)（\(group.count)）") { ForEach(group) { row($0) } }
                        }
                    }
                }
                Divider()
                HStack {
                    Spacer()
                    Menu("导出清单…") {
                        Button("不含密码（推荐）") { model.exportManual(includePasswords: false) }
                        Button("包含明文密码…") { model.exportManual(includePasswords: true) }
                    }
                    .fixedSize()
                }
                .padding(12)
            }
        }
    }

    private func row(_ t: ManualTask) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Toggle("已完成", isOn: Binding(get: { model.doneTasks.contains(t.id) },
                                         set: { if $0 { model.doneTasks.insert(t.id) } else { model.doneTasks.remove(t.id) } }))
                .labelsHidden()
            VStack(alignment: .leading, spacing: 5) {
                Text(verbatim: t.record.site.display).font(.headline)
                Text(verbatim: "用户名：\(t.record.username.isEmpty ? "（空）" : t.record.username)")
                ForEach(t.targets) { target in
                    if target.site.key != t.record.site.key || ExactKey(target.username) != ExactKey(t.record.username) {
                        Text(verbatim: "对应的 iCloud 记录：\(target.site.display)，\(target.username.isEmpty ? "用户名为空" : target.username)")
                    }
                }
                if t.kind == .update || t.kind == .add {
                    HStack(alignment: .firstTextBaseline) { Text("Chrome 密码："); SecretField(secret: t.record.password, emptyText: "（空）", copyable: true) }
                }
                if !t.record.note.isEmpty {
                    HStack(alignment: .firstTextBaseline) { Text("Chrome 备注："); SecretField(secret: t.record.note, emptyText: "", copyable: true) }
                }
                Text(t.instruction).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .opacity(model.doneTasks.contains(t.id) ? 0.5 : 1)
        }
        .padding(.vertical, 6)
    }
}

struct ExportView: View {
    @EnvironmentObject var model: AppModel
    @State private var reviewed = false

    var body: some View {
        if let plan = model.plan {
            ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("导出前检查").font(.title2.bold())
                            ForEach(plan.checks) { check($0) }
                        }
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Chrome 记录的去向").font(.title2.bold())
                            Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 5) {
                                ForEach(Disposition.allCases.filter { plan.count($0) > 0 }, id: \.self) { d in
                                    GridRow { Text(d.name); Text("\(plan.count(d))").monospacedDigit().gridColumnAlignment(.trailing) }
                                }
                                Divider()
                                GridRow { Text("合计").bold(); Text("\(plan.dispositions.count)").bold().monospacedDigit() }
                            }
                            .fixedSize()
                        }
                        VStack(alignment: .leading, spacing: 8) {
                            Text("将写入 CSV 的账号（\(plan.csv.count)）").font(.title2.bold())
                            if plan.csv.isEmpty { Text("没有需要新增的账号。").foregroundStyle(.secondary) }
                            else {
                                csvRow(header: true) { Text("网址") } user: { Text("用户名") } password: { Text("密码") } note: { Text("备注") }
                                LazyVStack(spacing: 0) {
                                    ForEach(plan.csv) { r in
                                        Divider()
                                        csvRow(header: false) { Text(verbatim: r.url).lineLimit(1).truncationMode(.middle) }
                                            user: { Text(verbatim: r.username.isEmpty ? "（空）" : r.username).lineLimit(1).truncationMode(.middle) }
                                            password: { SecretField(secret: r.password, emptyText: "（空）") }
                                            note: { Text(r.note.isEmpty ? "" : "有") }
                                    }
                                }
                            }
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            Text("不会迁移的内容").font(.title2.bold())
                            Text("通行密钥、“使用 Google / Apple 登录”、信用卡和地址不在 Chrome 的密码 CSV 中，需要在各网站重新设置。原网址、用户名、密码和备注会原样写入，不做修改。")
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(24)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
              VStack(spacing: 0) {
                Divider()
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 6) {
                        Label("CSV 含有未加密的密码。不要保存到 iCloud Drive、Dropbox 等云同步文件夹，导入后请立即删除。", systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange).lineLimit(2)
                        Toggle("我已核对上面 \(plan.csv.count) 个新增账号", isOn: $reviewed).disabled(plan.csv.isEmpty)
                    }
                    Spacer()
                    Button("导出 CSV…") { model.exportCSV() }
                        .buttonStyle(.borderedProminent).controlSize(.large)
                        .disabled(!reviewed || plan.blocked || plan.csv.isEmpty)
                }
                .padding(16)
              }
              .background(.background)
            }
            .onChange(of: plan.data) { reviewed = false }
        }
    }

    private func csvRow(header: Bool, @ViewBuilder url: () -> some View, @ViewBuilder user: () -> some View,
                        @ViewBuilder password: () -> some View, @ViewBuilder note: () -> some View) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            url().frame(maxWidth: .infinity, alignment: .leading)
            user().frame(maxWidth: .infinity, alignment: .leading)
            password().frame(maxWidth: .infinity, alignment: .leading)
            note().frame(width: 40, alignment: .leading)
        }
        .padding(.vertical, header ? 0 : 6)
        .foregroundStyle(header ? .secondary : .primary)
    }

    private func check(_ c: Check) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 1) {
                Text(c.title).bold()
                Text(c.detail).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        } icon: {
            switch c.status {
            case .ok: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            case .warning: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            case .blocked: Image(systemName: "xmark.octagon.fill").foregroundStyle(.red)
            }
        }
    }
}
