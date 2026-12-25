import AppKit
import Foundation

// MARK: - ASR & LLM Provider Types

public enum ASRBackend: String, Codable, CaseIterable, Identifiable, Sendable {
    case appleSpeech = "apple_speech"
    case openAIRealtime = "openai_realtime"
    case openAIWhisper = "openai_whisper"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .appleSpeech:
            return "Apple 语音识别"
        case .openAIRealtime:
            return "OpenAI Realtime"
        case .openAIWhisper:
            return "云端转写"
        }
    }

    public var shortBadge: String {
        switch self {
        case .appleSpeech: return "Apple 流式"
        case .openAIRealtime: return "GPT Realtime"
        case .openAIWhisper: return "云端高精"
        }
    }

    public var subtitle: String {
        switch self {
        case .appleSpeech:
            return "使用 macOS 的语音识别服务，边说边显示文字，无需 API 密钥。"
        case .openAIRealtime:
            return "实时发送音频至 OpenAI，连接中断时改为录音后转写。"
        case .openAIWhisper:
            return "录音后交给所选服务转写。允许 Apple 语音识别后可实时预览。"
        }
    }
}

public enum CloudASRPreset: String, Codable, CaseIterable, Identifiable, Sendable {
    case openAI = "openai"
    case siliconFlow = "siliconflow"
    case groq = "groq"
    case custom = "custom"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .openAI: return "OpenAI"
        case .siliconFlow: return "硅基流动"
        case .groq: return "Groq"
        case .custom: return "自定义"
        }
    }

    public var defaultBaseURL: String {
        switch self {
        case .openAI: return "https://api.openai.com/v1"
        case .siliconFlow: return "https://api.siliconflow.cn/v1"
        case .groq: return "https://api.groq.com/openai/v1"
        case .custom: return "https://api.openai.com/v1"
        }
    }

    public var defaultModel: String {
        switch self {
        case .openAI: return "gpt-4o-mini-transcribe"
        case .siliconFlow: return "FunAudioLLM/SenseVoiceSmall"
        case .groq: return "whisper-large-v3-turbo"
        case .custom: return "whisper-1"
        }
    }

    public var suggestedModels: [String] {
        switch self {
        case .openAI:
            return ["gpt-4o-mini-transcribe", "gpt-4o-transcribe", "whisper-1"]
        case .siliconFlow:
            return ["FunAudioLLM/SenseVoiceSmall", "TeleAI/TeleSpeechASR"]
        case .groq:
            return ["whisper-large-v3-turbo", "whisper-large-v3"]
        case .custom:
            return ["whisper-1", "gpt-4o-mini-transcribe"]
        }
    }
}

public enum LLMProviderPreset: String, Codable, CaseIterable, Identifiable, Sendable {
    case deepSeek = "deepseek"
    case openAI = "openai"
    case custom = "custom"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .deepSeek: return "DeepSeek"
        case .openAI: return "OpenAI"
        case .custom: return "自定义"
        }
    }

    public var defaultBaseURL: String {
        switch self {
        case .deepSeek: return "https://api.deepseek.com/v1"
        case .openAI: return "https://api.openai.com/v1"
        case .custom: return "https://api.openai.com/v1"
        }
    }

    public var defaultModel: String {
        switch self {
        case .deepSeek: return "deepseek-chat"
        case .openAI: return "gpt-4o-mini"
        case .custom: return "gpt-4o-mini"
        }
    }
}

// MARK: - Touch UI Modes & States

public enum TouchScaleMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case standard = "standard"
    case comfortable = "comfortable"
    case largeTouch = "large_touch"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .standard: return "紧凑"
        case .comfortable: return "标准"
        case .largeTouch: return "大号"
        }
    }

    public var factor: CGFloat {
        switch self {
        case .standard: return 1.0
        case .comfortable: return 1.12
        case .largeTouch: return 1.25
        }
    }
}

public enum CapsuleVisualState: Equatable, Sendable {
    case idleOrb
    case expandedPod
}

