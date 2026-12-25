import AppKit
import AVFoundation
import Speech
import SwiftUI

public enum SettingsSectionTab: String, CaseIterable, Identifiable, Sendable {
    case asr
    case llmAndActions = "llm_actions"
    case dictionary
    case touchAndSystem = "touch_system"
    case keyboard
    case permissions

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .asr: "听写"
        case .llmAndActions: "AI 与改稿"
        case .dictionary: "词典"
        case .touchAndSystem: "悬浮窗"
        case .keyboard: "键盘"
        case .permissions: "权限"
        }
    }

    public var icon: String {
        switch self {
        case .asr: "waveform"
        case .llmAndActions: "sparkles"
        case .dictionary: "character.book.closed"
        case .touchAndSystem: "macwindow"
        case .keyboard: "keyboard"
        case .permissions: "lock.shield"
        }
    }
}

@MainActor
public final class SettingsWindowController: NSWindowController {
    private let coordinator: AppCoordinator
    private let tabs = NSTabViewController()

    public init(coordinator: AppCoordinator) {
        self.coordinator = coordinator
        super.init(window: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    public override func loadWindow() {
        tabs.tabStyle = .toolbar
        tabs.transitionOptions = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? [] : [.crossfade, .allowUserInteraction]
        for section in SettingsSectionTab.allCases {
            let pane = SettingsPane(section: section, coordinator: coordinator) { [weak self] height in
                self?.fitPane(section, height: height)
            }
            let host = NSHostingController(rootView: pane)
            host.title = section.title
            host.sizingOptions = []
            let item = NSTabViewItem(viewController: host)
            item.identifier = section.id
            item.label = section.title
            item.image = NSImage(systemSymbolName: section.icon, accessibilityDescription: section.title)
            tabs.addTabViewItem(item)
        }
        let win = NSWindow(contentViewController: tabs)
        win.title = SettingsSectionTab.asr.title
        win.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        win.toolbarStyle = .preference
        win.toolbar?.displayMode = .iconAndLabel
        win.toolbar?.allowsUserCustomization = false
        win.contentMinSize = NSSize(width: 520, height: 252)
        win.setContentSize(NSSize(width: 590, height: 396))
        win.isReleasedWhenClosed = false
        win.center()
        win.setFrameAutosaveName("FlickHaloPreferences")
        self.window = win
    }

    // Keep the toolbar anchored while switching between short and long forms.
    private func fitPane(_ section: SettingsSectionTab, height: CGFloat) {
        guard let window, tabs.selectedTabViewItemIndex == SettingsSectionTab.allCases.firstIndex(of: section) else { return }
        let screen = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? window.frame
        let chrome = window.frame.height - window.contentLayoutRect.height
        let targetHeight = min(height + chrome, screen.height - 28)
        var frame = window.frame
        guard abs(frame.height - targetHeight) > 1 else { return }
        frame.origin.y = max(screen.minY + 12, frame.maxY - targetHeight)
        frame.size.height = targetHeight
        let animated = window.isVisible && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if animated {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.2
                window.animator().setFrame(frame, display: true)
            }
        } else {
            window.setFrame(frame, display: true)
        }
    }

    public func show(section: SettingsSectionTab? = nil) {
        if window == nil { loadWindow() }
        guard let window else { return }
        if let section, let index = SettingsSectionTab.allCases.firstIndex(of: section) {
            tabs.selectedTabViewItemIndex = index
        }
        if !window.isVisible, tabs.tabViewItems.indices.contains(tabs.selectedTabViewItemIndex),
           let host = tabs.tabViewItems[tabs.selectedTabViewItemIndex].viewController as? NSHostingController<SettingsPane> {
            fitPane(host.rootView.section, height: host.rootView.preferredHeight)
        }
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}

private struct SettingsPane: View {
    let section: SettingsSectionTab
    @Bindable var coordinator: AppCoordinator
    let fit: (CGFloat) -> Void

    var preferredHeight: CGFloat {
        let settings = coordinator.settings
        switch section {
        case .asr:
            let recording: CGFloat = settings.autoStopOnSilence ? 42 : 0
            switch settings.asrBackend {
            case .appleSpeech: return 396 + recording
            case .openAIRealtime: return 480 + recording
            case .openAIWhisper: return 522 + recording
            }
        case .llmAndActions: return 556
        case .dictionary: return 370
        case .touchAndSystem: return 684
        case .keyboard: return 558
        case .permissions: return 258
        }
    }

    var body: some View {
        Form {
            switch section {
            case .asr: DictationSettings(coordinator: coordinator)
            case .llmAndActions: AssistantSettings(settings: coordinator.settings)
            case .dictionary: DictionarySettings(settings: coordinator.settings)
            case .touchAndSystem: PanelSettings(coordinator: coordinator)
            case .keyboard: KeyboardSettings(coordinator: coordinator)
            case .permissions: PermissionSettings(coordinator: coordinator)
            }
        }
        .formStyle(.grouped)
        .onAppear { fit(preferredHeight) }
        .onChange(of: preferredHeight) { fit(preferredHeight) }
        .tint(.gray)
        .symbolRenderingMode(.monochrome)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct InputChoice: Identifiable, Hashable {
    let id: String
    let name: String

    static func connected() -> [Self] {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone, .external], mediaType: .audio, position: .unspecified)
            .devices.filter { $0.isConnected && $0.hasMediaType(.audio) }
            .map { InputChoice(id: $0.uniqueID, name: $0.localizedName) }
    }
}

private struct DictationSettings: View {
    @Bindable var coordinator: AppCoordinator
    @ViewState private var devices = InputChoice.connected()
    @ViewState private var localModel = false

    var body: some View {
        @Bindable var settings = coordinator.settings
        Section("输入") {
            Picker("麦克风", selection: $settings.microphoneID) {
                Text("跟随系统").tag("")
                Divider()
                ForEach(devices) { device in Text(device.name).tag(device.id) }
                if !settings.microphoneID.isEmpty && !devices.contains(where: { $0.id == settings.microphoneID }) {
                    Text("所选麦克风未连接").tag(settings.microphoneID)
                }
            }
            .disabled(coordinator.isSpeechBusy)
            .onReceive(NotificationCenter.default.publisher(for: AVCaptureDevice.wasConnectedNotification)) { _ in
                devices = InputChoice.connected()
            }
            .onReceive(NotificationCenter.default.publisher(for: AVCaptureDevice.wasDisconnectedNotification)) { _ in
                devices = InputChoice.connected()
            }
            .onAppear { devices = InputChoice.connected() }
            Picker("语言", selection: $settings.speechLocaleIdentifier) {
                ForEach(SpeechLanguage.choices) { language in Text(language.name).tag(language.id) }
            }
            .disabled(coordinator.isSpeechBusy)
        }

        Section {
            Picker("识别服务", selection: $settings.asrBackend) {
                ForEach(ASRBackend.allCases) { backend in Text(backend.title).tag(backend) }
            }
            .disabled(coordinator.isSpeechBusy)
            if settings.asrBackend == .appleSpeech {
                LabeledContent("识别模式", value: localModel ? "本机模型" : "系统听写")
            } else {
                cloudService
            }
        } header: {
            Text("语音识别")
        } footer: {
            if settings.asrBackend == .appleSpeech {
                Text(localModel ? "使用已安装的语言模型在这台 Mac 上转写，音频不会发到云端。" : "该语言的本机模型不可用。系统听写可能需要网络和语音识别权限。")
            } else {
                Text(settings.asrBackend.subtitle)
            }
        }
        .task(id: settings.speechLocaleIdentifier) {
            if #available(macOS 26.0, *) {
                let installed = await OnDeviceSpeechSession.installedLocale(for: settings.speechLocaleIdentifier) != nil
                if !Task.isCancelled { localModel = installed }
            }
        }

        Section("录音") {
            Toggle("停顿后自动结束", isOn: $settings.autoStopOnSilence)
            if settings.autoStopOnSilence {
                LabeledContent("停顿时长") {
                    Slider(value: $settings.silenceDurationSeconds, in: 1.0...4.5, step: 0.1)
                        .frame(width: 170)
                    Text("\(settings.silenceDurationSeconds, specifier: "%.1f") 秒")
                        .monospacedDigit().frame(width: 52, alignment: .trailing)
                }
            }
        }
    }

    @ViewBuilder private var cloudService: some View {
        @Bindable var settings = coordinator.settings
        let realtime = settings.asrBackend == .openAIRealtime
        if !realtime {
            Picker("服务商", selection: $settings.cloudASRPreset) {
                ForEach(CloudASRPreset.allCases) { item in Text(item.title).tag(item) }
            }
        }
        let service: CloudASRPreset = realtime ? .openAI : settings.cloudASRPreset
        switch service {
        case .openAI:
            ServiceFields(key: $settings.openAIAPIKey, url: $settings.openAIBaseURL, model: $settings.openAITranscribeModel,
                          suggestions: realtime ? ["gpt-4o-mini-transcribe", "gpt-4o-transcribe"] : service.suggestedModels)
        case .siliconFlow:
            ServiceFields(key: $settings.siliconFlowAPIKey, url: $settings.siliconFlowASRBaseURL,
                          model: $settings.siliconFlowASRModel, suggestions: service.suggestedModels)
        case .groq:
            ServiceFields(key: $settings.groqAPIKey, url: $settings.groqASRBaseURL,
                          model: $settings.groqASRModel, suggestions: service.suggestedModels)
        case .custom:
            ServiceFields(key: $settings.customASRAPIKey, url: $settings.customASRBaseURL, model: $settings.customASRModel)
        }
    }
}

private struct AssistantSettings: View {
    @Bindable var settings: AppSettings
    @ViewState private var label = ""
    @ViewState private var prompt = ""
    @ViewState private var testing = false
    @ViewState private var testResult = ""

