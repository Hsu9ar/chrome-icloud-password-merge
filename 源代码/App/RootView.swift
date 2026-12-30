import SwiftUI

extension Category {
    var color: Color {
        switch self {
        case .conflict: return .red
        case .chromeConflict: return .orange
        case .needsReview: return .yellow
        case .chromeOnly: return .blue
        case .appleOnly: return .gray
        case .identical: return .green
        }
    }
    var icon: String {
        switch self {
        case .conflict: return "exclamationmark.triangle"
        case .chromeConflict: return "arrow.triangle.branch"
        case .needsReview: return "questionmark.circle"
        case .chromeOnly: return "plus.circle"
        case .appleOnly: return "lock.circle"
        case .identical: return "checkmark.circle"
        }
    }
}

struct RootView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        NavigationSplitView {
            Sidebar().navigationSplitViewColumnWidth(min: 200, ideal: 220, max: 280)
        } detail: {
            Group {
                switch model.page {
                case .overview: OverviewView()
                case .manual: ManualView()
                case .problems: ProblemsView()
                case .export: ExportView()
                default: AccountsView(page: model.page).id(model.page)
                }
            }
            // 内容再长也只在内部滚动，不把窗口撑高
            .frame(minWidth: 780, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
            .navigationTitle(model.page.title)
            .toolbar {
                ToolbarItemGroup {
                    Button { model.undo() } label: { Label("撤销", systemImage: "arrow.uturn.backward") }
                        .disabled(model.undoName == nil).help(model.undoName.map { "撤销“\($0)”" } ?? "没有可撤销的操作")
                    Button { model.redo() } label: { Label("重做", systemImage: "arrow.uturn.forward") }
                        .disabled(model.redoName == nil).help(model.redoName.map { "重做“\($0)”" } ?? "没有可重做的操作")
                }
            }
        }
        .alert(item: $model.message) { m in
            Alert(title: Text(verbatim: m.title), message: Text(verbatim: m.text), dismissButton: .default(Text("好")))
        }
    }
}

struct Sidebar: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        List(selection: Binding(get: { Optional(model.page) }, set: { if let p = $0 { model.selection = []; model.page = p } })) {
            row(.overview, "square.and.arrow.down", nil)
            if model.analysis != nil {
                Section("需要您决定") {
                    ForEach([Category.conflict, .chromeConflict, .needsReview], id: \.self) { category($0) }
                }
                Section("已有默认处理") {
                    ForEach([Category.chromeOnly, .appleOnly, .identical], id: \.self) { category($0) }
                }
                Section("其他视角") {
                    row(.all, "list.bullet", count(.all))
                    row(.sameSite, "person.2", count(.sameSite))
                    row(.internalDuplicates, "square.on.square", count(.internalDuplicates))
                    if let n = model.plan?.problems.count, n > 0 { row(.problems, "exclamationmark.octagon", n) }
                }
                Section("完成迁移") {
                    row(.manual, "checklist", model.plan?.manual.count)
                    row(.export, "square.and.arrow.up", nil)
                }
            }
        }
        .safeAreaInset(edge: .bottom) { SecurityBadge().padding(12) }
    }

    private func count(_ p: Page) -> Int { model.items(on: p).count }
    private func category(_ c: Category) -> some View { row(.category(c), c.icon, count(.category(c)), tint: c.color) }
    private func row(_ p: Page, _ icon: String, _ n: Int?, tint: Color = .accentColor) -> some View {
        Label { Text(p.title) } icon: { Image(systemName: icon).foregroundStyle(tint) }
            .badge(n.map { Text("\($0)") })
            .tag(p)
    }
}

struct SecurityBadge: View {
    private let sandboxed = SecurityStatus.sandboxed, network = SecurityStatus.network
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(sandboxed ? "沙盒已启用" : "沙盒未启用", systemImage: sandboxed ? "checkmark.shield" : "xmark.shield")
                .foregroundStyle(sandboxed ? Color.secondary : .red)
            Label(sandboxed && !network ? "没有网络权限" : "网络未被隔离", systemImage: sandboxed && !network ? "wifi.slash" : "wifi")
                .foregroundStyle(sandboxed && !network ? Color.secondary : .red)
        }
        .font(.callout)
        .frame(maxWidth: .infinity, alignment: .leading)
        .help("由系统报告的本应用实际权限")
    }
}

// MARK: 导入与概览

