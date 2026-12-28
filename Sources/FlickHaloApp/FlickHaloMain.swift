import AppKit
import FlickHaloKit
import SwiftUI

@MainActor
final class FlickHaloAppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var coordinator: AppCoordinator!
    private var floatingPanel: NonActivatingPanel!
    private var settingsController: SettingsWindowController!
    private var statusItem: NSStatusItem!
    private var systemKeyboardMenuItem: NSMenuItem?
    private var automaticKeyboardMenuItem: NSMenuItem?
    private var launchAtLoginMenuItem: NSMenuItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        coordinator = AppCoordinator()
        settingsController = SettingsWindowController(coordinator: coordinator)
        coordinator.onOpenSettingsRequested = { [weak self] in
            self?.settingsController.show()
        }
        coordinator.onOpenPermissionsRequested = { [weak self] in
            self?.settingsController.show(section: .permissions)
        }
        coordinator.onConfigureAIRequested = { [weak self] in
            self?.settingsController.show(section: .llmAndActions)
        }
        coordinator.onRecordingStateChanged = { [weak self] isRecording in
            self?.updateMenuBarIcon(isRecording: isRecording)
        }

        setupEditingMenu()
        setupFloatingPanel()
        setupMenuBarItem()
        coordinator.keyboard.start()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if coordinator?.visualState == .idleOrb { expandVoicePod() }
        return false
    }

    private func setupFloatingPanel() {
        let initialSize = coordinator.currentOrbSize
        let panel = NonActivatingPanel(contentRect: NSRect(origin: .zero, size: initialSize))
        let hostingView = NSHostingView(rootView: CapsuleRootView(coordinator: coordinator))
        hostingView.sizingOptions = []
        hostingView.wantsLayer = true
        hostingView.layer?.backgroundColor = NSColor.clear.cgColor
        panel.contentView = hostingView

        coordinator.attachPanel(panel)
        panel.orderFrontRegardless()
        self.floatingPanel = panel
    }

    // Accessory apps do not get the usual document menus automatically.
    // Let AppKit deliver standard shortcuts to the active field editor.
    private func setupEditingMenu() {
        let main = NSMenu()
        let appMenu = NSMenu(title: "FlickHalo")
        main.addItem(withTitle: "FlickHalo", action: nil, keyEquivalent: "").submenu = appMenu
        appMenu.addItem(withTitle: "设置…", action: #selector(openSettings), keyEquivalent: ",").target = self
        appMenu.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        appMenu.addItem(withTitle: "退出 FlickHalo", action: #selector(quitApp), keyEquivalent: "q").target = self
        let edit = NSMenu(title: "编辑")
        main.addItem(withTitle: "编辑", action: nil, keyEquivalent: "").submenu = edit
        edit.addItem(withTitle: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "重做", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "复制", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        NSApp.mainMenu = main
    }

    private func setupMenuBarItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        updateMenuBarIcon(isRecording: false)

        let menu = NSMenu()
        menu.delegate = self
        @discardableResult
        func add(_ title: String, _ symbol: String, _ action: Selector, key: String = "") -> NSMenuItem {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            item.target = self
            return item
        }
        add("打开听写", PodTab.voice.systemImage, #selector(expandVoicePod))
        add("问 AI", PodTab.askAI.systemImage, #selector(expandAskAIPod))
        add("切换触控键盘", "keyboard", #selector(toggleKeyboard))
        automaticKeyboardMenuItem = add("点输入框自动弹出", "keyboard.badge.ellipsis", #selector(toggleAutomaticKeyboard))
        systemKeyboardMenuItem = add("切换系统辅助功能键盘", "accessibility", #selector(toggleSystemKeyboard))
        add("键盘设置…", "slider.horizontal.3", #selector(openKeyboardSettings))
        add("快捷键", PodTab.keystrip.systemImage, #selector(expandKeystripPod))
        add("短语", PodTab.snippets.systemImage, #selector(expandSnippets))
        menu.addItem(.separator())
        add("收起", "chevron.down", #selector(collapseToOrb))
        add("重置悬浮窗位置", "arrow.counterclockwise", #selector(resetPanelPosition))
        add("移至另一台显示器", "display.2", #selector(moveToNextScreen))
        menu.addItem(.separator())
        launchAtLoginMenuItem = add("登录时自动启动", "sunrise", #selector(toggleLaunchAtLogin))
        add("设置…", "gearshape", #selector(openSettings), key: ",")
        add("关于 FlickHalo · 轻环", "info.circle", #selector(showAbout))
        add("项目主页", "link", #selector(openProject))
        menu.addItem(.separator())
        add("退出 FlickHalo", "power", #selector(quitApp), key: "q")
        statusItem.menu = menu
    }

    private func updateMenuBarIcon(isRecording: Bool) {
        guard let button = statusItem?.button else { return }
        let symbol = isRecording ? "mic.circle.fill" : "waveform.circle.fill"
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "FlickHalo")
        button.image?.isTemplate = true
    }

    @objc private func expandVoicePod() {
        floatingPanel.orderFrontRegardless()
        coordinator.expandPod(tab: .voice)
    }

    @objc private func expandAskAIPod() {
        floatingPanel.orderFrontRegardless()
        coordinator.expandPod(tab: .askAI)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        automaticKeyboardMenuItem?.state = coordinator.keyboard.automatic ? .on : .off
        if let item = systemKeyboardMenuItem {
            let enabled = coordinator.keyboard.refreshSystemKeyboardState()
            item.title = enabled ? "关闭系统辅助功能键盘" : "打开系统辅助功能键盘"
            item.state = enabled ? .on : .off
        }
        if let loginItem = launchAtLoginMenuItem {
            loginItem.state = LaunchAtLogin.isEnabled ? .on : .off
        }
    }

    @objc private func toggleKeyboard() { coordinator.keyboard.toggle() }
    @objc private func toggleAutomaticKeyboard() { coordinator.keyboard.automatic.toggle() }
    @objc private func openKeyboardSettings() { settingsController.show(section: .keyboard) }
    @objc private func toggleSystemKeyboard() { coordinator.keyboard.toggleSystemKeyboard() }
    @objc private func toggleLaunchAtLogin() {
        let next = !LaunchAtLogin.isEnabled
        let result = LaunchAtLogin.setEnabled(next)
        if let message = result.message {
            coordinator.showToast(result.enabled == next ? .info : .warning, message)
        } else {
            coordinator.showToast(.info, result.enabled ? "已开启登录时自动启动" : "已关闭登录时自动启动")
        }
    }

    @objc private func expandKeystripPod() {
        floatingPanel.orderFrontRegardless()
        coordinator.expandPod(tab: .keystrip)
    }

    @objc private func expandSnippets() {
        floatingPanel.orderFrontRegardless()
        coordinator.expandPod(tab: .snippets)
    }

    @objc private func collapseToOrb() {
        floatingPanel.orderFrontRegardless()
        coordinator.collapseToOrb()
    }

    @objc private func resetPanelPosition() {
        floatingPanel.orderFrontRegardless()
        coordinator.resetPanelToDefaultPosition()
    }

    @objc private func moveToNextScreen() {
        floatingPanel.orderFrontRegardless()
        coordinator.movePanelToNextScreen()
    }

    @objc private func openSettings() {
        settingsController.show()
    }

    @objc private func showAbout() {
        NSApp.activate(ignoringOtherApps: true)
        NSApp.orderFrontStandardAboutPanel(options: [.applicationName: "FlickHalo · 轻环"])
    }

    @objc private func openProject() {
        if let url = URL(string: "https://github.com/Gurara-nya/FlickHalo") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
}

@main
enum FlickHaloMain {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        let delegate = FlickHaloAppDelegate()
        app.delegate = delegate
        app.run()
    }
}