public enum PodTab: String, CaseIterable, Identifiable, Sendable {
    case voice = "voice"
    case askAI = "ask_ai"
    case keystrip = "keystrip"
    case snippets = "snippets"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .voice: return "听写"
        case .askAI: return "问 AI"
        case .keystrip: return "快捷键"
        case .snippets: return "短语"
        }
    }

    public var systemImage: String {
        switch self {
        case .voice: return "waveform"
        case .askAI: return "sparkles"
        case .keystrip: return "command.square"
        case .snippets: return "bookmark"
        }
    }
}

public enum DraftInteractionMode: String, CaseIterable, Identifiable, Sendable {
    case streamPreview = "preview"
    case clauseCapsules = "clauses"
    case manualTextEdit = "manual"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .streamPreview: return "全文"
        case .clauseCapsules: return "分句"
        case .manualTextEdit: return "编辑"
        }
    }
}

public enum KeystripCategory: String, CaseIterable, Identifiable, Sendable {
    case editing = "editing"
    case navigation = "navigation"
    case symbols = "symbols"
    case windowAndTouch = "window_touch"
    case systemAndDev = "system_dev"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .editing: return "编辑"
        case .navigation: return "导航"
        case .symbols: return "符号"
        case .windowAndTouch: return "窗口"
        case .systemAndDev: return "系统"
        }
    }
}

public enum RecordingPurpose: Equatable, Sendable {
    case idle
    case dictateNew                        // 全新听写正文
    case dictateAppend                     // 在现有草稿末尾继续补说
    case dictateReplaceClause(index: Int)  // 分句胶囊：仅重录替换选中的单句
    case voiceEdit                         // 显式语音指令改全文
    case voiceEditClause(index: Int)       // 分句胶囊：仅用语音指令改选中的单句
    case voiceAskAI                        // 语音向 AI 提问 / 解读选中内容
    case voiceMacCommand                   // 显式语音操控 Mac (打开应用/分屏/音量/网页/快捷键)

    public var isRecording: Bool {
        self != .idle
    }

    public var isInstructionLike: Bool {
        switch self {
        case .voiceEdit, .voiceEditClause, .voiceAskAI, .voiceMacCommand:
            return true
        case .idle, .dictateNew, .dictateAppend, .dictateReplaceClause:
            return false
        }
    }

    public var statusTitle: String {
        switch self {
        case .idle: return "就绪"
        case .dictateNew: return "正在听写"
        case .dictateAppend: return "补充听写"
        case .dictateReplaceClause(let idx): return "重录第 \(idx + 1) 句"
        case .voiceEdit: return "请说出修改要求"
        case .voiceEditClause(let idx): return "请说第 \(idx + 1) 句的修改要求"
        case .voiceAskAI: return "请说出问题"
        case .voiceMacCommand: return "请说出 Mac 指令"
        }
    }
}

// MARK: - Clause Touch Capsule Splitter & Rebuilder

public struct DraftClause: Identifiable, Equatable, Sendable {
    public let index: Int
    public let text: String

    public var id: Int { index }

    public init(index: Int, text: String) {
        self.index = index
        self.text = text
    }
}

/// Splits multi-sentence CJK & English drafts into finger-friendly clause capsules
/// (keeping trailing punctuation attached to each clause!) so touch users can delete, reorder,
/// re-dictate, or voice-edit a single clause without tiny cursor dragging.
public enum DraftClauseSplitter {
    private static let delimiters: Set<Character> = [
        "。", "！", "？", "；", "，", "\n",
        "!", "?", ";", ","
    ]

