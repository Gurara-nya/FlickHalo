import AppKit
import SwiftUI

struct VoiceStagingView: View {
    @Bindable var coordinator: AppCoordinator
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var editing: Bool
    private var scale: CGFloat { coordinator.settings.touchScaleMode.factor }
    private var busy: Bool { coordinator.isSpeechBusy || coordinator.isLLMStreaming || coordinator.isInjecting }
    private var hasTools: Bool { coordinator.showsDraftTools }
    private var clauses: Bool { coordinator.draftInteractionMode == .clauseCapsules }

    var body: some View {
        VStack(spacing: 10 * scale) {
            VStack(spacing: 6) {
                statusBar
                draftContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                if !coordinator.isSpeechBusy {
                    draftToolbar
                        .disabled(busy)
                        .transition(.opacity)
                }
            }
            .padding(.horizontal, 12 * scale)
            .padding(.vertical, 9 * scale)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .modifier(SoftSurface(radius: 19))

            if hasTools && !clauses && !coordinator.isSpeechBusy && coordinator.draftInteractionMode != .manualTextEdit {
                editActions.disabled(busy)
            }

            if clauses, let index = coordinator.selectedClauseIndex {
                clauseRow(index)
            } else {
                voiceActions
            }

            if hasTools && !coordinator.isSpeechBusy {
                confirmRow
                    .disabled(busy || coordinator.draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : FlickHaloMotion.selection, value: hasTools)
        .animation(reduceMotion ? nil : FlickHaloMotion.fade, value: coordinator.isSpeechBusy)
        .animation(reduceMotion ? nil : FlickHaloMotion.fade, value: coordinator.draftInteractionMode)
    }

    @ViewBuilder
    private var statusBar: some View {
        if coordinator.isSpeechBusy {
            SpeechStatus(coordinator: coordinator)
        } else if coordinator.isLLMStreaming {
            StreamingStatus(coordinator: coordinator)
        } else {
            HStack(spacing: 6) {
                ScreenDragHandle(onMoveDelta: coordinator.movePanelByScreenDelta, onDragEnd: coordinator.finishPanelDrag) {
                    HStack(spacing: 6) {
                        if let target = coordinator.focusMonitor.targetApp {
                            if let icon = target.icon {
                                Image(nsImage: icon).resizable().grayscale(1).frame(width: 17, height: 17)
                            }
                            Text(target.name).lineLimit(1)
                        } else {
                            Image(systemName: "macwindow")
                            Text("请先选中输入框")
                        }
                    }
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.secondaryInk)
                    .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .help("目标应用 · 拖移悬浮窗")
                if !coordinator.focusMonitor.isAccessibilityTrusted {
                    Button("允许上屏") { requestAccess() }
                        .buttonStyle(TouchStyle())
                        .help("在辅助功能中允许 FlickHalo 输入文字")
                    Divider().frame(height: 12).padding(.horizontal, 4)
                }
                LanguageMenu(settings: coordinator.settings)
            }
            .padding(.horizontal, 3)
        }
    }

    @ViewBuilder
    private var draftContent: some View {
        if coordinator.speechPurpose.isInstructionLike {
            instruction
        } else if coordinator.isSpeechBusy && coordinator.draftText.isEmpty {
            VStack(spacing: 15) {
                if coordinator.speechPhase == .recording && coordinator.hasAudioInput && !coordinator.reconnectingInput {
                    WaveformView(levels: coordinator.waveformLevels)
                    Text("正在聆听…").font(.system(size: 17, weight: .medium))
                } else {
                    ProgressView().controlSize(.small)
                }
            }
        } else if coordinator.draftInteractionMode == .manualTextEdit {
            TextEditor(text: $coordinator.draftText)
                .font(.system(size: 15 * scale))
                .scrollContentBackground(.hidden)
                .focused($editing)
                .onAppear { editing = true }
        } else if coordinator.draftText.isEmpty {
            VStack(spacing: 17 * scale) {
                WaveformView(height: 47 * scale)
                VStack(spacing: 7) {
                    Text("准备听写")
                        .font(.system(size: 19 * scale, weight: .semibold))
                    Text("轻点开始，或按住说话、松开结束")
                        .font(.system(size: 12.5 * scale))
                        .foregroundStyle(Color.secondaryInk)
                }
            }
            .transition(.opacity)
        } else if clauses && !coordinator.isSpeechBusy {
            clauseList
        } else {
            ScrollViewReader { reader in
                ScrollView {
                    Text(coordinator.draftText)
                        .font(.system(size: 15 * scale))
                        .lineSpacing(5 * scale)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 3)
                    Color.clear.frame(height: 1).id("end")
                }
                .onChange(of: coordinator.draftText) {
                    if coordinator.isSpeechBusy || coordinator.isLLMStreaming { reader.scrollTo("end", anchor: .bottom) }
                }
            }
        }
    }

    private var instruction: some View {
        VStack(spacing: 15) {
            WaveformView(levels: coordinator.waveformLevels, height: 34)
            Text(coordinator.activeUtterancePreview.isEmpty ? coordinator.speechPurpose.statusTitle : coordinator.activeUtterancePreview)
                .font(.system(size: 16 * scale, weight: .medium))
                .multilineTextAlignment(.center)
                .lineLimit(4)
        }
    }

    @ViewBuilder
    private var draftToolbar: some View {
        if coordinator.draftInteractionMode == .manualTextEdit {
            HStack {
                Text("\(coordinator.draftText.count) 字")
                    .font(.callout).foregroundStyle(Color.secondaryInk)
                Spacer()
                ActionPill(title: "完成编辑", symbol: "checkmark") {
                    editing = false
                    coordinator.setDraftInteractionMode(.streamPreview)
                }
            }
        } else if coordinator.draftText.isEmpty {
            HStack(spacing: 2) {
                ActionPill(title: "选取文字", symbol: "text.viewfinder", tone: .plain, action: coordinator.grabSelectedTextFromActiveApp)
                Divider().frame(height: 12)
                ActionPill(title: "粘贴", symbol: "doc.on.clipboard", tone: .plain, action: coordinator.loadClipboardIntoDraft)
                Divider().frame(height: 12)
                ActionPill(title: "手动输入", symbol: "square.and.pencil", tone: .plain) {
                    coordinator.setDraftInteractionMode(.manualTextEdit)
                }
            }
            .foregroundStyle(Color.secondaryInk)
        } else {
            HStack(spacing: 1) {
                Picker("草稿", selection: Binding(get: { coordinator.draftInteractionMode },
                                              set: coordinator.setDraftInteractionMode)) {
                    ForEach(DraftInteractionMode.allCases) { mode in Text(mode.title).tag(mode) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.regular)
                .fixedSize()
                Spacer(minLength: 2)
                ToolButton(symbol: "arrow.uturn.backward", title: "撤销", action: coordinator.undoDraft)
                    .disabled(!coordinator.history.canUndo)
                ToolButton(symbol: "arrow.uturn.forward", title: "重做", action: coordinator.redoDraft)
                    .disabled(!coordinator.history.canRedo)
                ToolButton(symbol: "doc.on.doc", title: "复制", action: coordinator.copyDraftToClipboard)
                Menu {
                    Button("载入选中文字", systemImage: "text.viewfinder", action: coordinator.grabSelectedTextFromActiveApp)
                    Button("粘贴为草稿", systemImage: "doc.on.clipboard", action: coordinator.loadClipboardIntoDraft)
                    Divider()
                    Button("清空草稿", systemImage: "trash", action: coordinator.clearDraft)
                } label: {
                    Image(systemName: "ellipsis.circle").frame(width: 30, height: 30)
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .help("更多草稿操作")
            }
        }
    }

    private var editActions: some View {
        let custom = coordinator.settings.customQuickActions
        let presets = coordinator.orderedQuickPresets
        let visibleCustom = min(2, custom.count)
        let visiblePresets = 4 - visibleCustom
        return HStack(spacing: 5) {
            Image(systemName: "wand.and.stars")
                .font(.system(size: 14))
                .foregroundStyle(Color.secondaryInk)
                .padding(.horizontal, 4)
            ForEach(custom.prefix(visibleCustom)) { action in
                ActionPill(title: action.label, height: 28 * scale, wide: true) { coordinator.applyCustomQuickAction(action) }
                    .help(action.label)
            }
            ForEach(presets.prefix(visiblePresets)) { preset in
                ActionPill(title: preset.label, height: 28 * scale, wide: true) { coordinator.applyQuickPreset(preset) }
                    .help(preset.label)
            }
            Menu {
                ForEach(custom.dropFirst(visibleCustom)) { action in
                    Button(action.label) { coordinator.applyCustomQuickAction(action) }
                }
                ForEach(presets.dropFirst(visiblePresets)) { preset in
                    Button(preset.label) { coordinator.applyQuickPreset(preset) }
                }
            } label: {
                Image(systemName: "ellipsis").frame(width: 28, height: 28)
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .help("更多改稿方式")
        }
    }

    private var voiceActions: some View {
        let h = (hasTools ? 36.0 : 46.0) * scale
        return HStack(spacing: 7) {
            VoiceButton(coordinator: coordinator, purpose: .dictateNew, title: hasTools ? "重录" : "开始听写",
                        symbol: "mic.fill", prominent: !hasTools, height: h)
            if hasTools {
                VoiceButton(coordinator: coordinator, purpose: .dictateAppend, title: "补充", symbol: "plus", height: h)
                VoiceButton(coordinator: coordinator, purpose: .voiceEdit, title: "改稿", symbol: "wand.and.stars", height: h)
            }
            VoiceButton(coordinator: coordinator, purpose: .voiceMacCommand, title: hasTools ? "控制" : "控制 Mac",
                        symbol: "command", height: h)
                .frame(width: hasTools ? nil : 128 * scale)
        }
    }

    private var confirmRow: some View {
        let h = 41 * scale
        return HStack(spacing: 8) {
            if coordinator.focusMonitor.isAccessibilityTrusted {
                ActionPill(title: coordinator.isInjecting ? "正在输入…" : "确认上屏", symbol: "arrow.up.to.line",
                           tone: .primary, height: h, wide: true) { coordinator.confirmAndInject(appendReturn: false) }
                ActionPill(title: "上屏并回车", symbol: "return", height: h, wide: true) {
                    coordinator.confirmAndInject(appendReturn: true)
                }
            } else {
                ActionPill(title: "复制文字", symbol: "doc.on.doc", tone: .primary, height: h, wide: true,
                           action: coordinator.copyDraftToClipboard)
                ActionPill(title: "开启自动上屏", symbol: "lock.open", height: h, wide: true, action: requestAccess)
            }
        }
    }

    private func requestAccess() {
        coordinator.focusMonitor.promptAccessibilityPermission()
        coordinator.focusMonitor.openSystemAccessibilitySettings()
    }

    private var clauseList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 3) {
                    ForEach(coordinator.draftClauses) { clause in
                        let selected = coordinator.selectedClauseIndex == clause.index
                        Button {
                            coordinator.selectedClauseIndex = clause.index
                        } label: {
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                Text("\(clause.index + 1)").monospacedDigit().foregroundStyle(Color.secondaryInk)
                                Text(clause.text.trimmingCharacters(in: .whitespacesAndNewlines)).font(.system(size: 14 * scale))
                                    .lineLimit(nil).multilineTextAlignment(.leading)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .padding(9)
                            .background(.primary.opacity(selected ? 0.11 : 0), in: RoundedRectangle(cornerRadius: 11))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .id(clause.index)
                    }
                }
            }
            .onChange(of: coordinator.selectedClauseIndex) { _, index in
                if let index { proxy.scrollTo(index) }
            }
        }
    }

    private func clauseRow(_ index: Int) -> some View {
        HStack(spacing: 4) {
            VoiceButton(coordinator: coordinator, purpose: .dictateReplaceClause(index: index), title: "重说这句", symbol: "mic", height: 36 * scale)
            VoiceButton(coordinator: coordinator, purpose: .voiceEditClause(index: index), title: "改这句", symbol: "wand.and.stars", height: 36 * scale)
            Group {
                ToolButton(symbol: "arrow.up", title: "前移") { coordinator.moveSelectedClause(offset: -1) }
                    .disabled(index == 0)
                ToolButton(symbol: "arrow.down", title: "后移") { coordinator.moveSelectedClause(offset: 1) }
                    .disabled(index >= coordinator.draftClauses.count - 1)
                ToolButton(symbol: "trash", title: "删除本句", action: coordinator.deleteSelectedClause)
            }
            .disabled(busy)
        }
    }
}

struct SpeechStatus: View {
    let coordinator: AppCoordinator