    var body: some View {
        Section("模型服务") {
            Picker("服务商", selection: $settings.llmPreset) {
                ForEach(LLMProviderPreset.allCases) { item in Text(item.title).tag(item) }
            }
            .onChange(of: settings.llmPreset) { testResult = "" }
            switch settings.llmPreset {
            case .deepSeek:
                ServiceFields(key: $settings.deepSeekAPIKey, url: $settings.deepSeekBaseURL, model: $settings.deepSeekModel,
                              suggestions: ["deepseek-chat", "deepseek-reasoner"])
            case .openAI:
                ServiceFields(key: $settings.openAIAPIKey, url: $settings.openAIBaseURL, model: $settings.openAIModel,
                              suggestions: ["gpt-4o-mini", "gpt-4o", "gpt-4.1-mini"])
            case .custom:
                ServiceFields(key: $settings.customAPIKey, url: $settings.customBaseURL, model: $settings.customModel)
            }
            HStack {
                if testing { ProgressView().controlSize(.small) }
                Text(testResult).font(.callout).foregroundStyle(.secondary).lineLimit(2)
                Spacer()
                Button("测试连接", action: testConnection)
                    .disabled(testing || !settings.hasConfiguredLLMKey)
            }
        }

        Section {
            Toggle("听写结束后自动润色", isOn: $settings.autoPolishAfterDictation)
        } footer: {
            Text("开启后会将草稿发送到所选 AI 服务，用于去除口头语和修正标点。")
        }

        Section("自定义改稿") {
            ForEach(settings.customQuickActions) { action in
                LabeledContent {
                    SettingsIconButton("删除", symbol: "trash") {
                        settings.customQuickActions.removeAll { $0.id == action.id }
                    }
                } label: {
                    Text(action.label)
                    Text(action.prompt).lineLimit(2)
                }
            }
            PasteField("按钮名称", text: $label, hint: "周报")
            PasteField("修改要求", text: $prompt, hint: "将草稿整理成工作周报")
            HStack {
                Spacer()
                Button("添加到改稿栏") {
                    settings.customQuickActions.append(CustomQuickAction(label: label.trimmed, prompt: prompt.trimmed))
                    label = ""
                    prompt = ""
                }.disabled(label.trimmed.isEmpty || prompt.trimmed.isEmpty)
            }
        }
    }