    public static func split(_ text: String) -> [DraftClause] {
        guard !text.isEmpty else { return [] }
        var rawPieces: [String] = []
        var buffer = ""
        let chars = Array(text)
        var i = 0

        while i < chars.count {
            let ch = chars[i]
            buffer.append(ch)

            var shouldSplit = false
            if delimiters.contains(ch) {
                // Avoid splitting inside numeric thousands like `1,000`
                if ch == "," && i > 0 && i + 1 < chars.count && chars[i - 1].isNumber && chars[i + 1].isNumber {
                    shouldSplit = false
                } else {
                    shouldSplit = true
                }
            } else if ch == "." {
                // Split on English period `. ` or end-of-string period, avoiding `3.14` or `api.openai.com`
                let prevIsDigit = (i > 0 && chars[i - 1].isNumber)
                let nextIsSpaceOrEnd = (i + 1 == chars.count) || chars[i + 1].isWhitespace || chars[i + 1].isNewline
                if !prevIsDigit && nextIsSpaceOrEnd {
                    // Consume a single trailing space so rejoining stays lossless
                    if i + 1 < chars.count && chars[i + 1] == " " {
                        buffer.append(" ")
                        i += 1
                    }
                    shouldSplit = true
                }
            }

            if shouldSplit {
                if buffer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    if !rawPieces.isEmpty { rawPieces[rawPieces.count - 1].append(buffer) }
                } else {
                    rawPieces.append(buffer)
                }
                buffer = ""
            }
            i += 1
        }

        if !buffer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            rawPieces.append(buffer)
        }

        return rawPieces.enumerated().map { idx, piece in
            DraftClause(index: idx, text: piece)
        }
    }

    public static func rebuild(_ clauses: [DraftClause]) -> String {
        var out = ""
        for clause in clauses {
            if out.isEmpty {
                out = clause.text
            } else if let last = out.last, let first = clause.text.first,
                      !last.isWhitespace && !last.isNewline,
                      last.isASCII && (last.isLetter || last.isNumber || last == "." || last == "," || last == "!" || last == "?" || last == ";"),
                      first.isASCII && (first.isLetter || first.isNumber) {
                out += " " + clause.text
            } else {
                out += clause.text
            }
        }
        return out
    }

    public static func deleteClause(in text: String, at index: Int) -> String {
        var clauses = split(text)
        guard index >= 0 && index < clauses.count else { return text }
        clauses.remove(at: index)
        return rebuild(clauses)
    }

    public static func replaceClause(in text: String, at index: Int, with replacement: String) -> String {
        var clauses = split(text)
        guard index >= 0 && index < clauses.count else { return text }
        let oldText = clauses[index].text
        var newPiece = replacement.trimmingCharacters(in: .whitespacesAndNewlines)

        // Whitespace belongs to the layout, including a newline after a spoken period.
        let trailing = oldText.reversed().prefix(while: \.isWhitespace)
        if let oldLast = oldText.dropLast(trailing.count).last,
           delimiters.contains(oldLast) || oldLast == ".",
           let newLast = newPiece.last, !delimiters.contains(newLast) && newLast != "." {
            newPiece.append(oldLast)
        }
        newPiece.append(contentsOf: trailing.reversed())
        clauses[index] = DraftClause(index: index, text: newPiece)
        return rebuild(clauses)
    }

    public static func moveClause(in text: String, from index: Int, offset: Int) -> String {
        var clauses = split(text)
        let target = index + offset
        guard index >= 0 && index < clauses.count,
              target >= 0 && target < clauses.count else {
            return text
        }
        clauses.swapAt(index, target)
        return rebuild(clauses)
    }
}

// MARK: - Deterministic Voice Homophone / Alias Replacement Rules

public struct VoiceReplacementRule: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var trigger: String
    public var replacement: String
    public var isEnabled: Bool

    public init(id: UUID = UUID(), trigger: String, replacement: String, isEnabled: Bool = true) {
        self.id = id
        self.trigger = trigger
        self.replacement = replacement
        self.isEnabled = isEnabled
    }

    public static let defaults: [VoiceReplacementRule] = [
        VoiceReplacementRule(trigger: "滴普西克", replacement: "DeepSeek"),
        VoiceReplacementRule(trigger: "欧喷AI", replacement: "OpenAI"),
        VoiceReplacementRule(trigger: "斯威夫特UI", replacement: "SwiftUI")
    ]
}