    var body: some View {
        HStack(spacing: 9) {
            switch coordinator.speechPhase {
            case .preparing: Text("正在准备麦克风…")
            case .finishing: Text("正在完成转写…")
            case .recording where coordinator.reconnectingInput:
                Text("正在重新连接麦克风…")
            case .recording where !coordinator.hasAudioInput:
                Text("正在连接麦克风…")
            case .recording:
                Image(systemName: "mic.fill")
                Text(coordinator.speechPurpose.statusTitle).lineLimit(1)
                Text(coordinator.formattedRecordingDuration)
                    .monospacedDigit().contentTransition(.numericText())
                    .foregroundStyle(Color.secondaryInk)
                if !coordinator.draftText.isEmpty && !coordinator.speechPurpose.isInstructionLike {
                    WaveformView(levels: coordinator.waveformLevels, height: 22)
                }
            case .idle: EmptyView()
            }
            Spacer(minLength: 0)
            ActionPill(title: "取消", height: 28, action: coordinator.cancelRecording)
        }
        .font(.system(size: 13, weight: .medium))
    }
}

struct StreamingStatus: View {
    let coordinator: AppCoordinator

    var body: some View {
        HStack {
            ProgressView().controlSize(.small)
            Text(coordinator.llmTaskDescription).lineLimit(1)
            Spacer()
            ActionPill(title: "停止", height: 28, action: coordinator.cancelActiveLLMStream)
        }
    }
}
