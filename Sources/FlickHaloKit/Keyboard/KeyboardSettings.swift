import AppKit
import Observation
import SwiftUI

@MainActor @Observable
final class KeyboardPreferences {
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored var changed: () -> Void = {}
    var automatic: Bool { didSet { defaults.set(automatic, forKey: "keyboard.auto"); changed() } }
    var respectHardware: Bool { didSet { defaults.set(respectHardware, forKey: "keyboard.hardware"); changed() } }
    var paste: Bool { didSet { defaults.set(paste, forKey: "keyboard.paste") } }
    var language: KeyboardLanguage { didSet { defaults.set(language.rawValue, forKey: "keyboard.language"); changed() } }
    var floating: Bool { didSet { defaults.set(floating, forKey: "keyboard.float"); changed() } }
    var connected = false
    var coexist = false
    var visible = false
    var notice = ""

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        automatic = defaults.object(forKey: "keyboard.auto") as? Bool ?? true
        respectHardware = defaults.object(forKey: "keyboard.hardware") as? Bool ?? true
        paste = defaults.bool(forKey: "keyboard.paste")
        floating = defaults.bool(forKey: "keyboard.float")
        language = KeyboardLanguage(rawValue: defaults.string(forKey: "keyboard.language") ?? "") ?? .chinese
    }

    private func id(_ screen: NSScreen) -> String {
        let display = (screen.deviceDescription[.init("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
        return "keyboard.position.\(display).\(screen.frame.width > screen.frame.height ? "wide" : "tall")"
    }
    func position(_ screen: NSScreen) -> CGPoint? {
        guard let p = defaults.array(forKey: id(screen)) as? [Double], p.count == 2 else { return nil }
        return CGPoint(x: p[0], y: p[1])
    }
    func save(_ point: CGPoint, on screen: NSScreen) { defaults.set([point.x,point.y], forKey: id(screen)) }
    func reset() {
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix("keyboard.position.") {
            defaults.removeObject(forKey: key)
        }
        floating = false
    }
}

struct KeyboardSettings: View {
    @Bindable var coordinator: AppCoordinator
    @ViewState private var sample = ""
    @ViewState private var confirmReset = false
    var body: some View {
        let keyboard = coordinator.keyboard
        @Bindable var prefs = keyboard.preferences
        Section {
            Picker("呼出方式", selection: $prefs.automatic) {
                Text("点输入框自动弹出").tag(true)
                Text("只手动呼出").tag(false)
            }.pickerStyle(.segmented)
            Toggle("接入实体键盘时自动收起", isOn: $prefs.respectHardware)
            if prefs.connected && prefs.respectHardware {
                Label("检测到实体键盘，仍可手动呼出", systemImage: "keyboard").foregroundStyle(.secondary)
            }
            if !coordinator.focusMonitor.isAccessibilityTrusted {
                Button("允许辅助功能以输入到其他应用…") { coordinator.focusMonitor.promptAccessibilityPermission() }
            }
            if coordinator.settings.orbWheel.doubleTap.shortcut != .command(.touchKeyboard) ||
                !coordinator.settings.orbWheel.doubleTap.enabled {
                Button("将双击悬浮球设为切换触控键盘") {
                    coordinator.settings.orbWheel.doubleTap.shortcut = .command(.touchKeyboard)
                    coordinator.settings.orbWheel.doubleTap.enabled = true
                }
            }
        }
        Section {
            Picker("输入模式", selection: $prefs.language) {
                ForEach(KeyboardLanguage.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            Toggle("紧凑浮动", isOn: $prefs.floating)
            Toggle("兼容粘贴（临时使用剪贴板）", isOn: $prefs.paste)
            TextField("测试输入框", text: $sample, prompt: Text("点这里，试试 nihao"))
            HStack {
                Button(prefs.visible ? "收起键盘" : "显示键盘") { keyboard.toggle() }
                Button("恢复键盘位置") { prefs.reset() }
                Spacer()
                Button("清除本机词频…") { confirmReset = true }
                    .confirmationDialog("清除轻环学到的拼音词频？", isPresented: $confirmReset) {
                        Button("清除", role: .destructive) { keyboard.resetLearning() }
                    }
            }
            if !prefs.notice.isEmpty { Text(prefs.notice).foregroundStyle(.secondary) }
        } footer: {
            Text("简体拼音可离线组词。系统直通由 macOS 显示候选。仅当目标应用不接受直接输入时开启兼容粘贴。")
        }
        Section {
            if prefs.coexist { Text("检测到 erhai-osk，系统键盘可能自动重开。轻环保留系统服务，请按需手动呼出轻环。") }
            Button("打开系统辅助功能键盘设置…") { TouchKeyboardController.systemKeyboard() }
        } footer: { Text("登录、锁屏和密码框请使用系统键盘。") }
    }
}