public enum VoiceReplacementEngine {
    public static func apply(_ rules: [VoiceReplacementRule], to input: String) -> String {
        guard !input.isEmpty else { return input }
        let activeRules = rules
            .filter { $0.isEnabled && !$0.trigger.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .sorted { $0.trigger.count > $1.trigger.count }

        guard !activeRules.isEmpty else { return input }
        var output = input
        for rule in activeRules {
            let needle = rule.trigger.trimmingCharacters(in: .whitespacesAndNewlines)
            output = output.replacingOccurrences(of: needle, with: rule.replacement, options: [.caseInsensitive])
        }
        return output
    }
}

// MARK: - App-Aware Smart Profiles & Quick AI Edit Actions

public enum AppContextCategory: String, Sendable {
    case terminal
    case codeOrAIIDE
    case messenger
    case general

    public var badgeLabel: String {
        switch self {
        case .terminal: return "终端模式"
        case .codeOrAIIDE: return "开发/AI模式"
        case .messenger: return "聊天模式"
        case .general: return "通用模式"
        }
    }
}

public enum QuickEditPreset: String, CaseIterable, Identifiable, Sendable {
    case cleanSpeech = "clean_speech"
    case aiCodingPrompt = "ai_coding_prompt"
    case shellOrCode = "shell_or_code"
    case politeFormal = "polite_formal"
    case casualChat = "casual_chat"
    case concise = "concise"
    case bulletList = "bullet_list"
    case translateToggle = "translate_toggle"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .cleanSpeech: return "去口癖"
        case .aiCodingPrompt: return "优化提示词"
        case .shellOrCode: return "转命令"
        case .politeFormal: return "正式"
        case .casualChat: return "口语化"
        case .concise: return "精简"
        case .bulletList: return "分点"
        case .translateToggle: return "中英互译"
        }
    }

    public var instructionPrompt: String {
        switch self {
        case .cleanSpeech:
            return "去除嗯、啊、那个、就是说等口语赘词，修正同音错别字并加上自然准确的标点符号，保持原意和原本语言风格不变。"
        case .aiCodingPrompt:
            return "将用户的口语化需求整理为清晰、结构化、无歧义的高质量 AI 编程/助手 Prompt 指令，保留全部关键约束与技术细节。"
        case .shellOrCode:
            return "将口述需求直接转换为对应的 macOS zsh 终端命令或代码片段，只输出可直接执行的命令或代码本身，不要包裹解释或 Markdown 反引号。"
        case .politeFormal:
            return "改写为得体、专业、礼貌的书面/商务表达，保持核心信息完整。"
        case .casualChat:
            return "改写为自然亲切、适合即时通讯聊天的简短口语表达，去除生硬书面腔。"
        case .concise:
            return "大幅精简文本，删除废话和重复表达，保留最核心的意思，做到言简意赅。"
        case .bulletList:
            return "将内容整理为结构清晰的分点条目清单（使用 - 列表），层次分明。"
        case .translateToggle:
            return "如果原文主要是中文则翻译为地道自然的英文；如果原文主要是英文或其他外语则翻译为自然流畅的中文。"
        }
    }

    /// Orders built-in presets dynamically based on the active target application!
    public static func ordered(for category: AppContextCategory) -> [QuickEditPreset] {
        switch category {
        case .terminal:
            return [.shellOrCode, .cleanSpeech, .translateToggle, .concise, .aiCodingPrompt]
        case .codeOrAIIDE:
            return [.aiCodingPrompt, .cleanSpeech, .shellOrCode, .bulletList, .translateToggle, .concise]
        case .messenger:
            return [.cleanSpeech, .casualChat, .politeFormal, .concise, .translateToggle, .bulletList]
        case .general:
            return [.cleanSpeech, .politeFormal, .concise, .bulletList, .translateToggle, .aiCodingPrompt, .shellOrCode]
        }
    }
}

public struct CustomQuickAction: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var label: String
    public var prompt: String

    public init(id: UUID = UUID(), label: String, prompt: String) {
        self.id = id
        self.label = label
        self.prompt = prompt
    }
}

