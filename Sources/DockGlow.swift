import AppKit
import ServiceManagement
import SwiftUI

@main
@MainActor
final class DockGlow: NSObject, NSApplicationDelegate {
    private let overlay = DockOverlay()
    private let loginItem = LoginItem()
    private let desktop = DesktopIconLayout()
    private let popover = NSPopover()
    private var statusItem: NSStatusItem?
    private var settingsWindow: NSWindow?

    static func main() {
        let app = NSApplication.shared
        let delegate = DockGlow()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
        withExtendedLifetime(delegate) {}
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let menu = NSMenu()
        let appMenu = NSMenu(title: "DockGlow")
        appMenu.addItem(withTitle: "关于 DockGlow", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(withTitle: "退出 DockGlow", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let appMenuItem = NSMenuItem()
        appMenuItem.submenu = appMenu
        menu.addItem(appMenuItem)

        let edit = NSMenu(title: "编辑")
        edit.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "复制", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let editItem = NSMenuItem()
        editItem.submenu = edit
        menu.addItem(editItem)
        NSApp.mainMenu = menu

        desktop.startIfEnabled()
        popover.behavior = .transient
        if UserDefaults.standard.object(forKey: "showsStatusItem") as? Bool ?? true {
            addStatusItem()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showSettingsWindow()
        return false
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        loginItem.refresh()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    private func addStatusItem() {
        guard statusItem == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let image = NSImage(systemSymbolName: "dock.rectangle", accessibilityDescription: "DockGlow")
        item.button?.image = image
        item.button?.toolTip = "DockGlow"
        item.button?.target = self
        item.button?.action = #selector(togglePopover)
        statusItem = item
    }

    @objc private func togglePopover() {
        if popover.isShown {
            popover.performClose(nil)
            return
        }
        if let window = settingsWindow, window.isVisible {
            window.makeKeyAndOrderFront(nil)
            return
        }
        guard let button = statusItem?.button else { return }
        loginItem.refresh()
        let size = settingsSize(on: button.window?.screen)
        popover.contentViewController = NSHostingController(rootView: settingsPanel(size: size))
        popover.contentSize = size
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func setStatusItemVisible(_ visible: Bool) {
        UserDefaults.standard.set(visible, forKey: "showsStatusItem")
        if visible {
            addStatusItem()
        } else if let item = statusItem {
            let moveSettings = popover.isShown
            popover.close()
            NSStatusBar.system.removeStatusItem(item)
            statusItem = nil
            if moveSettings { showSettingsWindow() }
        }
    }

    private func showSettingsWindow() {
        popover.close()
        loginItem.refresh()
        let window: NSWindow
        if let existing = settingsWindow {
            window = existing
        } else {
            let size = settingsSize(on: NSScreen.main)
            window = NSWindow(contentRect: CGRect(origin: .zero, size: size),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
            window.title = "DockGlow 设置"
            window.isReleasedWhenClosed = false
            window.contentViewController = NSHostingController(rootView: settingsPanel(size: size))
            window.center()
            settingsWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private func settingsPanel(size: CGSize) -> SettingsPanel {
        SettingsPanel(overlay: overlay, loginItem: loginItem, desktop: desktop, size: size) { [weak self] visible in
            self?.setStatusItemVisible(visible)
        }
    }

    private func settingsSize(on screen: NSScreen?) -> CGSize {
        let available = screen?.visibleFrame.size ?? CGSize(width: 484, height: 740)
        return CGSize(width: min(460, available.width - 24),
                      height: min(620, available.height - 80))
    }
}

@MainActor
private final class LoginItem: ObservableObject {
    @Published private(set) var status = SMAppService.mainApp.status
    @Published private(set) var errorMessage: String?

    var registered: Bool { status == .enabled || status == .requiresApproval }

    func refresh() {
        status = SMAppService.mainApp.status
    }

    func setRegistered(_ enabled: Bool) {
        errorMessage = nil
        defer { refresh() }
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            if SMAppService.mainApp.status != .requiresApproval {
                errorMessage = error.localizedDescription
            }
        }
    }
}

private enum SettingsTab: String, CaseIterable, Identifiable {
    case appearance = "外观"
    case position = "位置"
    case desktop = "桌面"
    case general = "通用"

    var id: Self { self }
}

private struct SettingsPanel: View {
    @ObservedObject var overlay: DockOverlay
    @ObservedObject var loginItem: LoginItem
    @ObservedObject var desktop: DesktopIconLayout
    @AppStorage("showsStatusItem") private var showsStatusItem = true
    @AppStorage("enabled") private var enabled = true
    @AppStorage("selectedSettingsTab") private var tab = SettingsTab.appearance
    let size: CGSize
    let setStatusItemVisible: (Bool) -> Void

    init(overlay: DockOverlay, loginItem: LoginItem, desktop: DesktopIconLayout, size: CGSize,
         setStatusItemVisible: @escaping (Bool) -> Void) {
        self.overlay = overlay
        self.loginItem = loginItem
        self.desktop = desktop
        self.size = size
        self.setStatusItemVisible = setStatusItemVisible
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            Group {
                if tab == .appearance {
                    ViewThatFits(in: .vertical) {
                        appearancePage.fixedSize(horizontal: false, vertical: true)
                        ScrollView { appearancePage }
                            .scrollIndicators(.hidden)
                    }
                    .frame(maxHeight: .infinity, alignment: .top)
                } else {
                    ScrollView {
                        Group {
                            if tab == .position {
                                SettingsView(editingPosition: true)
                            } else if tab == .desktop {
                                desktopSettings
                            } else {
                                generalSettings
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(18)
                    }
                }
            }
            .id(tab)
            Divider()
            footer
        }
        .frame(width: size.width, height: size.height)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var appearancePage: some View {
        SettingsView(editingPosition: false)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 9) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 34, height: 34)
                    .accessibilityHidden(true)
                Text("DockGlow")
                    .font(.title2.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Toggle("自定义指示器", isOn: $enabled)
                    .toggleStyle(.switch)
                    .controlSize(.small)
            }

            Picker("设置分类", selection: $tab) {
                ForEach(SettingsTab.allCases) { Text($0.rawValue).tag($0) }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            if !overlay.trusted {
                Button {
                    overlay.requestAccess()
                } label: {
                    Label("授予辅助功能权限…", systemImage: "exclamationmark.circle")
                }
                .help("DockGlow 需要辅助功能权限来读取 Dock 图标的位置")
            } else {
                Label("辅助功能已授权", systemImage: "checkmark.circle")
                    .foregroundStyle(.secondary)
                    .font(.caption)
            }
            Spacer()
            Button("退出 DockGlow") { NSApp.terminate(nil) }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
    }

    private var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
    }

    private var desktopSettings: some View {
        let right = desktop.options.alignRight
        return VStack(alignment: .leading, spacing: 14) {
            SettingsCard("桌面图标") {
                Toggle("自动排列", isOn: Binding(
                    get: { desktop.enabled },
                    set: { desktop.setEnabled($0) }
                ))
                .toggleStyle(.switch)
                Picker("对齐方式", selection: $desktop.options.alignRight) {
                    Text("靠左").tag(false)
                    Text("靠右").tag(true)
                }
                .pickerStyle(.segmented)
                Picker("排列方向", selection: $desktop.options.horizontal) {
                    Text("从上到下").tag(false)
                    Text(right ? "从右到左" : "从左到右").tag(true)
                }
                .pickerStyle(.segmented)
                Text(desktop.options.horizontal
                     ? "从主屏幕\(right ? "右" : "左")上角开始，每行排满后向下换行。"
                     : "从主屏幕\(right ? "右" : "左")上角开始，每列排满后向\(right ? "左" : "右")换列。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            SettingsCard("排序") {
                Picker("排序方式", selection: $desktop.options.sort.rule) {
                    ForEach(DesktopSort.Rule.allCases, id: \.self) { rule in
                        Text(rule.title).tag(rule)
                    }
                }
                .pickerStyle(.menu)
                if desktop.options.sort.rule != .original {
                    let dates = [.created, .modified].contains(desktop.options.sort.rule)
                    let sizes = desktop.options.sort.rule == .size
                    Picker("排序顺序", selection: $desktop.options.sort.descending) {
                        Text(dates ? "最早优先" : sizes ? "从小到大" : "升序").tag(false)
                        Text(dates ? "最新优先" : sizes ? "从大到小" : "降序").tag(true)
                    }
                    .pickerStyle(.segmented)
                }
                Toggle("文件夹优先", isOn: $desktop.options.sort.foldersFirst)
                    .toggleStyle(.switch)
                if let hint = sortHint {
                    Text(hint)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            SettingsCard("间距与边距") {
                desktopSlider("水平间距", $desktop.options.columnAdjustment, -60...160)
                desktopSlider("垂直间距", $desktop.options.rowAdjustment, -40...160)
                Divider()
                desktopSlider(right ? "右边距" : "左边距", $desktop.options.sideInset, 0...400)
                desktopSlider("上边距", $desktop.options.topInset, 0...400)
                Text("数值为相对默认布局的调整量，单位为点。负值缩小间距，过小可能导致文件名重叠。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Button("恢复默认") { desktop.options = DesktopLayoutOptions() }
                    .disabled(desktop.options == DesktopLayoutOptions())
                Spacer()
                Button("立即排列") { desktop.arrange() }
                    .disabled(!desktop.enabled)
            }
            if let message = desktop.message {
                Text(message)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var sortHint: String? {
        switch desktop.options.sort.rule {
        case .original: return "保留原有顺序，新增图标追加到末尾，重命名保留位置。"
        case .kind: return "按图片、视频、文档等大类排列，同类按名称排序。"
        case .fileExtension: return "按扩展名排列，例如 JPG 和 PNG 分开排列。"
        case .size: return "按文件字节数排列，文件夹和应用包按零处理。"
        default: return nil
        }
    }

    private func desktopSlider(_ title: String, _ value: Binding<Int>, _ range: ClosedRange<Int>) -> some View {
        HStack(spacing: 10) {
            Text(title).frame(width: 60, alignment: .leading)
            Slider(value: Binding(get: { Double(value.wrappedValue) },
                                  set: { value.wrappedValue = Int($0.rounded()) }),
                   in: Double(range.lowerBound)...Double(range.upperBound), step: 1) {
                Text(title)
            }
            .labelsHidden()
            Text("\(value.wrappedValue) 点")
                .monospacedDigit()
                .frame(width: 52, alignment: .trailing)
            Stepper(title, value: value, in: range).labelsHidden()
        }
    }

    private var generalSettings: some View {
        VStack(alignment: .leading, spacing: 16) {
            SettingsCard("启动与菜单栏") {
                Toggle("登录时启动", isOn: Binding(
                    get: { loginItem.registered },
                    set: { loginItem.setRegistered($0) }
                ))
                if loginItem.status == .requiresApproval {
                    Button("在系统设置中允许登录启动…") {
                        SMAppService.openSystemSettingsLoginItems()
                    }
                }
                if let error = loginItem.errorMessage {
                    Text("无法更改登录启动设置：\(error)")
                        .foregroundStyle(.secondary)
                }
                Divider()
                Toggle("显示菜单栏图标", isOn: Binding(
                    get: { showsStatusItem },
                    set: setStatusItemVisible
                ))
                Text("隐藏图标后，DockGlow 会继续在后台运行。重新打开 DockGlow 即可进入设置。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .toggleStyle(.switch)

            SettingsCard("系统 Dock") {
                Text("在「系统设置 → 桌面与程序坞」关闭「显示打开应用程序的指示灯」，可避免原生和自定义指示器同时出现。")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            SettingsCard("关于") {
                HStack {
                    Text("当前版本")
                    Spacer()
                    Text("v\(appVersion)")
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                Divider()
                Button("关于 DockGlow…") {
                    NSApp.activate(ignoringOtherApps: true)
                    NSApp.orderFrontStandardAboutPanel(nil)
                }
            }
        }
    }
}
