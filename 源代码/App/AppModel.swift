import AppKit
import SwiftUI

enum Page: Hashable {
    case overview, all, category(Category), sameSite, internalDuplicates, manual, problems, export

    var title: String {
        switch self {
        case .overview: return "导入与概览"
        case .all: return "全部账号"
        case .category(let c): return c.name
        case .sameSite: return "同网站不同用户名"
        case .internalDuplicates: return "内部重复"
        case .manual: return "人工清单"
        case .problems: return "格式异常的行"
        case .export: return "检查与导出"
        }
    }
    var isAccountList: Bool {
        switch self {
        case .all, .category, .sameSite, .internalDuplicates: return true
        default: return false
        }
    }
}

struct Message: Identifiable {
    let id = UUID()
    let title: String
    let text: String
}

/// 全部状态只存在于内存，退出即消失。
@MainActor
final class AppModel: ObservableObject {
    @Published private(set) var files: [Source: ImportedFile] = [:]
    @Published private(set) var analysis: Analysis?
    @Published private(set) var decisions: [AccountKey: Decision] = [:]
    @Published private(set) var plan: ExportPlan?
    @Published private(set) var importWarnings: [Source: String] = [:]
    @Published var page: Page = .overview
    @Published var selection: Set<AccountKey> = []
    @Published var message: Message?
    @Published var doneTasks: Set<String> = []

    private typealias Step = (name: String, keys: [AccountKey], decisions: [AccountKey: Decision])
    private var undoStack: [Step] = []
    private var redoStack: [Step] = []
    /// 原始文件的设备号与文件号，用于阻止导出时覆盖
    private var sourceIdentities: [Source: String] = [:]

    var hasData: Bool { !files.isEmpty }
    var undoName: String? { undoStack.last?.name }
    var redoName: String? { redoStack.last?.name }
    var pendingCount: Int { analysis?.items.count { Analysis.isPending($0, decisions) } ?? 0 }

    // MARK: 导入

    func load(_ url: URL, as source: Source) {
        do {
            let data = try SafeFile.read(url)
            let file = try Importer.load(data, as: source, fileName: url.lastPathComponent)
            if !decisions.isEmpty, !confirm("重新导入会清空已做的选择", "更换文件后需要重新比对，您之前的选择会被清空。", ok: "重新导入") { return }
            files[source] = file
            sourceIdentities[source] = SafeFile.identity(url)
            importWarnings[source] = SafeFile.cloudWarning(url)
            decisions = [:]; undoStack = []; redoStack = []; doneTasks = []; selection = []
            refresh(analyze: true)
        } catch {
            message = Message(title: "没有导入\(source.name)文件", text: error.localizedDescription)
        }
    }

    func clear() {
        files = [:]; sourceIdentities = [:]; importWarnings = [:]
        analysis = nil; plan = nil
        decisions = [:]; undoStack = []; redoStack = []; doneTasks = []; selection = []
        page = .overview
        Clipboard.clearIfOurs()
    }

    private func refresh(analyze: Bool = false) {
        guard let chrome = files[.chrome], let apple = files[.apple] else { analysis = nil; plan = nil; return }
        if analyze { analysis = Analyzer.analyze(chrome: chrome.records, apple: apple.records) }
        plan = ExportPlan.build(chrome: chrome, apple: apple, analysis: analysis!, decisions: decisions)
    }

    // MARK: 决定与撤销

    func decide(_ keys: [AccountKey], _ decision: Decision, name: String) {
        var next = decisions
        for k in keys { next[k] = decision }
        guard next != decisions else { return }
        undoStack.append((name, keys, decisions))
        redoStack = []
        decisions = next
        refresh()
    }

    func undo() {
        guard let step = undoStack.popLast() else { return }
        redoStack.append((step.name, step.keys, decisions))
        decisions = step.decisions
        refresh()
        show(step.keys)
    }

    func redo() {
        guard let step = redoStack.popLast() else { return }
        undoStack.append((step.name, step.keys, decisions))
        decisions = step.decisions
        refresh()
        show(step.keys)
    }

    /// 撤销或重做后回到受影响的账号，否则自动跳转后看不出撤销了哪一个
    private func show(_ keys: [AccountKey]) {
        guard keys.count == 1, items(on: page).contains(where: { $0.id == keys[0] }) else { return }
        selection = Set(keys)
    }

    // MARK: 列表

    func items(on page: Page) -> [AccountItem] {
        guard let items = analysis?.items else { return [] }
        switch page {
        case .all: return items
        case .category(let c): return items.filter { $0.category == c }
        case .sameSite: return items.filter { $0.tags.contains(.sameSiteOtherUser) }
        case .internalDuplicates:
            return items.filter { !$0.tags.isDisjoint(with: [.chromeDuplicate, .appleDuplicate, .appleConflict]) || $0.chromeDistinct.count > 1 }
        default: return []
        }
    }

