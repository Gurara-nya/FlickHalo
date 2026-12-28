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
    var allowSecureInput: Bool { didSet { defaults.set(allowSecureInput, forKey: "keyboard.secureDirect"); changed() } }
    var keyFlicks: Bool { didSet { defaults.set(keyFlicks, forKey: "keyboard.flicks"); changed() } }
    var language: KeyboardLanguage { didSet { defaults.set(language.rawValue, forKey: "keyboard.language"); changed() } }
    var floating: Bool { didSet { defaults.set(floating, forKey: "keyboard.float"); changed() } }
    var split: Bool { didSet { defaults.set(split, forKey: "keyboard.split"); changed() } }
    var padMiniAvailable = false
    var padMiniEnabled: Bool { didSet { defaults.set(padMiniEnabled, forKey: "keyboard.padMini"); changed() } }
    var connected = false
    var coexist = false
    var visible = false
    var systemKeyboardActive = false
    var notice = ""

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        automatic = defaults.object(forKey: "keyboard.auto") as? Bool ?? true
        respectHardware = defaults.object(forKey: "keyboard.hardware") as? Bool ?? true
        paste = defaults.bool(forKey: "keyboard.paste")
        allowSecureInput = defaults.object(forKey: "keyboard.secureDirect") as? Bool ?? true
        keyFlicks = defaults.object(forKey: "keyboard.flicks") as? Bool ?? true
        padMiniEnabled = defaults.bool(forKey: "keyboard.padMini")
        split = defaults.bool(forKey: "keyboard.split")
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
    @FocusState private var sampleFocused: Bool
    var body: some View {
        let keyboard = coordinator.keyboard
        @Bindable var prefs = keyboard.preferences
        Section {
            Picker("呼出方式", selection: $prefs.automatic) {
                Text("点输入框自动弹出").tag(true)
                Text("只手动呼出").tag(false)
            }.pickerStyle(.segmented)
            if prefs.padMiniAvailable {
                Toggle("Pad Mini 直触兼容（实验性）", isOn: $prefs.padMiniEnabled)
                    .disabled(!prefs.automatic)
                Text("开启后，轻环从内置 GT9966 触摸屏识别短点按，不记录触点。若与 OPDTouchControl 键盘重叠，请只保留一套自动弹出。")
                    .font(.callout).foregroundStyle(.secondary)
            }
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
            Toggle("横屏分体键盘", isOn: $prefs.split)
            if prefs.split {
                Text("宽屏停靠时按键分到两侧，左右拇指都能按空格。竖屏、窄屏和紧凑浮动时自动恢复整排。")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Toggle("字母键下滑输数字与符号", isOn: $prefs.keyFlicks)
            Toggle("允许密码框安全直输", isOn: $prefs.allowSecureInput)
            Toggle("兼容粘贴（临时使用剪贴板）", isOn: $prefs.paste)
            TextField("测试输入框", text: $sample, prompt: Text("点这里，试试 nihao"))
                .focused($sampleFocused)
            HStack {
                Button(prefs.visible ? "收起键盘" : "显示键盘") {
                    if !prefs.visible {
                        sampleFocused = true
                        Task { @MainActor in
                            await Task.yield()
                            keyboard.toggle()
                        }
                    } else {
                        keyboard.toggle()
                    }
                }
                Button("恢复键盘位置") { prefs.reset() }
                Spacer()
                Button("清除本机词频…") { confirmReset = true }
                    .confirmationDialog("清除轻环学到的拼音词频？", isPresented: $confirmReset) {
                        Button("清除", role: .destructive) { keyboard.resetLearning() }
                    }
            }
            if !prefs.notice.isEmpty { Text(prefs.notice).foregroundStyle(.secondary) }
        } footer: {
            Text("简体拼音可离线组词。安全直输模式会自动绕过拼音词库与剪贴板，仅发送虚拟按键。字母键向下轻滑可直接输入右上角数字或符号，点工具栏表情图标可展开分类符号与常用按键面板。")
        }
        Section {
            if prefs.coexist { Text("检测到 erhai-osk 与系统键盘同时启用，若发生重叠请按需关闭系统键盘。") }
            HStack {
                Button(prefs.systemKeyboardActive ? "关闭系统辅助功能键盘" : "打开系统辅助功能键盘") {
                    keyboard.toggleSystemKeyboard()
                }
                Button("打开系统设置…") { TouchKeyboardController.systemKeyboard() }
            }
        } footer: { Text("一键直接开关系统辅助功能键盘（无需跳转设置）。锁屏界面与系统级管理员授权弹窗可使用此按钮临时切出系统键盘。") }
    }
}