    private func testConnection() {
        testing = true
        testResult = ""
        let preset = settings.llmPreset
        let client = OpenAICompatibleSSEClient(
            baseURL: settings.activeLLMBaseURL, apiKey: settings.activeLLMAPIKey,
            model: settings.activeLLMModel, timeoutSeconds: 18
        )
        Task {
            defer { testing = false }
            do {
                let ms = try await client.testConnection()
                if preset == settings.llmPreset { testResult = "连接成功，耗时 \(ms) 毫秒" }
            } catch {
                if preset == settings.llmPreset { testResult = error.localizedDescription }
            }
        }
    }
}

private struct DictionarySettings: View {
    @Bindable var settings: AppSettings
    @ViewState private var trigger = ""
    @ViewState private var replacement = ""

    var body: some View {
        Section {
            HStack(alignment: .top) {
                TextField("专有名词", text: $settings.customVocabulary, prompt: Text("添加人名或术语，用逗号分隔"), axis: .vertical)
                    .labelsHidden().lineLimit(2...5)
                PasteButtonField(text: $settings.customVocabulary, append: true)
            }
        } header: {
            Text("专有名词")
        } footer: {
            Text("普通话听写结束时，会参考这里的专名纠正同音字。英文名称可以包含空格。")
        }

        Section("自动替换") {
            ForEach($settings.replacementRules) { $rule in
                HStack(spacing: 12) {
                    Toggle("启用替换", isOn: $rule.isEnabled).labelsHidden().toggleStyle(.checkbox)
                    Text(rule.trigger).lineLimit(1)
                    Image(systemName: "arrow.right").foregroundStyle(.secondary)
                    Text(rule.replacement).lineLimit(1)
                    Spacer()
                    SettingsIconButton("删除", symbol: "minus.circle") { [id = rule.id] in
                        settings.replacementRules.removeAll { $0.id == id }
                    }
                }
            }
            HStack(spacing: 8) {
                TextField("识别词", text: $trigger, prompt: Text("识别词")).labelsHidden()
                PasteButtonField(text: $trigger)
                Image(systemName: "arrow.right").foregroundStyle(.secondary)
                TextField("替换为", text: $replacement, prompt: Text("替换为")).labelsHidden()
                PasteButtonField(text: $replacement)
                Button("添加") {
                    settings.replacementRules.insert(VoiceReplacementRule(trigger: trigger.trimmed, replacement: replacement.trimmed), at: 0)
                    trigger = ""
                    replacement = ""
                }.disabled(trigger.trimmed.isEmpty)
            }
            .textFieldStyle(.roundedBorder)
        }
    }
}

private struct PanelSettings: View {
    @ViewState private var editing: OrbEditorPage?
    @ViewState private var launchAtLogin = LaunchAtLogin.isEnabled
    @ViewState private var launchStatus = LaunchAtLogin.status
    @ViewState private var launchMessage: String?
    @Bindable var coordinator: AppCoordinator