public struct QuickSnippet: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var title: String
    public var content: String
    public var autoReturn: Bool

    public init(id: UUID = UUID(), title: String, content: String, autoReturn: Bool = false) {
        self.id = id
        self.title = title
        self.content = content
        self.autoReturn = autoReturn
    }

    public static let defaults: [QuickSnippet] = [
        QuickSnippet(title: "继续执行", content: "请继续完善并检查所有边界情况。", autoReturn: true),
        QuickSnippet(title: "代码审查", content: "请仔细 review 当前改动，排查潜在 bug 与并发问题。", autoReturn: true),
        QuickSnippet(title: "礼貌确认", content: "收到，没问题，我们按这个方案推进。", autoReturn: false),
        QuickSnippet(title: "稍后回复", content: "我现在在用触控设备，稍后详细回复你。", autoReturn: false)
    ]
}

// MARK: - AI Q&A Conversation Entry

public struct AIExchangeItem: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let question: String
    public let contextSnippet: String?
    public var answer: String
    public let createdAt: Date

    public init(id: UUID = UUID(), question: String, contextSnippet: String?, answer: String, createdAt: Date = Date()) {
        self.id = id
        self.question = question
        self.contextSnippet = contextSnippet
        self.answer = answer
        self.createdAt = createdAt
    }
}

// MARK: - Versioned Draft History Stack

public struct DraftSnapshot: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let text: String
    public let label: String
    public let createdAt: Date

    public init(id: UUID = UUID(), text: String, label: String, createdAt: Date = Date()) {
        self.id = id
        self.text = text
        self.label = label
        self.createdAt = createdAt
    }
}

public struct DraftHistoryStack: Equatable, Sendable {
    public private(set) var snapshots: [DraftSnapshot] = []
    public private(set) var currentIndex: Int = -1

    public init() {}

    public var currentText: String {
        guard currentIndex >= 0, currentIndex < snapshots.count else { return "" }
        return snapshots[currentIndex].text
    }

    public var currentSnapshot: DraftSnapshot? {
        guard currentIndex >= 0, currentIndex < snapshots.count else { return nil }
        return snapshots[currentIndex]
    }

    public var canUndo: Bool {
        currentIndex > 0
    }

    public var canRedo: Bool {
        currentIndex >= 0 && currentIndex < snapshots.count - 1
    }

    public var versionBadge: String? {
        guard snapshots.count > 1 else { return nil }
        return "v\(currentIndex + 1)/\(snapshots.count)"
    }

    public mutating func record(_ text: String, label: String) {
        let trimmed = text.trimmingCharacters(in: .newlines)
        guard !trimmed.isEmpty else {
            return
        }
        if let current = currentSnapshot, current.text == text {
            return
        }
        if currentIndex < snapshots.count - 1 {
            snapshots = Array(snapshots.prefix(currentIndex + 1))
        }
        snapshots.append(DraftSnapshot(text: text, label: label))
        if snapshots.count > 25 {
            snapshots.removeFirst(snapshots.count - 25)
        }
        currentIndex = snapshots.count - 1
    }

    @discardableResult
    public mutating func undo() -> DraftSnapshot? {
        guard canUndo else { return nil }
        currentIndex -= 1
        return currentSnapshot
    }

    @discardableResult
    public mutating func redo() -> DraftSnapshot? {
        guard canRedo else { return nil }
        currentIndex += 1
        return currentSnapshot
    }

    public mutating func clear() {
        snapshots.removeAll()
        currentIndex = -1
    }
}

// MARK: - Target App, Window Tiling & Mac Command Models

