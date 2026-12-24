import Foundation

/// Prompt & streaming agent orchestrating:
/// 1) Voice-driven interactive draft editing (full draft or single targeted clause!)
/// 2) Lightweight post-dictation speech cleanup
/// 3) Floating Voice Q&A / Screen Selection Reader (`Ask AI`)
/// 4) Natural-language Mac interaction command parsing (including window tiling & volume)
public struct VoiceEditAgent: Sendable {
    public let client: OpenAICompatibleSSEClient

    public init(client: OpenAICompatibleSSEClient) {
        self.client = client
    }

    public func streamEditDraft(
        currentDraft: String,
        voiceInstruction: String,
        targetAppName: String?,
        isTerminalTarget: Bool,
        vocabularyTerms: [String]
    ) -> AsyncThrowingStream<String, Error> {
        let vocabLine = vocabularyTerms.isEmpty
            ? ""
            : "\n用户专属术语词表（注意保持拼写准确）：\(vocabularyTerms.joined(separator: "、"))。"
        let appContextLine: String
        if let targetAppName, !targetAppName.isEmpty {
            let terminalHint = isTerminalTarget ? "（这是一个终端/命令行应用，若用户要求生成命令请只输出纯命令本身，不要包含 ``` 代码块符号）" : ""
            appContextLine = "\n当前即将输入的目标应用：\(targetAppName)\(terminalHint)。"
        } else {
            appContextLine = ""
        }

        let trimmedDraft = currentDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let messages: [ChatMessage]

        if trimmedDraft.isEmpty {
            let systemPrompt = """
            你是 macOS 快捷语音输入助手 FlickHalo 的文本生成引擎。\(appContextLine)\(vocabLine)
            用户会通过语音口述想要生成或输入的内容要求。
            严格规则：
            1. 只直接输出最终可粘贴进输入框的正文内容本身！
            2. 绝对不要输出“好的”、“这是为您生成的…”、“修改如下：”等任何寒暄、前缀、后缀或解释。
            3. 除非用户明确要求 Markdown 代码块，否则不要在外层套 ``` 符号。
            """
            messages = [
                ChatMessage(role: "system", content: systemPrompt),
                ChatMessage(role: "user", content: "用户语音要求：\(voiceInstruction)")
            ]
        } else {
            let systemPrompt = """
            你是 macOS 快捷语音输入助手 FlickHalo 的实时语音改稿引擎。\(appContextLine)\(vocabLine)
            用户正在编辑一段待输入的草稿，并通过语音下达了修改指令。
            严格规则：
            1. 严格按照【修改指令】对【当前草稿】进行修改、润色、增删、改写语气或翻译。
            2. 只输出修改后的完整最终正文！
            3. 绝对不要输出“好的”、“已修改：”等任何额外解释、引号包裹或多余寒暄；未被指令要求修改的部分应忠实保留原意。
            """
            let userContent = """
            <current_draft>
            \(trimmedDraft)
            </current_draft>

            <voice_edit_instruction>
            \(voiceInstruction)
            </voice_edit_instruction>
            """
            messages = [
                ChatMessage(role: "system", content: systemPrompt),
                ChatMessage(role: "user", content: userContent)
            ]
        }

        return client.streamChat(messages: messages, temperature: 0.2)
    }

    /// Rewrites ONLY a single selected clause within a longer draft, preserving coherence with surrounding context.
    public func streamEditSingleClause(
        fullDraft: String,
        targetClause: String,
        voiceInstruction: String,
        vocabularyTerms: [String]
    ) -> AsyncThrowingStream<String, Error> {
        let vocabLine = vocabularyTerms.isEmpty
            ? ""
            : "\n用户专属术语词表：\(vocabularyTerms.joined(separator: "、"))。"
        let systemPrompt = """
        你是局部单句改写引擎。用户选中了整段草稿中的【目标分句】，并口述了修改指令。\(vocabLine)
        严格规则：
        1. 参考全文语境，仅针对【目标分句】按指令改写；
        2. 只输出替换该【目标分句】的新分句文本本身！绝对不要输出整段全文，也不要输出任何解释或前缀！
        """
        let userContent = """
        <full_context>
        \(fullDraft)
        </full_context>

        <target_clause>
        \(targetClause)
        </target_clause>

        <edit_instruction>
        \(voiceInstruction)
        </edit_instruction>
        """
        return client.streamChat(
            messages: [
                ChatMessage(role: "system", content: systemPrompt),
                ChatMessage(role: "user", content: userContent)
            ],
            temperature: 0.2
        )
    }

    public func streamAutoPolish(
        rawTranscript: String,
        targetAppName: String?,
        vocabularyTerms: [String]
    ) -> AsyncThrowingStream<String, Error> {
        let vocabLine = vocabularyTerms.isEmpty
            ? ""
            : "\n专属词汇优先校正为：\(vocabularyTerms.joined(separator: "、"))。"
        let systemPrompt = """
        你是语音输入轻度纠错器。请对用户的语音识别原稿做最小限度的清理：\(vocabLine)
        1. 删除明显的口语停顿废词（如“嗯”、“啊”、“呃”、“那个那个”）和口吃重复字词；
        2. 修正明显的语音识别同音错字，并补全自然的标点符号；
        3. 绝对不要改写用户的句式、语气或扩写内容；
        4. 只输出清理后的纯文本本身，不要添加任何解释。
        """
        let messages = [
            ChatMessage(role: "system", content: systemPrompt),
            ChatMessage(role: "user", content: rawTranscript)
        ]
        return client.streamChat(messages: messages, temperature: 0.1)
    }