    var body: some View {
        @Bindable var settings = coordinator.settings
        Section("外观") {
            Picker("控件大小", selection: $settings.touchScaleMode) {
                ForEach(TouchScaleMode.allCases) { option in Text(option.title).tag(option) }
            }
            .pickerStyle(.segmented)
            .onChange(of: settings.touchScaleMode) { coordinator.syncPanelSize() }
            LabeledContent("悬浮球不透明度") {
                Slider(value: $settings.idleOrbOpacity, in: 0.40...1.0, step: 0.05)
                    .frame(width: 170)
                Text(settings.idleOrbOpacity, format: .percent.precision(.fractionLength(0)))
                    .monospacedDigit().frame(width: 48, alignment: .trailing)
            }
            Toggle("在面板底部显示常用按键", isOn: $settings.showMiniTouchBarInPod)
                .onChange(of: settings.showMiniTouchBarInPod) { coordinator.syncPanelSize() }
        }

        Section {
            Picker("长按移动时间", selection: $settings.orbMoveDelay) {
                Text("0.35 秒").tag(0.35)
                Text("0.5 秒").tag(0.5)
                Text("0.7 秒").tag(0.7)
            }
            LabeledContent("双击悬浮球") {
                let pair = settings.orbWheel.doubleTap
                Text(pair.enabled ? pair.shortcut.title : "关闭")
                    .foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                Button("自定…") { editing = .doubleTap }
            }
            Toggle("启用外圈", isOn: $settings.orbWheel.outerEnabled)
            LabeledContent("轮盘大小与切换") {
                let sizing = settings.orbWheel.sizing
                let scale = settings.touchScaleMode.factor
                let inner = Int((sizing.innerRadius * scale).rounded())
                let outer = Int((sizing.outerRadius * scale).rounded())
                Text(settings.orbWheel.outerEnabled ? "\(inner) / \(outer) pt" : "\(inner) pt")
                    .monospacedDigit().foregroundStyle(.secondary)
                Button("调整…") { editing = .sizing }
            }
            Picker("越界取消距离", selection: $settings.orbWheel.cancelDistance) {
                ForEach(OrbCancelDistance.allCases) { distance in Text(distance.title).tag(distance) }
            }
            LabeledContent("滑动快捷指令") {
                Text("\(settings.orbWheel.activeSlots.count) 个位置").foregroundStyle(.secondary)
                Button("自定…") { editing = .shortcuts }
                    .sheet(item: $editing) { page in
                        OrbShortcutSettings(settings: settings, page: page)
                    }
            }
        } header: {
            Text("悬浮球手势")
        } footer: {
            Text("轻点听写，长按移动。沿指令方向滑动，松手执行。滑回球心或滑得太远可取消。")
        }

        Section("位置与行为") {
            Toggle("登录时自动启动", isOn: Binding(
                get: { launchAtLogin },
                set: { enable in
                    let result = LaunchAtLogin.setEnabled(enable)
                    launchAtLogin = result.enabled
                    launchStatus = LaunchAtLogin.status
                    launchMessage = result.message
                }
            ))
            if launchStatus == .requiresApproval || launchMessage != nil {
                HStack(spacing: 8) {
                    Text(launchMessage ?? "请在「系统设置 → 通用 → 登录项」中允许 FlickHalo。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Spacer()
                    if launchStatus == .requiresApproval {
                        Button("打开登录项设置…") { LaunchAtLogin.openSystemSettings() }
                    }
                }
            }
            Toggle("上屏后自动收起", isOn: $settings.collapseAfterInject)
            LabeledContent("悬浮窗位置") {
                if NSScreen.screens.count > 1 {
                    Button("移至另一台显示器", action: coordinator.movePanelToNextScreen)
                }
                Button("重置位置", action: coordinator.resetPanelToDefaultPosition)
            }
        }
        .onAppear {
            launchStatus = LaunchAtLogin.status
            launchAtLogin = launchStatus != .disabled
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            launchStatus = LaunchAtLogin.status
            launchAtLogin = launchStatus != .disabled
        }
    }
}

private struct PermissionSettings: View {
    @Bindable var coordinator: AppCoordinator
    @ViewState private var mic = AVCaptureDevice.authorizationStatus(for: .audio)
    @ViewState private var speech = SFSpeechRecognizer.authorizationStatus()

