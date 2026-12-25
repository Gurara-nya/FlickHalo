import AppKit
import Carbon.HIToolbox
import Foundation
import Observation
import SwiftUI

public struct ToastMessage: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case info
        case success
        case warning
        case error
    }

    public let id = UUID()
    public let kind: Kind
    public let text: String

    public init(kind: Kind, text: String) {
        self.kind = kind
        self.text = text
    }
}

@Observable
@MainActor
public final class AppCoordinator {
    public var settings: AppSettings
    public var focusMonitor: FocusContextMonitor

    // MARK: - UI & Session State
    public var visualState: CapsuleVisualState = .idleOrb
    public var selectedTab: PodTab = .voice
    public var draftInteractionMode: DraftInteractionMode = .streamPreview
    public var selectedClauseIndex: Int?
    public var keystripCategory: KeystripCategory = .editing

    public enum SpeechPhase: Sendable {
        case idle, preparing, recording, finishing
    }
    public private(set) var speechPhase: SpeechPhase = .idle {
        didSet {
            if (oldValue == .recording) != (speechPhase == .recording) {
                onRecordingStateChanged?(speechPhase == .recording)
            }
        }
    }
    public private(set) var speechPurpose: RecordingPurpose = .idle
    public var recordingPurpose: RecordingPurpose { speechPhase == .recording ? speechPurpose : .idle }
    public var isSpeechBusy: Bool { speechPhase != .idle }
    public var isFinalizingSpeech: Bool { speechPhase == .finishing }
    public private(set) var isInjecting = false
    public private(set) var hasAudioInput = false
    public private(set) var reconnectingInput = false
    public var recordingElapsedSeconds: Int = 0

    public var draftText: String = ""
    public var activeUtterancePreview: String = ""
    var showsDraftTools: Bool { !(isSpeechBusy ? originalDraft : draftText).isEmpty || draftInteractionMode == .manualTextEdit }
    private var originalDraft = ""
    private var rawPreview = ""
    private var dictationTerms: [String] = []

    public var history = DraftHistoryStack()
    public var recentInjectedHistory: [DraftSnapshot] = []

    // MARK: - Ask AI Floating Assistant State
    public var askAIContextText: String = ""
    public var askAIExchanges: [AIExchangeItem] = []

    // MARK: - Delayed Touch Right-Click Countdown State
    public var pendingRightClickCountdown: Int = 0

    public var isLLMStreaming: Bool = false
    public var llmTaskDescription: String = ""
    public var waveformLevels: [CGFloat] = Array(repeating: 0.08, count: 24)
    public var toast: ToastMessage?

    // MARK: - Internal Engines
    private let audioEngine: AudioCaptureEngine
    private let makeSpeechSession: SpeechSessionFactory
    private var speechID: UUID?
    private var startingTask: Task<SpeechStreamSession, Error>?
    private var finishingTask: Task<String, Error>?
    private var activeSpeechSession: SpeechStreamSession?
    private var activeLLMTask: Task<Void, Never>?
    private var recordingTimerTask: Task<Void, Never>?
    private var rightClickTask: Task<Void, Never>?
    private var toastDismissTask: Task<Void, Never>?

    @ObservationIgnored public private(set) lazy var keyboard = TouchKeyboardController(owner: self)
    @ObservationIgnored private var keyboardBounds: CGRect?
    @ObservationIgnored private var originalPodCenter: CGPoint?
    @ObservationIgnored private var orbToastPanel: NonActivatingPanel?
    private weak var panel: NonActivatingPanel?
    public var onOpenSettingsRequested: (() -> Void)?
    public var onOpenPermissionsRequested: (() -> Void)?
    public var onConfigureAIRequested: (() -> Void)?
    public var onRecordingStateChanged: ((Bool) -> Void)?

    public convenience init(settings: AppSettings = AppSettings(), focusMonitor: FocusContextMonitor = FocusContextMonitor()) {
        self.init(settings: settings, focusMonitor: focusMonitor, audioEngine: AudioCaptureEngine(), makeSpeechSession: SpeechSessions.start)
    }

    package init(settings: AppSettings, focusMonitor: FocusContextMonitor, audioEngine: AudioCaptureEngine, makeSpeechSession: @escaping SpeechSessionFactory) {
        self.audioEngine = audioEngine
        self.makeSpeechSession = makeSpeechSession
        self.settings = settings
        self.focusMonitor = focusMonitor
    }

    // MARK: - Panel Attachment & Morphing Geometry

    public var currentOrbSize: CGSize {
        let base: CGFloat = 64 * settings.touchScaleMode.factor
        return CGSize(width: round(base), height: round(base))
    }

    public var currentPodSize: CGSize {
        let scale = settings.touchScaleMode.factor
        let width = round(438 * scale)
        let baseHeight: CGFloat = settings.showMiniTouchBarInPod ? 416 : 374
        return CGSize(width: width, height: round(baseHeight * scale))
    }

    public var draftClauses: [DraftClause] {
        DraftClauseSplitter.split(draftText)
    }

    public var formattedRecordingDuration: String {
        let mins = recordingElapsedSeconds / 60
        let secs = recordingElapsedSeconds % 60
        return String(format: "%02d:%02d", mins, secs)
    }

    public func attachPanel(_ panel: NonActivatingPanel) {
        self.panel = panel
        if let saved = settings.savedOrbCenter,
           let screen = NSScreen.screens.first(where: { $0.frame.contains(saved) }) {
            placeOrb(at: saved, within: screen.visibleFrame, commit: true)
        } else {
            resetPanelToDefaultPosition()
        }
    }

    private func visibleFrame(at point: CGPoint) -> CGRect {
        let screen = NSScreen.screens.first { $0.frame.contains(point) }
            ?? panel?.screen ?? NSScreen.main ?? NSScreen.screens.first
        return screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
    }

