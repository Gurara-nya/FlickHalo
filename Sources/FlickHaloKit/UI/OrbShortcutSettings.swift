import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum OrbEditorPage: String, CaseIterable, Identifiable {
    case shortcuts = "轮盘指令"
    case sizing = "大小与切换"
    case doubleTap = "双击悬浮球"
    var id: Self { self }
}

/// Edits are staged until Done, including app drops and ring resets.
struct OrbShortcutSettings: View {
    private enum Kind: String, CaseIterable { case command = "指令", app = "应用", hotkey = "按键" }

    let settings: AppSettings
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var draft: OrbWheelConfiguration
    @ViewState private var page: OrbEditorPage
    @ViewState private var selected = 0
    @ViewState private var kind: Kind = .command
    @ViewState private var chooseApp = false
    @ViewState private var showError = false
    @ViewState private var apps: [OrbApplication] = []
    @ViewState private var chord = OrbHotkey()

    init(settings: AppSettings, page: OrbEditorPage = .shortcuts) {
        self.settings = settings
        self._page = ViewState(wrappedValue: page)
        self._draft = ViewState(wrappedValue: settings.orbWheel)
    }

    private let directions = ["上", "右上", "右", "右下", "下", "左下", "左", "左上"]
    private var ring: OrbRing { .containing(selected) }
    private var selectedAction: OrbShortcut {
        page == .doubleTap ? draft.doubleTap.shortcut : draft.shortcuts[selected]
    }

    private func assign(_ action: OrbShortcut) {
        if page == .doubleTap { draft.doubleTap.shortcut = action }
        else { draft.assign(action, at: selected) }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Picker("轮盘设置", selection: $page) {
                    ForEach(OrbEditorPage.allCases) { item in Text(item.rawValue).tag(item) }
                }
                .labelsHidden().pickerStyle(.segmented).controlSize(.large)
                Spacer()
                if page == .doubleTap {
                    Toggle("启用双击", isOn: $draft.doubleTap.enabled).toggleStyle(.switch)
                } else {
                    Toggle("启用外圈", isOn: $draft.outerEnabled)
                        .toggleStyle(.switch)
                        .onChange(of: draft.outerEnabled) {
                            if !draft.outerEnabled { selected %= 8 }
                        }
                }
            }
            .padding(.horizontal, 22).padding(.top, 18).padding(.bottom, 12)

            HStack(spacing: 16) {
                Group {
                    switch page {
                    case .shortcuts:
                        VStack(spacing: 8) {
                            preview
                            Text("可将应用直接拖到轮盘上。")
                                .font(.callout).foregroundStyle(.secondary)
                        }
                    case .sizing:
                        OrbSizingPreview(configuration: draft, scale: settings.touchScaleMode.factor)
                    case .doubleTap:
                        OrbDoubleTapPreview(doubleTap: $draft.doubleTap)
                    }
                }
                .frame(width: 362)
                Divider()
                Group {
                    if page == .sizing {
                        OrbSizingControls(wheel: $draft, scale: settings.touchScaleMode.factor)
                    } else {
                        actionInspector
                            .disabled(page == .doubleTap && !draft.doubleTap.enabled)
                    }
                }
                .frame(width: 252)
                .padding(.vertical, 6)
            }
            .frame(height: 398)
            .padding(.horizontal, 20).padding(.bottom, 16)