public enum WindowTileLayout: String, Codable, CaseIterable, Identifiable, Sendable {
    case leftHalf = "left_half"
    case rightHalf = "right_half"
    case topHalf = "top_half"
    case bottomHalf = "bottom_half"
    case maximize = "maximize"
    case center75 = "center_75"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .leftHalf: return "左半屏"
        case .rightHalf: return "右半屏"
        case .topHalf: return "上半屏"
        case .bottomHalf: return "下半屏"
        case .maximize: return "铺满"
        case .center75: return "居中"
        }
    }

    /// Computes target window frame in AX screen coordinates (top-left origin!) from NSScreen coordinates (bottom-left origin!).
    public func targetAXFrame(forVisibleFrame visible: CGRect, primaryScreenHeight: CGFloat) -> CGRect {
        let nsRect: CGRect
        switch self {
        case .leftHalf:
            nsRect = CGRect(x: visible.minX, y: visible.minY, width: floor(visible.width / 2), height: visible.height)
        case .rightHalf:
            let half = floor(visible.width / 2)
            nsRect = CGRect(x: visible.minX + half, y: visible.minY, width: visible.width - half, height: visible.height)
        case .topHalf:
            let half = floor(visible.height / 2)
            nsRect = CGRect(x: visible.minX, y: visible.minY + (visible.height - half), width: visible.width, height: half)
        case .bottomHalf:
            let half = floor(visible.height / 2)
            nsRect = CGRect(x: visible.minX, y: visible.minY, width: visible.width, height: half)
        case .maximize:
            nsRect = visible
        case .center75:
            let w = round(visible.width * 0.76)
            let h = round(visible.height * 0.80)
            nsRect = CGRect(
                x: round(visible.midX - w / 2),
                y: round(visible.midY - h / 2),
                width: w,
                height: h
            )
        }
        // Convert Cocoa bottom-left Y to Accessibility CG global top-left Y:
        let axY = primaryScreenHeight - nsRect.maxY
        return CGRect(x: nsRect.origin.x, y: axY, width: nsRect.width, height: nsRect.height)
    }
}

public struct TrackedAppInfo: Identifiable, Equatable {
    public let pid: pid_t
    public let bundleIdentifier: String
    public let name: String
    public let icon: NSImage?

    public var id: pid_t { pid }

    public init(pid: pid_t, bundleIdentifier: String, name: String, icon: NSImage?) {
        self.pid = pid
        self.bundleIdentifier = bundleIdentifier
        self.name = name
        self.icon = icon
    }

    public var contextCategory: AppContextCategory {
        let lowerBundle = bundleIdentifier.lowercased()
        let lowerName = name.lowercased()

        let terminalBundles: Set<String> = [
            "com.apple.terminal", "com.googlecode.iterm2", "dev.warp.warp-stable",
            "net.kovidgoyal.kitty", "com.mitchellh.ghostty", "co.zeit.hyper"
        ]
        if terminalBundles.contains(lowerBundle) || lowerName.contains("terminal") || lowerName.contains("iterm") {
            return .terminal
        }

        let ideKeywords = ["vscode", "code", "cursor", "xcode", "zed", "jetbrains", "intellij", "pycharm", "webstorm", "antigravity", "codex", "windsurf"]
        if ideKeywords.contains(where: { lowerBundle.contains($0) || lowerName.contains($0) }) {
            return .codeOrAIIDE
        }

        let chatKeywords = ["wechat", "xinwechat", "tencent.xin", "telegram", "slack", "discord", "lark", "feishu", "mobilesms", "whatsapp", "qq"]
        if chatKeywords.contains(where: { lowerBundle.contains($0) || lowerName.contains($0) }) {
            return .messenger
        }

        return .general
    }

    public var isTerminalLike: Bool {
        contextCategory == .terminal
    }

    public static func == (lhs: TrackedAppInfo, rhs: TrackedAppInfo) -> Bool {
        lhs.pid == rhs.pid && lhs.bundleIdentifier == rhs.bundleIdentifier
    }
}

public enum VoiceMacAction: Codable, Equatable, Sendable {
    case openApplication(name: String)
    case openURL(url: String)
    case webSearch(query: String)
    case sendShortcut(key: String, modifiers: [String])
    case systemAction(name: String)
    case tileWindow(layout: WindowTileLayout)
    case adjustVolume(delta: Int) // e.g., +15, -15, or 0 for toggle mute
    case scrollVertical(deltaY: Int32)
    case insertText(text: String, pressReturn: Bool)
}