    var body: some View {
        Section {
            permission("麦克风", "录制听写内容和语音指令", icon: "mic", allowed: mic == .authorized,
                       canRequest: mic == .notDetermined) {
                if mic == .notDetermined {
                    Task {
                        _ = await AudioCaptureEngine.requestMicrophonePermission()
                        refresh()
                    }
                } else {
                    open("Microphone")
                }
            }
            permission("语音识别", "系统听写和云端转写的实时预览", icon: "waveform", allowed: speech == .authorized,
                       canRequest: speech == .notDetermined) {
                if speech == .notDetermined {
                    Task {
                        _ = await AppleSpeechStreamSession.requestAuthorization()
                        refresh()
                    }
                } else {
                    open("SpeechRecognition")
                }
            }
            permission("辅助功能", "向其他应用输入文字、发送按键和控制窗口", icon: "accessibility",
                       allowed: coordinator.focusMonitor.isAccessibilityTrusted) {
                coordinator.focusMonitor.promptAccessibilityPermission()
                coordinator.focusMonitor.openSystemAccessibilitySettings()
            }
        } header: {
            Text("隐私与安全性")
        } footer: {
            Text("本机模型只需要麦克风权限。未开启辅助功能时，仍可复制听写文字。")
        }
        .onAppear(perform: refresh)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in refresh() }
    }