            Divider()
            HStack {
                switch page {
                case .shortcuts:
                    Button("恢复\(ring.title)默认") {
                        draft.restore(ring)
                        syncInspector()
                    }
                    .disabled(ring.slots.allSatisfy { draft.shortcuts[$0] == OrbWheelConfiguration().shortcuts[$0] })
                case .sizing:
                    Button("恢复默认尺寸") { draft.sizing = OrbWheelSizing() }
                        .disabled(draft.sizing == OrbWheelSizing())
                case .doubleTap:
                    Button("恢复默认双击") {
                        draft.doubleTap = OrbDoubleTap()
                        syncInspector()
                    }
                    .disabled(draft.doubleTap == OrbDoubleTap())
                }
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("完成") {
                    settings.orbWheel = draft
                    dismiss()
                }.keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 22).padding(.vertical, 15)
        }
        .fixedSize(horizontal: true, vertical: false)
        .symbolRenderingMode(.monochrome)
        .onAppear { syncInspector() }
        .onChange(of: selected) { syncInspector() }
        .onChange(of: page) { syncInspector() }
        .onChange(of: kind) { if kind == .app { refreshApps() } }
        .fileImporter(isPresented: $chooseApp, allowedContentTypes: [.applicationBundle]) { result in
            if case .success(let url) = result { assignApplication(url, at: selected) }
        }
        .fileDialogDefaultDirectory(URL(fileURLWithPath: "/Applications", isDirectory: true))
        .alert("无法使用此应用", isPresented: $showError) {
            Button("好") {}
        } message: {
            Text("请选择这台 Mac 上可打开的 .app 应用。")
        }
    }

    private var actionInspector: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                Text(page == .doubleTap ? "双击动作" : "\(ring.title) · \(directions[selected % 8])")
                    .font(.headline)
                Spacer()
                Text(selectedAction.title)
                    .foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle)
            }
            Picker("操作类型", selection: $kind) {
                ForEach(Kind.allCases, id: \.self) { value in Text(value.rawValue).tag(value) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.large)
            Group {
                switch kind {
                case .command: commands
                case .app: applications
                case .hotkey: keyboardShortcut
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private var preview: some View {
        ZStack {
            ForEach(OrbRing.allCases) { row in
                if draft.outerEnabled || row == .inner {
                    let size = draft.sizing
                    let factor = min(1.12, 178 / size.extent(outerEnabled: draft.outerEnabled))
                    let radius = (row == .inner ? size.innerRadius : size.outerRadius) * factor
                    let diameter = (row == .inner ? size.innerButton : size.outerButton) * factor
                    Circle().stroke(.primary.opacity(0.05), lineWidth: diameter * 1.14)
                        .frame(width: radius * 2, height: radius * 2)
                    ForEach(row.slots, id: \.self) { slot in
                        let action = draft.shortcuts[slot]
                        let angle = CGFloat(slot % 8) * .pi / 4
                        let active = selected == slot
                        Button {
                            selected = slot
                            syncInspector()
                        } label: {
                            OrbShortcutLabel(shortcut: action, diameter: min(58, max(36, diameter)),
                                             labelWidth: min(70, radius * 0.72))
                                .foregroundStyle(active ? Color(nsColor: .windowBackgroundColor) : .primary)
                                .background(Color.primary.opacity(active ? 1 : 0), in: Circle())
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .help(action.title)
                        .accessibilityLabel("\(row.title)\(directions[slot % 8])，\(action.title)")
                        .accessibilityAddTraits(active ? .isSelected : [])
                        .dropDestination(for: URL.self) { urls, _ in
                            guard let url = urls.first else { return false }
                            return assignApplication(url, at: slot)
                        }
                        .offset(x: sin(angle) * radius, y: -cos(angle) * radius)
                    }
                }
            }
            Image(systemName: "waveform")
                .font(.system(size: 20, weight: .medium))
                .frame(width: 42, height: 42)
                .modifier(FloatingGlass(radius: 21))
                .accessibilityHidden(true)
        }
        .frame(width: 362, height: 362)
        .animation(reduceMotion ? nil : FlickHaloMotion.press, value: selected)
        .animation(reduceMotion ? nil : FlickHaloMotion.selection, value: draft.outerEnabled)
    }

    private var commands: some View {
        VStack(alignment: .leading, spacing: 8) {
            ScrollView {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 7) {
                    ForEach(OrbCommand.allCases) { command in
                        let current = selectedAction == .command(command)
                        Button {
                            assign(.command(command))
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: command.symbol).frame(width: 17)
                                Text(command.title)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.85)
                                Spacer(minLength: 0)
                                if current { Image(systemName: "checkmark").font(.caption.bold()) }
                            }
                            .frame(height: 24)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.bordered)
                    }
                }
                .padding(.trailing, 4)
            }
            Text(page == .doubleTap ? "双击动作与轮盘位置相互独立。" : "同圈已有的指令会互换位置。")
                .font(.callout).foregroundStyle(.secondary)
        }
    }

    private var applications: some View {
        VStack(alignment: .leading, spacing: 9) {
            Button { chooseApp = true } label: {
                Label("从 Mac 选择应用…", systemImage: "folder")
                    .frame(maxWidth: .infinity)
            }
            .controlSize(.large)
            if case .application(let app) = selectedAction {
                HStack {
                    Text("名称")
                    TextField("显示名称", text: Binding(
                        get: { app.name },
                        set: { newValue in
                            assign(.application(OrbApplication(bundleID: app.bundleID, path: app.path,
                                                               name: String(newValue.prefix(32)))))
                        }
                    )).labelsHidden().textFieldStyle(.roundedBorder)
                }
                if app.resolvedURL == nil {
                    Text("未找到此应用，请重新选择。").font(.callout).foregroundStyle(.secondary)
                }
            }
            Text("正在运行").font(.headline).padding(.top, 3)
            ScrollView {
                LazyVStack(spacing: 4) {
                    ForEach(apps, id: \.path) { app in
                        Button { assign(.application(app)) } label: {
                            HStack(spacing: 9) {
                                if let icon = app.icon {
                                    Image(nsImage: icon).resizable().grayscale(1).frame(width: 26, height: 26)
                                }
                                Text(app.name).lineLimit(1).truncationMode(.middle)
                                Spacer()
                                if case .application(let selectedApp) = selectedAction, app.bundleID == selectedApp.bundleID {
                                    Image(systemName: "checkmark")
                                }
                            }
                            .frame(height: 32).padding(.horizontal, 6)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private var keyboardShortcut: some View {
        VStack(alignment: .leading, spacing: 11) {
            Text("按键 / 组合键").font(.headline)
            HStack(spacing: 6) {
                Toggle("⌃", isOn: $chord.control).help("Control")
                Toggle("⌥", isOn: $chord.option).help("Option")
                Toggle("⇧", isOn: $chord.shift).help("Shift")
                Toggle("⌘", isOn: $chord.command).help("Command")
            }
            .toggleStyle(.button).controlSize(.large)
            Picker("按键", selection: $chord.key) {
                ForEach(OrbHotkey.keys, id: \.self) { key in Text(OrbHotkey.pickerLabel(for: key)).tag(key) }
            }
            TextField("名称", text: $chord.name, prompt: Text("可选，例如「回车」「保存」"))
                .textFieldStyle(.roundedBorder)
            Text(chord.display)
                .font(.system(size: 25, weight: .medium, design: .rounded))
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))
            Button("使用此按键") {
                chord.name = String(chord.name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(32))
                assign(.hotkey(chord))
            }
            .disabled(!chord.valid || selectedAction == .hotkey(chord))
            Text("回车、Tab、方向键等特殊键可不选修饰键单独触发。")
                .font(.callout).foregroundStyle(.secondary).lineLimit(2).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func syncInspector() {
        switch selectedAction {
        case .application: kind = .app
        case .command: kind = .command
        case .hotkey(let assigned): chord = assigned; kind = .hotkey
        }
    }

    private func refreshApps() {
        var seen = Set<URL>()
        apps = NSWorkspace.shared.runningApplications.compactMap { running in
            guard running.activationPolicy == .regular, !running.isTerminated,
                  let url = running.bundleURL, seen.insert(url).inserted else { return nil }
            return OrbApplication(url: url)
        }
    }

    @discardableResult
    private func assignApplication(_ url: URL, at slot: Int) -> Bool {
        guard let app = OrbApplication(url: url) else { showError = true; return false }
        if page == .doubleTap {
            draft.doubleTap.shortcut = .application(app)
        } else {
            selected = slot
            draft.assign(.application(app), at: slot)
        }
        kind = .app
        return true
    }
}
