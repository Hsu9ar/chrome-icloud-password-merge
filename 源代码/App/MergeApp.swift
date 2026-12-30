import SwiftUI

@main
struct MergeApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = AppModel()

    var body: some Scene {
        Window("密码合并助手", id: "main") {
            RootView()
                .environmentObject(model)
                .frame(minWidth: 1040, minHeight: 640)
                .background(CloseButtonQuits())
                .onAppear { delegate.model = model }
        }
        .defaultSize(width: 1240, height: 780)
        .restorationBehavior(.disabled)
        .commands {
            CommandGroup(replacing: .undoRedo) {
                Button(model.undoName.map { "撤销“\($0)”" } ?? "撤销") { model.undo() }
                    .keyboardShortcut("z").disabled(model.undoName == nil)
                Button(model.redoName.map { "重做“\($0)”" } ?? "重做") { model.redo() }
                    .keyboardShortcut("z", modifiers: [.command, .shift]).disabled(model.redoName == nil)
            }
            CommandGroup(replacing: .saveItem) {
                Button("关闭并退出") { NSApp.terminate(nil) }.keyboardShortcut("w")
            }
            CommandGroup(replacing: .help) {}
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var model: AppModel?

    func applicationWillFinishLaunching(_ notification: Notification) {
        // 不生成内存转储文件，不保存窗口状态
        var none = rlimit(rlim_cur: 0, rlim_max: 0)
        setrlimit(RLIMIT_CORE, &none)
        UserDefaults.standard.register(defaults: ["NSQuitAlwaysKeepsWindows": false])
        NSWindow.allowsAutomaticWindowTabbing = false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        MainActor.assumeIsolated {
            guard let model, model.hasData else { return .terminateNow }
            if model.confirm("要退出吗？", "导入的内容和您做的选择只保存在内存中，退出后会全部清除。已导出的文件不受影响。", ok: "退出并清除") {
                model.clear()
                return .terminateNow
            }
            return .terminateCancel
        }
    }
}

/// 让红色关闭按钮走“退出”流程：先询问，确认后窗口才消失，避免误关丢失已做的选择。
private struct CloseButtonQuits: NSViewRepresentable {
    final class Probe: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let button = window?.standardWindowButton(.closeButton) else { return }
            button.target = NSApp
            button.action = #selector(NSApplication.terminate(_:))
        }
    }
    func makeNSView(context: Context) -> Probe { Probe() }
    func updateNSView(_ view: Probe, context: Context) {}
}