    private func permission(_ title: String, _ description: String, icon: String,
                            allowed: Bool, canRequest: Bool = false, action: @escaping () -> Void) -> some View {
        LabeledContent {
            if allowed {
                Label("已允许", systemImage: "checkmark").foregroundStyle(.secondary)
            } else {
                Button(canRequest ? "请求权限" : "打开系统设置…", action: action)
            }
        } label: {
            Label {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                    Text(description).font(.callout).foregroundStyle(.secondary)
                }
            } icon: {
                Image(systemName: icon).font(.title3).frame(width: 22)
            }
        }
    }

    private func refresh() {
        mic = AVCaptureDevice.authorizationStatus(for: .audio)
        speech = SFSpeechRecognizer.authorizationStatus()
        coordinator.focusMonitor.refreshAccessibilityTrust()
    }

    private func open(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_\(pane)") {
            NSWorkspace.shared.open(url)
        }
    }
}

private struct ServiceFields: View {
    @Binding var key: String
    @Binding var url: String
    @Binding var model: String
    var suggestions: [String] = []
    @ViewState private var reveal = false

    var body: some View {
        LabeledContent("API 密钥") {
            HStack(spacing: 7) {
                if reveal {
                    TextField("密钥", text: $key, prompt: Text("输入或粘贴密钥"))
                } else {
                    SecureField("密钥", text: $key, prompt: Text("输入或粘贴密钥"))
                }
                SettingsIconButton(reveal ? "隐藏密钥" : "显示密钥", symbol: reveal ? "eye.slash" : "eye") {
                    reveal.toggle()
                }
                if !key.isEmpty {
                    SettingsIconButton("清除密钥", symbol: "xmark.circle") { key = "" }
                }
                PasteButtonField(text: $key)
            }
            .labelsHidden().textFieldStyle(.roundedBorder)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: 345)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in reveal = false }
        .onDisappear { reveal = false }
        PasteField("服务地址", text: $url, hint: "Base URL")
        LabeledContent("模型") {
            HStack(spacing: 7) {
                TextField("模型名称", text: $model).labelsHidden().textFieldStyle(.roundedBorder)
                if !suggestions.isEmpty {
                    Menu("常用模型") {
                        ForEach(suggestions, id: \.self) { name in
                            Button(name) { model = name }
                        }
                    }
                    .fixedSize()
                }
                PasteButtonField(text: $model)
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: 345)
        }
    }
}

private struct PasteField: View {
    let title: String
    @Binding var text: String
    let hint: String

    init(_ title: String, text: Binding<String>, hint: String) {
        self.title = title
        self._text = text
        self.hint = hint
    }

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 7) {
                TextField(title, text: $text, prompt: Text(hint)).labelsHidden().textFieldStyle(.roundedBorder)
                PasteButtonField(text: $text)
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: 345)
        }
    }
}

private struct PasteButtonField: View {
    @Binding var text: String
    var append = false

    var body: some View {
        SettingsIconButton(append ? "粘贴追加" : "粘贴", symbol: "doc.on.clipboard") {
            guard let clip = NSPasteboard.general.string(forType: .string)?.trimmed, !clip.isEmpty else { return }
            text = append && !text.isEmpty ? text + ", " + clip : clip
        }
    }
}

private struct SettingsIconButton: View {
    let title: String
    let symbol: String
    let action: () -> Void

    init(_ title: String, symbol: String, action: @escaping () -> Void) {
        self.title = title
        self.symbol = symbol
        self.action = action
    }

    var body: some View {
        Button(title, systemImage: symbol, action: action)
            .buttonStyle(.borderless)
            .labelStyle(.iconOnly)
            .foregroundStyle(.secondary)
            .help(title)
    }
}

private extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