    /// Streams an interactive Q&A answer inside the floating Ask-AI tab without modifying target app input.
    public func streamAskAI(
        question: String,
        referenceContext: String?,
        targetAppName: String?
    ) -> AsyncThrowingStream<String, Error> {
        let appNote = (targetAppName?.isEmpty == false) ? "（用户当前正在使用应用：\(targetAppName!)）" : ""
        let systemPrompt = """
        你是 macOS 触控悬浮语音助手 FlickHalo 内置的随身 AI 助手。\(appNote)
        回答准则：简洁清晰、直击重点，方便用户在悬浮小窗中快速阅读或一键采纳上屏。
        """
        let userContent: String
        if let ctx = referenceContext?.trimmingCharacters(in: .whitespacesAndNewlines), !ctx.isEmpty {
            userContent = """
            <reference_text>
            \(ctx)
            </reference_text>

            用户问题/指令：\(question)
            """
        } else {
            userContent = question
        }
        return client.streamChat(
            messages: [
                ChatMessage(role: "system", content: systemPrompt),
                ChatMessage(role: "user", content: userContent)
            ],
            temperature: 0.35
        )
    }

    /// Parses a natural-language Mac control instruction into a structured `VoiceMacAction`.
    public func parseMacCommand(
        instruction: String,
        frontmostAppName: String?
    ) async throws -> VoiceMacAction {
        let systemPrompt = """
        你是 macOS 语音控制指令解析器。请将用户的口述操作解析为单个 JSON 对象（不要输出 Markdown ```json 标记，只输出纯 JSON）。
        当前前台应用：\(frontmostAppName ?? "未知")。

        支持的 JSON 格式（七选一）：
        1. 打开或切换应用：{"type":"open_app","name":"Safari"}
        2. 打开网址：{"type":"open_url","url":"https://github.com"}
        3. 网页搜索：{"type":"web_search","query":"Swift NSPanel tutorial"}
        4. 发送快捷键：{"type":"shortcut","key":"c","modifiers":["cmd"]}
           - key 支持单字符(a-z,0-9)或特殊键: return, backspace, escape, tab, space, up, down, left, right
           - modifiers 数组元素支持: cmd, shift, opt, ctrl
        5. 窗口分屏布局：{"type":"tile_window","layout":"left_half"}
           - layout 支持: left_half (左半屏), right_half (右半屏), top_half (上半屏), bottom_half (下半屏), maximize (最大化/铺满), center_75 (居中)
        6. 音量控制：{"type":"volume","delta":15}
           - delta: 正数调大(如 15), 负数调小(如 -15), 0 表示静音切换
        7. 系统动作：{"type":"system","name":"mission_control"}
           - name 支持: mission_control (调度中心), show_desktop (显示桌面), screenshot_interactive (区域截图), close_window (关闭窗口), switch_prev_app (切回上一个应用)
        """
        let raw = try await client.completeChat(
            messages: [
                ChatMessage(role: "system", content: systemPrompt),
                ChatMessage(role: "user", content: instruction)
            ],
            temperature: 0,
            maxTokens: 150
        )

        return try Self.decodeMacActionJSON(raw)
    }

    public static func decodeMacActionJSON(_ raw: String) throws -> VoiceMacAction {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("```") {
            let lines = cleaned.components(separatedBy: .newlines)
                .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("```") }
            cleaned = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let firstBrace = cleaned.firstIndex(of: "{"),
           let lastBrace = cleaned.lastIndex(of: "}") {
            cleaned = String(cleaned[firstBrace...lastBrace])
        }

        guard let data = cleaned.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = obj["type"] as? String else {
            throw MacCommandParseError.unrecognizedResponse(raw)
        }

        switch type {
        case "open_app":
            let name = (obj["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !name.isEmpty else { throw MacCommandParseError.unrecognizedResponse(raw) }
            return .openApplication(name: name)
        case "open_url":
            var url = (obj["url"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !url.isEmpty && !url.contains("://") {
                url = "https://\(url)"
            }
            guard !url.isEmpty else { throw MacCommandParseError.unrecognizedResponse(raw) }
            return .openURL(url: url)
        case "web_search":
            let query = (obj["query"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !query.isEmpty else { throw MacCommandParseError.unrecognizedResponse(raw) }
            return .webSearch(query: query)
        case "shortcut":
            let key = (obj["key"] as? String)?.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let mods = (obj["modifiers"] as? [String])?.map { $0.lowercased() } ?? []
            guard !key.isEmpty else { throw MacCommandParseError.unrecognizedResponse(raw) }
            return .sendShortcut(key: key, modifiers: mods)
        case "tile_window":
            let layoutRaw = (obj["layout"] as? String)?.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard let layout = WindowTileLayout(rawValue: layoutRaw) else {
                throw MacCommandParseError.unrecognizedResponse(raw)
            }
            return .tileWindow(layout: layout)
        case "volume":
            let delta = (obj["delta"] as? Int) ?? 0
            return .adjustVolume(delta: delta)
        case "system":
            let name = (obj["name"] as? String)?.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !name.isEmpty else { throw MacCommandParseError.unrecognizedResponse(raw) }
            return .systemAction(name: name)
        default:
            throw MacCommandParseError.unrecognizedResponse(raw)
        }
    }
}

public enum MacCommandParseError: LocalizedError {
    case unrecognizedResponse(String)

    public var errorDescription: String? {
        switch self {
        case .unrecognizedResponse(let raw):
            return "未能解析该 Mac 操作指令（\(raw.prefix(60))）"
        }
    }
}