    /// The only positioning constraint is keeping the whole control reachable.
    /// Intermediate drag positions must never replace the last committed position.
    func placeOrb(at point: CGPoint, within bounds: CGRect? = nil, commit: Bool, animated: Bool = false) {
        guard let panel, visualState == .idleOrb else { return }
        let frame = ScreenBoundsGeometry.clampedFrame(
            for: currentOrbSize, anchorCenter: point,
            within: bounds ?? visibleFrame(at: point), margin: 6
        )
        let target = unobscured(frame)
        if !animated && panel.frame.size == target.size {
            if panel.frame.origin != target.origin {
                panel.setFrameOrigin(target.origin)
            }
        } else {
            panel.transition(to: target, animated: animated)
        }
        if commit { settings.savedOrbCenter = frame.center }
    }

    private func unobscured(_ frame: CGRect) -> CGRect {
        guard let keys = keyboardBounds?.insetBy(dx: -12, dy: -12), frame.intersects(keys) else { return frame }
        let screen = visibleFrame(at: frame.center)
        let candidates = [CGPoint(x: frame.midX, y: keys.maxY + frame.height/2),
                          CGPoint(x: frame.midX, y: keys.minY - frame.height/2),
                          CGPoint(x: keys.minX - frame.width/2, y: frame.midY),
                          CGPoint(x: keys.maxX + frame.width/2, y: frame.midY)]
        return candidates.map { ScreenBoundsGeometry.clampedFrame(for: frame.size, anchorCenter: $0, within: screen, margin: 6) }
            .filter { !$0.intersects(keys) }.min { a,b in
                hypot(a.midX-frame.midX, a.midY-frame.midY) < hypot(b.midX-frame.midX, b.midY-frame.midY)
            } ?? frame
    }

    func avoidKeyboard(_ frame: CGRect?) {
        guard let panel else { return }
        keyboardBounds = frame
        if visualState == .idleOrb {
            placeOrb(at: settings.savedOrbCenter ?? panel.frame.center, commit: false, animated: true)
        } else {
            if originalPodCenter == nil { originalPodCenter = panel.frame.center }
            syncPanelSize()
        }
        if frame == nil { originalPodCenter = nil }
    }

    private func resetPanel(in visible: CGRect) {
        guard let panel else { return }
        // Leave room for a complete wheel at the default location.
        let wheel = settings.orbWheel
        let extent = wheel.sizing.extent(outerEnabled: wheel.outerEnabled)
        let inset = min((extent + 14) * settings.touchScaleMode.factor, visible.width / 2)
        let point = CGPoint(x: visible.maxX - inset, y: visible.midY)
        if visualState == .idleOrb {
            placeOrb(at: point, within: visible, commit: true, animated: true)
        } else {
            settings.savedOrbCenter = point
            panel.transition(to: ScreenBoundsGeometry.clampedFrame(
                for: currentPodSize, anchorCenter: point, within: visible
            ))
        }
    }

    public func resetPanelToDefaultPosition() {
        resetPanel(in: visibleFrame(at: NSEvent.mouseLocation))
    }

    public func movePanelToNextScreen() {
        guard let panel else { return }
        let screens = NSScreen.screens
        guard screens.count > 1 else {
            resetPanelToDefaultPosition()
            return
        }
        let index = screens.firstIndex(of: panel.screen ?? screens[0]) ?? 0
        let next = screens[(index + 1) % screens.count]
        resetPanel(in: next.visibleFrame)
        showToast(.info, "已移至 \(next.localizedName)")
    }

    public func expandPod(tab: PodTab = .voice) {
        guard !isSpeechBusy, !isInjecting else { return }
        orbToastPanel?.orderOut(nil)
        if tab != .voice { exitManualTextEditIfNeeded(restoreTargetFocus: true) }
        focusMonitor.refreshCurrentFrontmost()
        selectedTab = tab
        visualState = .expandedPod
        syncPanelSize(animated: true)
    }

    package func startOrbDictation() {
        guard visualState == .idleOrb, !isSpeechBusy, !isInjecting else { return }
        setDraftInteractionMode(.streamPreview)
        expandPod(tab: .voice)
        Task {
            guard visualState == .expandedPod, selectedTab == .voice, !isSpeechBusy else { return }
            let empty = draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            await startRecording(purpose: empty ? .dictateNew : .dictateAppend)
        }
    }

    func runOrbShortcut(_ shortcut: OrbShortcut, targetPID: pid_t?) {
        guard visualState == .idleOrb, !isSpeechBusy, !isInjecting else { return }
        let key: MacActionExecutor.TouchKeyAction
        switch shortcut {
        case .application(let app):
            Task {
                do { try await app.open() }
                catch {
                    let alert = NSAlert()
                    alert.messageText = "无法打开“\(app.name)”"
                    alert.informativeText = "请在「设置 → 悬浮窗」中重新选择应用。"
                    alert.addButton(withTitle: "好")
                    NSApp.activate()
                    alert.runModal()
                }
            }
            return
        case .hotkey(let chord):
            guard chord.valid else { return }
            var flags: CGEventFlags = []
            if chord.command { flags.insert(.maskCommand) }
            if chord.option { flags.insert(.maskAlternate) }
            if chord.shift { flags.insert(.maskShift) }
            if chord.control { flags.insert(.maskControl) }
            key = .combination(chord.key, flags)
        case .command(let command):
            switch command.destination {
            case .toggleKeyboard:
                keyboard.toggle()
                return
            case .toggleSystemKeyboard:
                keyboard.toggleSystemKeyboard()
                return
            case .panel(let tab):
                expandPod(tab: tab)
                return
            case .key(let action):
                switch action {
                case .missionControl:
                    MacActionExecutor.launchMissionControl()
                    return
                case .interactiveScreenshot:
                    MacActionExecutor.triggerInteractiveScreenshot()
                    return
                default:
                    key = action
                }
            }
        }

        if keyboardBounds != nil, keyboard.active, let stroke = MacActionExecutor.stroke(for: key) {
            keyboard.sendShortcut(stroke)
            return
        }
        focusMonitor.refreshAccessibilityTrust()
        guard focusMonitor.isAccessibilityTrusted else {
            onOpenPermissionsRequested?()
            return
        }
        Task {
            // A key combination belongs to the app that was active on touch-down.
            guard let targetPID, targetPID == focusMonitor.targetApp?.pid,
                  let front = NSWorkspace.shared.frontmostApplication else { return }
            let idleAccessory = front.processIdentifier == ProcessInfo.processInfo.processIdentifier
                && NSApp.keyWindow == nil
            guard front.processIdentifier == targetPID || idleAccessory else { return }
            await MacActionExecutor.performTouchKey(key, focusMonitor: focusMonitor)
        }
    }