    func decisionText(_ item: AccountItem) -> String {
        switch item.category {
        case .identical: return "去重，无需处理"
        case .appleOnly: return "保留"
        default: break
        }
        guard let d = Analysis.effective(item, decisions) else { return "待决定" }
        let label = analysis?.label(d.choice, for: item) ?? ""
        return decisions[item.id] == nil ? "建议\(label)" : label
    }

    // MARK: 导出

    func exportCSV() {
        guard let plan, !plan.blocked, !plan.csv.isEmpty else { return }
        save(plan.data, name: "导入到Apple密码.csv", title: "导出 CSV",
             done: "已写入 \(plan.csv.count) 个账号，并已回读核对。\n\n这个文件含有未加密的密码。导入 Apple 密码 App 后请立即删除它，并清空废纸篓。",
             containsPasswords: true)
    }

    func exportManual(includePasswords: Bool) {
        guard let plan else { return }
        if includePasswords, !confirm("清单将包含明文密码", "任何能打开这个文件的人都能看到密码。更安全的做法是导出不含密码的清单，并在本应用中查看密码。", ok: "仍要包含密码") { return }
        save(plan.manualText(includePasswords: includePasswords), name: includePasswords ? "人工清单（含密码）.txt" : "人工清单.txt",
             title: "导出人工清单",
             done: includePasswords ? "清单含有未加密的密码，处理完请立即删除，并清空废纸篓。" : "清单不含密码，但含有网站和用户名。",
             containsPasswords: includePasswords)
    }

    private func save(_ data: Data, name: String, title: String, done: String, containsPasswords: Bool) {
        let panel = NSSavePanel()
        panel.title = title
        panel.prompt = "导出"
        panel.nameFieldStringValue = name
        panel.isExtensionHidden = false
        panel.showsTagField = false
        panel.message = containsPasswords
            ? "文件含有未加密的密码。请不要保存到 iCloud Drive、Dropbox 等云同步文件夹。"
            : "请选择保存位置，不建议使用云同步文件夹。"
        guard let url = PanelLocation.run(panel) else { return }
        if let warning = SafeFile.cloudWarning(url),
           !confirm("这个位置可能会同步到云端", warning, ok: "仍要保存到这里") { return }
        do {
            try SafeFile.write(data, to: url, protecting: Set(sourceIdentities.values))
            message = Message(title: "已导出“\(url.lastPathComponent)”", text: done)
        } catch {
            message = Message(title: "导出没有完成", text: error.localizedDescription)
        }
    }

    /// 默认按钮是“取消”，按回车不会执行有风险的操作
    func confirm(_ title: String, _ text: String, ok: String) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = text
        alert.addButton(withTitle: "取消")
        alert.addButton(withTitle: ok)
        return alert.runModal() == .alertSecondButtonReturn
    }
}

/// 首次打开选择窗口时停在“下载”，因为系统默认的“文稿”常常开着 iCloud 同步。
/// 之后沿用本次运行中上次选择的文件夹（只记在内存里）。
@MainActor
enum PanelLocation {
    private static var folder: URL? = getpwuid(getuid())?.pointee.pw_dir.map {
        URL(fileURLWithPath: String(cString: $0)).appendingPathComponent("Downloads")
    }
    static func run(_ panel: NSSavePanel) -> URL? {
        panel.directoryURL = folder
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        folder = url.deletingLastPathComponent()
        return url
    }
}

/// 只有用户点按“复制”时才会调用。
@MainActor
enum Clipboard {
    private static var ourChange: Int?

    static func copy(_ secret: Secret) {
        let board = NSPasteboard.general
        // 仅限本机：不通过“通用剪贴板”传到 iPhone 或其他 Mac
        board.prepareForNewContents(with: .currentHostOnly)
        board.setString(secret.reveal(), forType: .string)
        // 剪贴板管理工具的通用约定：不记录此内容
        board.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
        let change = board.changeCount
        ourChange = change
        DispatchQueue.main.asyncAfter(deadline: .now() + 60) {
            if ourChange == change { clearIfOurs() }
        }
    }

    static func clearIfOurs() {
        if let c = ourChange, NSPasteboard.general.changeCount == c { NSPasteboard.general.clearContents() }
        ourChange = nil
    }
}

/// 从系统读取本应用实际生效的权限，而不是写死一句“已隔离”。
enum SecurityStatus {
    static func entitlement(_ name: String) -> Bool {
        guard let task = SecTaskCreateFromSelf(nil) else { return false }
        return (SecTaskCopyValueForEntitlement(task, name as CFString, nil) as? Bool) ?? false
    }
    static var sandboxed: Bool { entitlement("com.apple.security.app-sandbox") }
    static var network: Bool {
        entitlement("com.apple.security.network.client") || entitlement("com.apple.security.network.server")
    }
}