struct OverviewView: View {
    @EnvironmentObject var model: AppModel
    @State private var confirmClear = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                HStack(alignment: .top, spacing: 16) {
                    DropCard(source: .chrome)
                    DropCard(source: .apple)
                }
                if let analysis = model.analysis { stats(analysis) }
                else { Text("导入两个文件后会自动比对。应用不会修改 Chrome、iCloud 或原始文件。").foregroundStyle(.secondary) }
                if model.hasData {
                    Button("清除已导入的全部内容", role: .destructive) { confirmClear = true }
                        .confirmationDialog("清除已导入的内容和您的选择？", isPresented: $confirmClear) {
                            Button("清除", role: .destructive) { model.clear() }
                            Button("取消", role: .cancel) {}
                        } message: { Text("原始文件和已导出的文件不受影响。") }
                }
            }
            .padding(24)
            .frame(maxWidth: 980, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    @ViewBuilder private func stats(_ analysis: Analysis) -> some View {
        let total = model.files.values.reduce(0) { $0 + $1.totalRows }
        VStack(alignment: .leading, spacing: 12) {
            Text("比对结果").font(.title2.bold())
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 135), spacing: 12)], spacing: 12) {
                StatCard(title: "总密码数", value: total, note: "两个文件的全部记录", color: .primary) { model.page = .all }
                ForEach([Category.identical, .chromeOnly, .appleOnly, .conflict], id: \.self) { c in
                    StatCard(title: c.name, value: model.items(on: .category(c)).count, note: "账号", color: c.color) { model.page = .category(c) }
                }
                StatCard(title: "待处理", value: model.pendingCount, note: "需要您决定的账号", color: .orange) {
                    let first = [Category.conflict, .chromeConflict, .needsReview, .chromeOnly]
                        .first { c in model.items(on: .category(c)).contains { Analysis.isPending($0, model.decisions) } }
                    model.page = first.map(Page.category) ?? .export
                }
            }
            Text("一个账号可能对应多条记录（例如两边各一条），所以账号数之和小于总密码数。")
                .font(.callout).foregroundStyle(.secondary)
            if let n = model.plan?.problems.count, n > 0 {
                HStack {
                    Label("有 \(n) 行格式异常，没有参与比对", systemImage: "exclamationmark.octagon").foregroundStyle(.red)
                    Button("查看") { model.page = .problems }
                }
            }
        }
    }
}

struct StatCard: View {
    let title: String, value: Int, note: String, color: Color
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.callout).foregroundStyle(.secondary)
                Text("\(value)").font(.system(size: 30, weight: .semibold)).monospacedDigit().foregroundStyle(color)
                Text(note).font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct DropCard: View {
    @EnvironmentObject var model: AppModel
    let source: Source
    @State private var targeted = false

    var body: some View {
        let file = model.files[source]
        VStack(spacing: 10) {
            Image(systemName: file == nil ? "doc.badge.plus" : "checkmark.circle.fill")
                .font(.system(size: 32)).foregroundStyle(file == nil ? Color.secondary : .green)
            Text(source == .chrome ? "Chrome 密码" : "iCloud 密码（Apple 密码 App）").font(.headline)
            if let file {
                Text(verbatim: file.fileName).lineLimit(1).truncationMode(.middle)
                Text("\(file.totalRows) 条记录").foregroundStyle(.secondary)
            } else {
                Text("把 CSV 文件拖到这里，或点按下方按钮").foregroundStyle(.secondary)
            }
            Button(file == nil ? "选择文件…" : "更换文件…") { choose() }
            if let warning = model.importWarnings[source] {
                Label { Text(verbatim: warning) } icon: { Image(systemName: "exclamationmark.icloud") }
                    .font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, minHeight: 190)
        .background(targeted ? Color.accentColor.opacity(0.12) : Color.clear)
        .overlay(RoundedRectangle(cornerRadius: 12)
            .strokeBorder(targeted ? Color.accentColor : .secondary.opacity(0.5), style: .init(lineWidth: 1.5, dash: file == nil ? [6] : [])))
        .contentShape(Rectangle())
        .onDrop(of: [.fileURL], isTargeted: $targeted) { providers in
            guard providers.count == 1, let provider = providers.first else {
                model.message = Message(title: "一次只能放入一个文件", text: "请把 Chrome 和 iCloud 的文件分别拖到对应区域。")
                return false
            }
            // 只取得文件位置，不让系统复制文件
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                Task { @MainActor in
                    if let url { model.load(url, as: source) }
                    else { model.message = Message(title: "无法读取拖入的文件", text: "请改用“选择文件…”按钮。") }
                }
            }
            return true
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.message = "选择从 \(source == .chrome ? "Chrome" : "Apple 密码 App") 导出的 CSV 文件"
        if let url = PanelLocation.run(panel) { model.load(url, as: source) }
    }
}

struct ProblemsView: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("这些行无法安全读取，应用没有猜测其中的内容，也不会导出。请在密码管理器中核对对应账号。").padding()
            Table(model.plan?.problems ?? []) {
                TableColumn("文件") { Text($0.source.name) }.width(80)
                TableColumn("行号") { Text("\($0.line)").monospacedDigit() }.width(70)
                TableColumn("原因") { Text($0.reason) }
                TableColumn("位置") { p in Text(verbatim: p.after.map { "在“\($0)”之后" } ?? "文件开头") }
            }
        }
    }
}