    public func collapseToOrb() {
        exitManualTextEditIfNeeded(restoreTargetFocus: false)
        cancelRecording()
        visualState = .idleOrb
        guard let panel else { return }
        placeOrb(at: settings.savedOrbCenter ?? panel.frame.center, commit: true, animated: true)
    }

    public func syncPanelSize(animated: Bool = true) {
        guard let panel else { return }
        if visualState == .idleOrb {
            placeOrb(at: keyboardBounds == nil ? panel.frame.center : settings.savedOrbCenter ?? panel.frame.center, commit: keyboardBounds == nil, animated: animated)
        } else {
            let point = originalPodCenter ?? panel.frame.center
            panel.transition(to: unobscured(ScreenBoundsGeometry.clampedFrame(
                for: currentPodSize, anchorCenter: point, within: visibleFrame(at: point)
            )), animated: animated)
        }
    }

    public func movePanelByScreenDelta(dx: CGFloat, dy: CGFloat) {
        guard let panel else { return }
        panel.setFrameOrigin(CGPoint(x: panel.frame.minX + dx, y: panel.frame.minY + dy))
    }

    public func finishPanelDrag() {
        guard let panel else { return }
        originalPodCenter = nil
        syncPanelSize(animated: true)
        if visualState == .expandedPod, let saved = settings.savedOrbCenter,
           !visibleFrame(at: panel.frame.center).contains(saved) {
            settings.savedOrbCenter = panel.frame.center
        }
    }

    // MARK: - Draft Interaction Modes (Preview / Clause Touch Capsules / Focus-Safe Manual Edit)

    public func setDraftInteractionMode(_ mode: DraftInteractionMode) {
        guard mode != draftInteractionMode, !isSpeechBusy else { return }
        exitManualTextEditIfNeeded(restoreTargetFocus: true)
        draftInteractionMode = mode
        if mode == .manualTextEdit {
            panel?.allowKeyFocusTemporarily = true
            panel?.makeKey()
        }

        if mode == .clauseCapsules {
            let clauses = draftClauses
            if let sel = selectedClauseIndex, sel >= clauses.count {
                selectedClauseIndex = clauses.isEmpty ? nil : 0
            } else if selectedClauseIndex == nil && !clauses.isEmpty {
                selectedClauseIndex = 0
            }
        }
    }

    private func exitManualTextEditIfNeeded(restoreTargetFocus: Bool) {
        guard draftInteractionMode == .manualTextEdit else { return }
        draftInteractionMode = .streamPreview
        panel?.endEditingSession()
        if !draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            history.record(draftText, label: "手动微调")
        }
        if restoreTargetFocus {
            Task { _ = await focusMonitor.ensureTargetAppFocused() }
        }
    }

    public func deleteSelectedClause() {
        guard let idx = selectedClauseIndex else { return }
        let updated = DraftClauseSplitter.deleteClause(in: draftText, at: idx)
        draftText = updated
        if !updated.isEmpty {
            history.record(updated, label: "删除第\(idx + 1)句")
        }
        let remaining = draftClauses
        if remaining.isEmpty {
            selectedClauseIndex = nil
            draftInteractionMode = .streamPreview
        } else {
            selectedClauseIndex = min(idx, remaining.count - 1)
        }
    }

    public func moveSelectedClause(offset: Int) {
        guard let idx = selectedClauseIndex else { return }
        let clauses = draftClauses
        let target = idx + offset
        guard target >= 0 && target < clauses.count else { return }
        draftText = DraftClauseSplitter.moveClause(in: draftText, from: idx, offset: offset)
        history.record(draftText, label: "调整分句顺序")
        selectedClauseIndex = target
    }

    // MARK: - Voice Recording Lifecycle

    public func toggleRecording(for purpose: RecordingPurpose) {
        if speechPurpose == purpose {
            Task { await stopRecordingAndProcess() }
        } else if !isSpeechBusy {
            Task { await startRecording(purpose: purpose) }
        }
    }

    public func startRecording(purpose: RecordingPurpose) async {
        guard purpose != .idle, !isSpeechBusy, !isInjecting, !IsSecureEventInputEnabled() else { return }
        exitManualTextEditIfNeeded(restoreTargetFocus: true)
        cancelActiveLLMStream()
        focusMonitor.refreshCurrentFrontmost()

        let id = UUID()
        speechID = id
        speechPurpose = purpose
        speechPhase = .preparing
        originalDraft = draftText
        dictationTerms = settings.speechLocaleIdentifier == "zh-CN" && !purpose.isInstructionLike
            ? settings.vocabularyTerms : []
        rawPreview = ""
        activeUtterancePreview = ""
        toast = nil
        let start = Task { [weak self, makeSpeechSession, settings] in
            try Task.checkCancellation()
            return try await makeSpeechSession(settings) { [weak self] event in
                Task { @MainActor in
                    guard let self, self.speechID == id else { return }
                    self.handleSpeechEvent(event)
                }
            }
        }
        startingTask = start
        do {
            let session = try await start.value
            guard speechID == id else {
                session.cancel()
                return
            }
            startingTask = nil
            activeSpeechSession = session
            configureAudioCallbacks(for: id)
            try audioEngine.start(
                session: session,
                deviceID: settings.microphoneID,
                autoStopOnSilence: settings.autoStopOnSilence,
                silenceTimeoutSeconds: settings.silenceDurationSeconds
            )
            if purpose == .dictateNew {
                draftText = ""
                draftInteractionMode = .streamPreview
            }
            speechPhase = .recording
        } catch {
            guard speechID == id else { return }
            cancelRecording()
            showToast(.error, error.localizedDescription)
        }
    }

    public func stopRecordingAndProcess() async {
        if speechPhase == .preparing {
            cancelRecording()
            return
        }
        guard speechPhase == .recording, let id = speechID, let session = activeSpeechSession else { return }
        let purpose = speechPurpose
        speechPhase = .finishing
        stopRecordingTimer()
        let summary = audioEngine.stopAndSummarize()
        resetWaveform()

        let finish = Task { try await session.finish(summary: summary) }
        finishingTask = finish
        defer {
            if speechID == id { resetSpeechState() }
        }
        do {
            let transcript = try await finish.value
            guard speechID == id else { return }
            let empty = transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            let resolved = empty && summary.hasHumanSpeech ? rawPreview : transcript
            handleFinalizedUtterance(resolved, for: purpose, summary: summary)
        } catch {
            guard speechID == id else { return }
            if !rawPreview.isEmpty && !purpose.isInstructionLike {
                handleFinalizedUtterance(rawPreview, for: purpose, summary: summary)
                showToast(.warning, "已保留实时预览。\(error.localizedDescription)")
            } else {
                draftText = originalDraft
                showToast(.error, error.localizedDescription)
            }
        }
    }

    public func cancelRecording() {
        guard isSpeechBusy else { return }
        startingTask?.cancel()
        finishingTask?.cancel()
        audioEngine.stopAndSummarize()
        activeSpeechSession?.cancel()
        draftText = originalDraft
        resetSpeechState()
    }

    private func resetSpeechState() {
        speechID = nil
        hasAudioInput = false
        reconnectingInput = false
        speechPhase = .idle
        speechPurpose = .idle
        activeSpeechSession = nil
        startingTask = nil
        finishingTask = nil
        originalDraft = ""
        dictationTerms = []
        activeUtterancePreview = ""
        rawPreview = ""
        stopRecordingTimer()
        resetWaveform()
    }

    private func startRecordingTimer() {
        recordingTimerTask?.cancel()
        recordingElapsedSeconds = 0
        recordingTimerTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard !Task.isCancelled, let self, self.recordingPurpose.isRecording else { break }
                self.recordingElapsedSeconds += 1
            }
        }
    }

    private func stopRecordingTimer() {
        recordingTimerTask?.cancel()
        recordingTimerTask = nil
        recordingElapsedSeconds = 0
    }

    private func handleSpeechEvent(_ event: SpeechStreamEvent) {
        switch event {
        case .partial(let rawText):
            guard speechPhase == .recording || speechPhase == .finishing else { return }
            rawPreview = rawText
            let text = VoiceReplacementEngine.apply(settings.replacementRules, to: rawText)
            activeUtterancePreview = text

            switch speechPurpose {
            case .dictateNew:
                draftText = text
            case .dictateAppend:
                draftText = Self.smartConcatenate(originalDraft, text)
            case .dictateReplaceClause(let idx):
                draftText = DraftClauseSplitter.replaceClause(in: originalDraft, at: idx, with: text)
            case .voiceEdit, .voiceEditClause, .voiceAskAI, .voiceMacCommand, .idle:
                break
            }

        case .notice(let msg):
            showToast(.warning, msg)

        case .error(let errMsg):
            let keep = !speechPurpose.isInstructionLike && !activeUtterancePreview.isEmpty
            let partial = draftText
            let before = originalDraft
            cancelRecording()
            if keep {
                history.record(before, label: "听写前")
                draftText = partial
                history.record(partial, label: "中断前的听写")
            }
            showToast(.error, keep ? "已保留听写文字。\(errMsg)" : errMsg)
        }
    }

    private func handleFinalizedUtterance(_ rawText: String, for purpose: RecordingPurpose, summary: AudioCaptureSummary) {
        let replaced = VoiceReplacementEngine.apply(settings.replacementRules, to: rawText)
        let cleaned = MandarinGlossary.correct(replaced, terms: dictationTerms)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        switch purpose {
        case .idle:
            break

        case .dictateNew:
            guard !cleaned.isEmpty else {
                draftText = originalDraft
                showToast(.info, summary.hasHumanSpeech ? "未识别到清晰文字" : "未检测到人声")
                return
            }
            history.record(originalDraft, label: "重录前")
            draftText = cleaned
            history.record(cleaned, label: "听写")
            if settings.autoPolishAfterDictation && settings.hasConfiguredLLMKey {
                runAutoPolishOnCurrentDraft()
            }

        case .dictateAppend:
            guard !cleaned.isEmpty else {
                draftText = originalDraft
                showToast(.info, "未检测到补充语音")
                return
            }
            let merged = Self.smartConcatenate(originalDraft, cleaned)
            draftText = merged
            history.record(merged, label: "继续补说")
            if settings.autoPolishAfterDictation && settings.hasConfiguredLLMKey {
                runAutoPolishOnCurrentDraft()
            }

        case .dictateReplaceClause(let idx):
            guard !cleaned.isEmpty else {
                draftText = originalDraft
                showToast(.info, "未检测到替换语音，已保持原句")
                return
            }
            let updated = DraftClauseSplitter.replaceClause(in: originalDraft, at: idx, with: cleaned)
            draftText = updated
            history.record(updated, label: "重录第\(idx + 1)句")

        case .voiceEdit:
            guard !cleaned.isEmpty else {
                showToast(.info, "未听清修改指令，请重试")
                return
            }
            runVoiceEditInstruction(cleaned, badgeLabel: "语音改稿：\(cleaned.prefix(12))")

        case .voiceEditClause(let idx):
            guard !cleaned.isEmpty else {
                showToast(.info, "未听清分句修改指令")
                return
            }
            runVoiceEditSingleClause(index: idx, instruction: cleaned)

        case .voiceAskAI:
            guard !cleaned.isEmpty else {
                showToast(.info, "未听清提问内容")
                return
            }
            runAskAIQuestion(cleaned)

        case .voiceMacCommand:
            guard !cleaned.isEmpty else {
                showToast(.info, "未听清 Mac 操作指令")
                return
            }
            runVoiceMacCommand(cleaned)
        }
    }

    // MARK: - LLM Streaming Edit / Clause Edit / Ask AI / Mac Command

    private func makeVoiceEditAgent() -> VoiceEditAgent {
        let client = OpenAICompatibleSSEClient(
            baseURL: settings.activeLLMBaseURL,
            apiKey: settings.activeLLMAPIKey,
            model: settings.activeLLMModel
        )
        return VoiceEditAgent(client: client)
    }

    public var orderedQuickPresets: [QuickEditPreset] {
        let category = focusMonitor.targetApp?.contextCategory ?? .general
        return QuickEditPreset.ordered(for: category)
    }

    public func applyQuickPreset(_ preset: QuickEditPreset) {
        let trimmed = draftText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            showToast(.warning, "草稿为空，请先语音听写或抓取选中文字")
            return
        }
        runVoiceEditInstruction(preset.instructionPrompt, badgeLabel: preset.label)
    }

    public func applyCustomQuickAction(_ action: CustomQuickAction) {
        let trimmed = draftText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            showToast(.warning, "草稿为空，请先语音听写或抓取文字")
            return
        }
        runVoiceEditInstruction(action.prompt, badgeLabel: "\(action.label)")
    }

    public func runVoiceEditInstruction(_ instruction: String, badgeLabel: String) {
        guard settings.hasConfiguredLLMKey else {
            showToast(.warning, "请先在设置中配置 AI 服务密钥")
            (onConfigureAIRequested ?? onOpenSettingsRequested)?()
            return
        }

        cancelActiveLLMStream()
        let previousDraft = draftText
        if !previousDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            history.record(previousDraft, label: "改稿前存档")
        }

        let agent = makeVoiceEditAgent()
        let targetName = focusMonitor.targetApp?.name
        let isTerminal = focusMonitor.targetApp?.isTerminalLike ?? false
        let vocab = settings.vocabularyTerms

        isLLMStreaming = true
        llmTaskDescription = badgeLabel

        activeLLMTask = Task { [weak self] in
            guard let self else { return }
            var streamed = ""

            do {
                let stream = agent.streamEditDraft(
                    currentDraft: previousDraft,
                    voiceInstruction: instruction,
                    targetAppName: targetName,
                    isTerminalTarget: isTerminal,
                    vocabularyTerms: vocab
                )
                for try await delta in stream {
                    if Task.isCancelled { break }
                    streamed += delta
                    let stripped = OpenAICompatibleSSEClient.stripThinkBlocks(streamed)
                    self.llmTaskDescription = stripped.isInsideThinkBlock ? "AI 深度思考中…" : badgeLabel
                    if !stripped.visibleText.isEmpty {
                        self.draftText = stripped.visibleText
                    }
                }

                if !Task.isCancelled {
                    let finalClean = OpenAICompatibleSSEClient.stripThinkBlocks(streamed).visibleText
                    if !finalClean.isEmpty {
                        self.draftText = finalClean
                        self.history.record(finalClean, label: badgeLabel)
                    } else {
                        self.draftText = previousDraft
                    }
                }
            } catch {
                if !Task.isCancelled {
                    self.draftText = previousDraft
                    self.showToast(.error, error.localizedDescription)
                }
            }

            guard !Task.isCancelled else { return }
            self.isLLMStreaming = false
            self.llmTaskDescription = ""
        }
    }

    public func runVoiceEditSingleClause(index: Int, instruction: String) {
        guard settings.hasConfiguredLLMKey else {
            showToast(.warning, "请先在设置中配置 AI 服务密钥")
            (onConfigureAIRequested ?? onOpenSettingsRequested)?()
            return
        }

        let clauses = draftClauses
        guard index >= 0 && index < clauses.count else { return }
        let targetClause = clauses[index].text
        let baseDraft = draftText

        cancelActiveLLMStream()
        history.record(baseDraft, label: "局部改稿前")

        let agent = makeVoiceEditAgent()
        let vocab = settings.vocabularyTerms
        let badge = "改第\(index + 1)句：\(instruction.prefix(10))"

        isLLMStreaming = true
        llmTaskDescription = badge

        activeLLMTask = Task { [weak self] in
            guard let self else { return }
            var streamed = ""
            do {
                let stream = agent.streamEditSingleClause(
                    fullDraft: baseDraft,
                    targetClause: targetClause,
                    voiceInstruction: instruction,
                    vocabularyTerms: vocab
                )
                for try await delta in stream {
                    if Task.isCancelled { break }
                    streamed += delta
                    let stripped = OpenAICompatibleSSEClient.stripThinkBlocks(streamed)
                    self.llmTaskDescription = stripped.isInsideThinkBlock ? "AI 思考局部改写…" : badge
                    if !stripped.visibleText.isEmpty {
                        self.draftText = DraftClauseSplitter.replaceClause(in: baseDraft, at: index, with: stripped.visibleText)
                    }
                }
                if !Task.isCancelled {
                    let finalClause = OpenAICompatibleSSEClient.stripThinkBlocks(streamed).visibleText
                    if !finalClause.isEmpty {
                        let merged = DraftClauseSplitter.replaceClause(in: baseDraft, at: index, with: finalClause)
                        self.draftText = merged
                        self.history.record(merged, label: badge)
                    } else {
                        self.draftText = baseDraft
                    }
                }
            } catch {
                if !Task.isCancelled {
                    self.draftText = baseDraft
                    self.showToast(.error, error.localizedDescription)
                }
            }
            guard !Task.isCancelled else { return }
            self.isLLMStreaming = false
            self.llmTaskDescription = ""
        }
    }

    public func runAskAIQuestion(_ question: String) {
        guard settings.hasConfiguredLLMKey else {
            showToast(.warning, "请先在设置中配置 AI 服务密钥")
            (onConfigureAIRequested ?? onOpenSettingsRequested)?()
            return
        }

        cancelActiveLLMStream()
        selectedTab = .askAI

        let resolvedContext: String? = {
            let explicit = askAIContextText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !explicit.isEmpty { return explicit }
            let draft = draftText.trimmingCharacters(in: .whitespacesAndNewlines)
            return draft.isEmpty ? nil : draft
        }()

        let item = AIExchangeItem(question: question, contextSnippet: resolvedContext, answer: "思考中…")
        askAIExchanges.insert(item, at: 0)
        if askAIExchanges.count > 12 {
            askAIExchanges = Array(askAIExchanges.prefix(12))
        }
        let itemID = item.id

        let agent = makeVoiceEditAgent()
        let appName = focusMonitor.targetApp?.name

        isLLMStreaming = true
        llmTaskDescription = "AI 回答中…"

        activeLLMTask = Task { [weak self] in
            guard let self else { return }
            var streamed = ""
            do {
                for try await delta in agent.streamAskAI(
                    question: question,
                    referenceContext: resolvedContext,
                    targetAppName: appName
                ) {
                    if Task.isCancelled { break }
                    streamed += delta
                    let stripped = OpenAICompatibleSSEClient.stripThinkBlocks(streamed)
                    let display = stripped.visibleText.isEmpty && stripped.isInsideThinkBlock
                        ? "AI 正在深度思考…"
                        : stripped.visibleText
                    if let idx = self.askAIExchanges.firstIndex(where: { $0.id == itemID }), !display.isEmpty {
                        self.askAIExchanges[idx].answer = display
                    }
                }
                let finalClean = OpenAICompatibleSSEClient.stripThinkBlocks(streamed).visibleText
                if let idx = self.askAIExchanges.firstIndex(where: { $0.id == itemID }), !finalClean.isEmpty {
                    self.askAIExchanges[idx].answer = finalClean
                }
            } catch {
                if !Task.isCancelled, let idx = self.askAIExchanges.firstIndex(where: { $0.id == itemID }) {
                    self.askAIExchanges[idx].answer = "请求出错：\(error.localizedDescription)"
                }
            }
            guard !Task.isCancelled else { return }
            self.isLLMStreaming = false
            self.llmTaskDescription = ""
        }
    }

    public func grabSelectionForAskAI() {
        Task {
            if let grabbed = await focusMonitor.grabSelectedTextFromTarget() {
                askAIContextText = grabbed
                selectedTab = .askAI
                showToast(.success, "已抓取选中内容作为 AI 提问上下文")
            } else if let clip = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !clip.isEmpty {
                askAIContextText = clip
                selectedTab = .askAI
                showToast(.info, "未检测到框选，已载入剪贴板文本作为上下文")
            } else {
                showToast(.warning, "未检测到选中文字或剪贴板文本")
            }
        }
    }

    public func runAutoPolishOnCurrentDraft() {
        let source = draftText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !source.isEmpty, settings.hasConfiguredLLMKey else { return }

        cancelActiveLLMStream()
        let agent = makeVoiceEditAgent()
        let targetName = focusMonitor.targetApp?.name
        let vocab = settings.vocabularyTerms

        isLLMStreaming = true
        llmTaskDescription = "智能去口癖标点…"

        activeLLMTask = Task { [weak self] in
            guard let self else { return }
            var streamed = ""
            do {
                for try await delta in agent.streamAutoPolish(
                    rawTranscript: source,
                    targetAppName: targetName,
                    vocabularyTerms: vocab
                ) {
                    if Task.isCancelled { break }
                    streamed += delta
                    let stripped = OpenAICompatibleSSEClient.stripThinkBlocks(streamed)
                    if !stripped.visibleText.isEmpty {
                        self.draftText = stripped.visibleText
                    }
                }
                let finalClean = OpenAICompatibleSSEClient.stripThinkBlocks(streamed).visibleText
                if !Task.isCancelled, !finalClean.isEmpty {
                    self.draftText = finalClean
                    self.history.record(finalClean, label: "智能润色")
                }
            } catch {
                if !Task.isCancelled {
                    self.draftText = source
                    self.showToast(.warning, "自动润色未生效：\(error.localizedDescription)")
                }
            }
            guard !Task.isCancelled else { return }
            self.isLLMStreaming = false
            self.llmTaskDescription = ""
        }
    }

    public func runVoiceMacCommand(_ spokenCommand: String) {
        cancelActiveLLMStream()

        if let localAction = MacActionExecutor.matchLocalVoiceCommand(spokenCommand) {
            Task { [weak self] in
                guard let self else { return }
                let feedback = await MacActionExecutor.executeVoiceAction(localAction, focusMonitor: self.focusMonitor)
                self.showToast(.success, "\(feedback)")
            }
            return
        }

        guard settings.hasConfiguredLLMKey else {
            showToast(.warning, "未匹配到本地指令。可在设置中配置 AI 服务来解析更多指令。")
            return
        }

        let agent = makeVoiceEditAgent()
        let frontApp = focusMonitor.targetApp?.name

        isLLMStreaming = true
        llmTaskDescription = "解析指令：\(spokenCommand.prefix(14))"

        activeLLMTask = Task { [weak self] in
            guard let self else { return }
            do {
                let action = try await agent.parseMacCommand(instruction: spokenCommand, frontmostAppName: frontApp)
                let feedback = await MacActionExecutor.executeVoiceAction(action, focusMonitor: self.focusMonitor)
                self.showToast(.success, feedback)
            } catch {
                self.showToast(.error, error.localizedDescription)
            }
            guard !Task.isCancelled else { return }
            self.isLLMStreaming = false
            self.llmTaskDescription = ""
        }
    }

    public func cancelActiveLLMStream() {
        activeLLMTask?.cancel()
        activeLLMTask = nil
        isLLMStreaming = false
        llmTaskDescription = ""
    }

    // MARK: - Touch Right-Click Countdown Helper

    public func triggerDelayedTouchRightClick() {
        rightClickTask?.cancel()
        pendingRightClickCountdown = 2
        showToast(.info, "请在 2 秒内将手指轻触或停在目标位置，即将触发右键菜单…")

        rightClickTask = Task { @MainActor [weak self] in
            guard let self else { return }
            for remaining in [2, 1] {
                self.pendingRightClickCountdown = remaining
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if Task.isCancelled { return }
            }
            self.pendingRightClickCountdown = 0
            MacActionExecutor.postRightClickAtCurrentCursor()
            self.showToast(.success, "已在光标处触发右键点击")
        }
    }

    // MARK: - Grab Selection, Undo/Redo, Copy, Clear & Inject

    public func grabSelectedTextFromActiveApp() {
        Task {
            if let grabbed = await focusMonitor.grabSelectedTextFromTarget() {
                guard !isSpeechBusy, !isInjecting else { return }
                useAsDraft(grabbed, label: "选中文字")
                showToast(.success, "已载入选中文字")
            } else {
                showToast(.warning, "未检测到选中文字（请先框选文本，或复制后点「粘贴」）")
            }
        }
    }

    public func loadClipboardIntoDraft() {
        guard let clip = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .newlines),
              !clip.isEmpty else {
            showToast(.warning, "当前剪贴板中没有文本内容")
            return
        }
        useAsDraft(clip, label: "粘贴")
        showToast(.success, "已将剪贴板文字载入草稿")
    }

    public func injectDirectSymbol(_ symbol: String) {
        Task {
            let outcome = await AdaptiveTextInjector.inject(
                text: symbol,
                appendReturn: false,
                focusMonitor: focusMonitor
            )
            if outcome == .interrupted {
                showToast(.warning, "请重新选中目标输入框")
            } else if outcome == .copiedToClipboardNeedsAccessibility {
                focusMonitor.promptAccessibilityPermission()
                showToast(.warning, "请开启辅助功能权限以直接输入符号")
            }
        }
    }

    func useAsDraft(_ text: String, label: String) {
        guard !isSpeechBusy, !isInjecting else { return }
        cancelActiveLLMStream()
        history.record(draftText, label: "原稿")
        draftText = text
        history.record(text, label: label)
        selectedClauseIndex = nil
        setDraftInteractionMode(.streamPreview)
        selectedTab = .voice
    }

    public func undoDraft() {
        cancelActiveLLMStream()
        if let snap = history.undo() {
            draftText = snap.text
            showToast(.info, "已退回：\(snap.label)")
        }
    }

    public func redoDraft() {
        cancelActiveLLMStream()
        if let snap = history.redo() {
            draftText = snap.text
            showToast(.info, "已重做：\(snap.label)")
        }
    }

    public func copyDraftToClipboard() {
        guard !draftText.isEmpty else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(draftText, forType: .string)
        showToast(.success, "已复制到剪贴板")
    }

    public func clearDraft() {
        exitManualTextEditIfNeeded(restoreTargetFocus: true)
        cancelRecording()
        cancelActiveLLMStream()
        draftText = ""
        selectedClauseIndex = nil
        draftInteractionMode = .streamPreview
        history.clear()
    }

    public func confirmAndInject(appendReturn: Bool) {
        guard !isSpeechBusy, !isInjecting, !isLLMStreaming else { return }
        isInjecting = true
        exitManualTextEditIfNeeded(restoreTargetFocus: false)
        Task {
            defer { isInjecting = false }

            let textToInject = draftText
            guard !textToInject.isEmpty else {
                showToast(.info, "草稿为空")
                return
            }

            let outcome = await AdaptiveTextInjector.inject(
                text: textToInject,
                appendReturn: appendReturn,
                focusMonitor: focusMonitor
            )

            switch outcome {
            case .injected:
                recordInjectedHistory(textToInject)
                clearDraft()
                if settings.collapseAfterInject {
                    collapseToOrb()
                } else {
                    showToast(.success, appendReturn ? "已上屏并发送回车" : "已成功输入")
                }
            case .interrupted:
                showToast(.warning, "输入目标或剪贴板已变化。请重新选中输入框，草稿已保留。")
            case .copiedToClipboardNeedsAccessibility:
                focusMonitor.promptAccessibilityPermission()
                showToast(.warning, "已复制到剪贴板！开启「辅助功能」权限后即可一键自动输入")
            case .emptyText:
                break
            }
        }
    }

    public func injectArbitraryText(_ text: String, appendReturn: Bool = false) {
        Task {
            let outcome = await AdaptiveTextInjector.inject(
                text: text,
                appendReturn: appendReturn,
                focusMonitor: focusMonitor
            )
            if outcome == .interrupted {
                showToast(.warning, "请重新选中目标输入框")
            } else if outcome == .injected {
                recordInjectedHistory(text)
                showToast(.success, "已上屏至 \(focusMonitor.targetApp?.name ?? "目标应用")")
            } else if outcome == .copiedToClipboardNeedsAccessibility {
                focusMonitor.promptAccessibilityPermission()
                showToast(.warning, "已复制到剪贴板，开启辅助功能后可自动输入")
            }
        }
    }

    private func recordInjectedHistory(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        recentInjectedHistory.removeAll { $0.text == trimmed }
        let targetName = focusMonitor.targetApp?.name ?? "Mac"
        recentInjectedHistory.insert(DraftSnapshot(text: text, label: "输入至 \(targetName)"), at: 0)
        if recentInjectedHistory.count > 15 {
            recentInjectedHistory = Array(recentInjectedHistory.prefix(15))
        }
    }

    public func injectSnippet(_ snippet: QuickSnippet) {
        Task {
            let outcome = await AdaptiveTextInjector.inject(
                text: snippet.content,
                appendReturn: snippet.autoReturn,
                focusMonitor: focusMonitor
            )
            if outcome == .interrupted {
                showToast(.warning, "请重新选中目标输入框")
            } else if outcome == .copiedToClipboardNeedsAccessibility {
                focusMonitor.promptAccessibilityPermission()
                showToast(.warning, "已复制到剪贴板，请授权辅助功能以自动输入")
            } else if outcome == .injected {
                showToast(.success, "已输入短语：\(snippet.title)")
            }
        }
    }

    // MARK: - Audio Callbacks

    private func configureAudioCallbacks(for id: UUID) {
        audioEngine.onAudioLevel = { [weak self] rms in
            Task { @MainActor [weak self] in
                guard let self, self.speechID == id, self.recordingPurpose.isRecording else { return }
                if !self.hasAudioInput {
                    self.hasAudioInput = true
                    self.startRecordingTimer()
                }
                if self.reconnectingInput { self.reconnectingInput = false }
                var next = self.waveformLevels
                if !next.isEmpty {
                    next.removeFirst()
                }
                next.append(CGFloat(max(0.08, min(1.0, rms))))
                self.waveformLevels = next
            }
        }

        audioEngine.onSilenceAutoStop = { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.speechID == id, self.recordingPurpose.isRecording else { return }
                await self.stopRecordingAndProcess()
            }
        }

        audioEngine.onReconnecting = { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.speechID == id, self.speechPhase == .recording else { return }
                self.reconnectingInput = true
                self.resetWaveform()
            }
        }

        audioEngine.onInputUnavailable = { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.speechID == id, self.recordingPurpose.isRecording else { return }
                if self.speechPurpose.isInstructionLike {
                    self.cancelRecording()
                } else {
                    await self.stopRecordingAndProcess()
                }
                guard self.speechID == nil else { return }
                self.showToast(.warning, "麦克风没有返回音频，请检查连接或在设置中选择其他麦克风。")
            }
        }
    }

    private func resetWaveform() {
        waveformLevels = Array(repeating: 0.08, count: 24)
    }

    public func showToast(_ kind: ToastMessage.Kind, _ text: String) {
        toastDismissTask?.cancel()
        let msg = ToastMessage(kind: kind, text: text)
        toast = msg
        if visualState == .idleOrb, let panel, panel.isVisible {
            presentOrbToast(msg, near: panel)
        } else {
            orbToastPanel?.orderOut(nil)
        }
        toastDismissTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_600_000_000)
            if !Task.isCancelled, self?.toast?.id == msg.id {
                self?.toast = nil
                self?.orbToastPanel?.orderOut(nil)
            }
        }
    }

    private func presentOrbToast(_ msg: ToastMessage, near orb: NSWindow) {
        let size = CGSize(width: min(320, max(168, CGFloat(msg.text.count) * 14 + 54)), height: 38)
        let visible = visibleFrame(at: orb.frame.center)
        let above = orb.frame.maxY + 10 + size.height <= visible.maxY - 6
        let centerY = above ? orb.frame.maxY + 10 + size.height / 2 : orb.frame.minY - 10 - size.height / 2
        let target = ScreenBoundsGeometry.clampedFrame(
            for: size, anchorCenter: CGPoint(x: orb.frame.midX, y: centerY), within: visible, margin: 10
        )
        let hud = orbToastPanel ?? {
            let p = NonActivatingPanel(contentRect: target, useShadow: false)
            p.ignoresMouseEvents = true
            p.becomesKeyOnlyIfNeeded = false
            p.animationBehavior = .none
            p.isReleasedWhenClosed = false
            orbToastPanel = p
            return p
        }()
        let symbol: String = switch msg.kind {
        case .success: "checkmark.circle"
        case .info: "info.circle"
        case .warning: "exclamationmark.triangle"
        case .error: "exclamationmark.circle"
        }
        let view = HStack(spacing: 8) {
            Image(systemName: symbol)
            Text(msg.text).font(.system(size: 12.5, weight: .medium)).lineLimit(2)
        }
        .padding(.horizontal, 13)
        .frame(width: target.width, height: target.height)
        .background(Color(nsColor: .windowBackgroundColor).opacity(0.95), in: Capsule())
        .overlay(Capsule().strokeBorder(.primary.opacity(0.14), lineWidth: 1))
        .symbolRenderingMode(.monochrome)
        let host = NSHostingView(rootView: view)
        host.sizingOptions = []
        hud.contentView = host
        hud.setFrame(target, display: true)
        hud.order(.above, relativeTo: orb.windowNumber)
    }

    public nonisolated static func smartConcatenate(_ existing: String, _ addition: String) -> String {
        let a = existing.trimmingCharacters(in: .whitespacesAndNewlines)
        let b = addition.trimmingCharacters(in: .whitespacesAndNewlines)
        if a.isEmpty { return b }
        if b.isEmpty { return a }
        if let last = a.last, let first = b.first,
           last.isASCII && (last.isLetter || last.isNumber),
           first.isASCII && (first.isLetter || first.isNumber) {
            return "\(a) \(b)"
        }
        return "\(a)\(b)"
    }
}
