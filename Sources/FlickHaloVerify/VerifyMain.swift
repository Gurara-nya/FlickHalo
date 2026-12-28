import AppKit
import Foundation
import FlickHaloKit

@main
enum VerifyMain {
    static func main() async {
        var passed = 0
        var failed = 0

        func check(_ condition: @autoclosure () -> Bool, _ name: String) {
            if condition() {
                passed += 1
                print("  [PASS] \(name)")
            } else {
                failed += 1
                print("  [FAIL] \(name)")
            }
        }

        print("==> Running FlickHalo Comprehensive Verification Suite...")

        // 1. DraftHistoryStack tests
        var stack = DraftHistoryStack()
        check(stack.currentText.isEmpty && !stack.canUndo && !stack.canRedo, "Empty history stack initial state")
        stack.record("明天三点开会", label: "初次听写")
        stack.record("明天下午4:30开会", label: "语音改稿")
        stack.record("您好，明天下午4:30我们将召开会议。", label: "正式语气")
        check(stack.versionBadge == "v3/3", "History version badge v3/3")
        check(stack.canUndo && !stack.canRedo, "Can undo at latest snapshot")
        _ = stack.undo()
        check(stack.currentText == "明天下午4:30开会" && stack.versionBadge == "v2/3", "Undo restores v2")
        check(stack.canRedo, "Can redo after undo")
        stack.record("Hi, meeting at 4:30 PM tomorrow.", label: "中英互译")
        check(stack.versionBadge == "v3/3" && !stack.canRedo, "New edit truncates old redo branch")
        _ = stack.undo()
        _ = stack.redo()
        check(stack.currentText == "Hi, meeting at 4:30 PM tomorrow.", "Redo restores latest branch")

        // 2. DraftClauseSplitter (Clause Touch Capsules) tests
        let sampleDraft = "明天下午三点，跟张总开会。讨论 1,200 万预算！"
        let clauses = DraftClauseSplitter.split(sampleDraft)
        check(clauses.count == 3, "Clause splitter splits CJK clauses while preserving 1,200 number")
        check(clauses[0].text == "明天下午三点，", "Clause #1 retains trailing comma")
        check(clauses[1].text == "跟张总开会。", "Clause #2 retains trailing period")
        check(clauses[2].text == "讨论 1,200 万预算！", "Clause #3 retains numeric comma and exclamation")

        let replacedClauseDraft = DraftClauseSplitter.replaceClause(in: sampleDraft, at: 1, with: "和王经理电话沟通")
        check(
            replacedClauseDraft == "明天下午三点，和王经理电话沟通。讨论 1,200 万预算！",
            "Single-clause replacement preserves trailing punctuation seamlessly"
        )

        let deletedClauseDraft = DraftClauseSplitter.deleteClause(in: sampleDraft, at: 0)
        check(
            deletedClauseDraft == "跟张总开会。讨论 1,200 万预算！",
            "Single-clause deletion rebuilds clean draft"
        )

        let movedClauseDraft = DraftClauseSplitter.moveClause(in: "第一句。第二句。", from: 0, offset: 1)
        check(movedClauseDraft == "第二句。第一句。", "Clause reordering swaps clauses cleanly")

        let englishClauses = DraftClauseSplitter.split("Version 3.14 is ready. Ship it now!")
        check(englishClauses.count == 2, "English clause splitter avoids splitting inside decimal 3.14")

        let paragraphs = "下午开会。\n记得带电脑。"
        check(DraftClauseSplitter.split(paragraphs).map(\.text) == ["下午开会。\n", "记得带电脑。"],
              "A newline after punctuation does not create a blank touch target")
        check(DraftClauseSplitter.replaceClause(in: paragraphs, at: 0, with: "明天开会") == "明天开会。\n记得带电脑。",
              "Replacing a paragraph preserves punctuation and the line break")
        // 3. VoiceReplacementEngine (0ms Homophone & Alias Dictionary)
        let rules = [
            VoiceReplacementRule(trigger: "我的邮箱", replacement: "personal@example.org"),
            VoiceReplacementRule(trigger: "我的工作邮箱", replacement: "work@example.org"),
            VoiceReplacementRule(trigger: "滴普西克", replacement: "DeepSeek"),
            VoiceReplacementRule(trigger: "已禁用词", replacement: "WRONG", isEnabled: false)
        ]
        let replacedText = VoiceReplacementEngine.apply(rules, to: "请用滴普西克发到我的工作邮箱和我的邮箱，忽略已禁用词")
        check(
            replacedText == "请用DeepSeek发到work@example.org和personal@example.org，忽略已禁用词",
            "VoiceReplacementEngine applies longest-trigger-first and respects isEnabled"
        )

        // 4. WhisperHallucinationFilter & Speech Energy Gating
        let silentSummary = AudioCaptureSummary(pcm16Data: Data(), totalDurationSeconds: 2.0, voicedDurationSeconds: 0.01, peakNormalizedRMS: 0.01)
        let voicedSummary = AudioCaptureSummary(pcm16Data: Data(), totalDurationSeconds: 2.5, voicedDurationSeconds: 1.4, peakNormalizedRMS: 0.35)
        check(!silentSummary.hasHumanSpeech, "Silence summary gated out before hitting cloud ASR")
        check(voicedSummary.hasHumanSpeech, "Voiced summary passes energy gate")
        check(
            WhisperHallucinationFilter.sanitize(transcript: "字幕由 Amara.org 社区提供", voicedDurationSeconds: 0.25, peakRMS: 0.04).isEmpty,
            "Whisper phantom watermark hallucination filtered out"
        )
        check(
            WhisperHallucinationFilter.sanitize(transcript: "把下午三点改成四点半", voicedDurationSeconds: 1.5, peakRMS: 0.28) == "把下午三点改成四点半",
            "Real speech preserved intact by hallucination filter"
        )

        // 5. App-Aware Context Profiles & Dynamic Quick Action Ordering
        let termApp = TrackedAppInfo(pid: 10, bundleIdentifier: "com.googlecode.iterm2", name: "iTerm2", icon: nil)
        let ideApp = TrackedAppInfo(pid: 11, bundleIdentifier: "com.cursor.ide", name: "Cursor", icon: nil)
        let chatApp = TrackedAppInfo(pid: 12, bundleIdentifier: "com.tencent.xinWeChat", name: "WeChat", icon: nil)
        check(
            termApp.contextCategory == .terminal && QuickEditPreset.ordered(for: termApp.contextCategory).first == .shellOrCode,
            "Terminal app prioritizes Shell command preset chip #1"
        )
        check(
            ideApp.contextCategory == .codeOrAIIDE && QuickEditPreset.ordered(for: ideApp.contextCategory).first == .aiCodingPrompt,
            "Code/AI IDE prioritizes AI Prompt optimizer chip #1"
        )
        check(
            chatApp.contextCategory == .messenger && QuickEditPreset.ordered(for: chatApp.contextCategory).contains(.casualChat),
            "Chat app detected as messenger context"
        )

        // 6. WindowTileLayout Cocoa -> Accessibility Coordinate Transformation
        let visible = CGRect(x: 0, y: 40, width: 1440, height: 835) // e.g. 900px screen with 25px menu bar + 40px Dock
        let leftAX = WindowTileLayout.leftHalf.targetAXFrame(forVisibleFrame: visible, primaryScreenHeight: 900)
        let rightAX = WindowTileLayout.rightHalf.targetAXFrame(forVisibleFrame: visible, primaryScreenHeight: 900)
        let topAX = WindowTileLayout.topHalf.targetAXFrame(forVisibleFrame: visible, primaryScreenHeight: 900)
        check(
            leftAX == CGRect(x: 0, y: 25, width: 720, height: 835) && rightAX == CGRect(x: 720, y: 25, width: 720, height: 835),
            "Left & Right half window tiling converts Cocoa bottom-left to AX top-left coordinates accurately"
        )
        check(
            topAX.origin.y == 25 && topAX.height == 417,
            "Top-half window tiling aligns directly beneath macOS menu bar"
        )

        // 7. OpenAI / DeepSeek / Multi-Cloud URL Normalization & SSE Parser
        check(
            OpenAICompatibleSSEClient.normalizeBaseV1URL("api.deepseek.com") == "https://api.deepseek.com/v1",
            "Normalize bare domain -> https://.../v1"
        )
        check(
            OpenAICompatibleSSEClient.normalizeBaseV1URL("https://api.deepseek.com/v1/") == "https://api.deepseek.com/v1",
            "Normalize trailing slash on /v1/"
        )
        check(
            OpenAICompatibleSSEClient.normalizeBaseV1URL("https://api.groq.com/openai/v1") == "https://api.groq.com/openai/v1",
            "Preserve nested provider version path (Groq /openai/v1)"
        )
        check(
            OpenAISpeechStreamSession.buildTranscriptionsRESTURL(from: "https://api.siliconflow.cn/v1")?.absoluteString
                == "https://api.siliconflow.cn/v1/audio/transcriptions",
            "Build SiliconFlow SenseVoice REST Transcriptions URL"
        )
        check(
            OpenAISpeechStreamSession.buildRealtimeWebSocketURL(from: "https://api.openai.com/v1")?.absoluteString
                == "wss://api.openai.com/v1/realtime?intent=transcription",
            "Build OpenAI Realtime WebSocket URL"
        )

        check(OpenAICompatibleSSEClient.parseSSELine(": keep-alive") == .ignore, "SSE comment ignored")
        check(OpenAICompatibleSSEClient.parseSSELine("data: [DONE]") == .done, "SSE [DONE] detected")
        check(
            OpenAICompatibleSSEClient.parseSSELine(#"data: {"choices":[{"delta":{"content":"你好，世界！"}}]}"#) == .delta("你好，世界！"),
            "SSE UTF-8 Chinese token delta parsed"
        )
        check(
            OpenAICompatibleSSEClient.parseSSELine(#"data: {"choices":[{"delta":{"reasoning_content":"思考中..."}}]}"#) == .reasoningTick,
            "SSE DeepSeek-R1 reasoning_content tick recognized"
        )
        let inProgressThink = OpenAICompatibleSSEClient.stripThinkBlocks("<think>正在思考")
        let completedThink = OpenAICompatibleSSEClient.stripThinkBlocks("<think>思考完毕</think>\n您好，明天见。")
        check(
            inProgressThink.visibleText.isEmpty && inProgressThink.isInsideThinkBlock && completedThink.visibleText == "您好，明天见。",
            "Reasoning <think> blocks stripped during and after streaming"
        )

        var realtime = RealtimeTranscript()
        realtime.commit("A")
        realtime.append("明天", to: "A")
        realtime.commit("B")
        realtime.complete("B", with: "开会。")
        check(realtime.text == "明天开会。" && realtime.finalText == nil, "An early completion must not truncate a pending turn")
        realtime.complete("A", with: "明天下午三点")
        realtime.complete("B", with: "开会。")
        check(realtime.finalText == "明天下午三点开会。", "Assemble delayed and repeated realtime finals in spoken order")

        // 8. Voice Mac Command JSON Decoder & Zero-Latency Local Matcher (including Tiling & Volume!)
        check(
            (try? VoiceEditAgent.decodeMacActionJSON("```json\n{\"type\":\"tile_window\",\"layout\":\"left_half\"}\n```")) == .tileWindow(layout: .leftHalf),
            "Decode tile_window JSON action"
        )
        check(
            (try? VoiceEditAgent.decodeMacActionJSON("{\"type\":\"volume\",\"delta\":-15}")) == .adjustVolume(delta: -15),
            "Decode volume JSON action"
        )
        check(
            MacActionExecutor.matchLocalVoiceCommand("打开终端。") == .openApplication(name: "终端"),
            "Local 0ms voice matcher: 打开终端"
        )
        check(
            MacActionExecutor.matchLocalVoiceCommand("窗口左半屏") == .tileWindow(layout: .leftHalf),
            "Local 0ms voice matcher: 窗口左半屏"
        )
        check(
            MacActionExecutor.matchLocalVoiceCommand("铺满全屏") == .tileWindow(layout: .maximize),
            "Local 0ms voice matcher: 铺满全屏"
        )
        check(
            MacActionExecutor.matchLocalVoiceCommand("音量调大！") == .adjustVolume(delta: 15),
            "Local 0ms voice matcher: 音量调大"
        )
        check(
            MacActionExecutor.matchLocalVoiceCommand("静音") == .adjustVolume(delta: 0),
            "Local 0ms voice matcher: 静音"
        )
        check(
            MacActionExecutor.matchLocalVoiceCommand("向下翻页") == .scrollVertical(deltaY: -360),
            "Local 0ms voice matcher: 向下翻页"
        )
        check(
            MacActionExecutor.matchLocalVoiceCommand("搜索 Swift 6 并发教程") == .webSearch(query: "swift 6 并发教程"),
            "Local 0ms voice matcher: 搜索关键词"
        )

        // 9. ScreenBoundsGeometry, NonActivatingPanel Contract & ClipboardSnapshot
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let expanded = ScreenBoundsGeometry.clampedFrame(
            for: CGSize(width: 460, height: 455),
            anchorCenter: CGPoint(x: 1425, y: 40),
            within: screen,
            margin: 12
        )
        check(
            expanded.maxX <= screen.maxX - 12 && expanded.minY >= screen.minY + 12,
            "Expanded pod clamped cleanly inside screen right/bottom edges"
        )

        let panelFocusContract = await MainActor.run { () -> Bool in
            let panel = NonActivatingPanel(contentRect: NSRect(x: 0, y: 0, width: 80, height: 80))
            let defaultSafe = (panel.canBecomeKey == false && panel.canBecomeMain == false)
            panel.allowKeyFocusTemporarily = true
            let manualAllowed = (panel.canBecomeKey == true && panel.canBecomeMain == false)
            panel.allowKeyFocusTemporarily = false
            return defaultSafe && manualAllowed && panel.canBecomeKey == false
        }
        check(panelFocusContract, "NonActivatingPanel toggles temporary manual-edit focus cleanly")

        let pasteboardRoundTrip = await MainActor.run { () -> Bool in
            let uniquePB = NSPasteboard.withUniqueName()
            uniquePB.clearContents()
            uniquePB.setString("OriginalUserClipboardPayload-42", forType: .string)
            let snapshot = ClipboardSnapshot.capture(from: uniquePB)
            uniquePB.clearContents()
            uniquePB.setString("TemporaryInjectedDraft", forType: .string)
            snapshot.restore(to: uniquePB)
            let restored = uniquePB.string(forType: .string)
            uniquePB.releaseGlobally()
            return restored == "OriginalUserClipboardPayload-42"
        }
        check(pasteboardRoundTrip, "ClipboardSnapshot preserves and restores original pasteboard intact")

        let scratch = NSPasteboard.withUniqueName()
        scratch.setString("原剪贴板", forType: .string)
        let backup = ClipboardSnapshot.capture(from: scratch)
        scratch.clearContents()
        scratch.setString("草稿", forType: .string)
        let beforeCopy = scratch.changeCount
        scratch.clearContents()
        scratch.setString("用户刚刚复制的文字", forType: .string)
        backup.restore(to: scratch, ifUnchangedSince: beforeCopy)
        check(scratch.string(forType: .string) == "用户刚刚复制的文字", "Restoring a draft swap preserves a newer clipboard edit")
        scratch.releaseGlobally()

        // 10. WAVEncoder, SimpleVADTracker, CredentialStore & Persistent Settings
        let wav = WAVEncoder.encodePCM16Mono(Data(repeating: 0x12, count: 4800), sampleRate: 24_000)
        check(wav.count == 44 + 4800 && String(data: wav.prefix(4), encoding: .ascii) == "RIFF", "WAVEncoder valid RIFF header")

        var vad = SimpleVADTracker(silenceTimeoutSeconds: 1.0)
        _ = vad.processFrame(rms: 0.08, duration: 0.25)
        check(vad.hasDetectedSpeech && vad.processFrame(rms: 0.005, duration: 1.1), "SimpleVADTracker speech + silence auto-stop")

        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("FlickHaloVerify-\(UUID().uuidString)")
        let store = CredentialStore(customDirectory: tempDir)
        store.setAPIKey("test-only-placeholder", for: .siliconFlowAPIKey)
        let settingsRoundTrip = await MainActor.run { () -> Bool in
            let suiteName = "FlickHaloVerifyDefaults-\(UUID().uuidString)"
            let tempDefaults = UserDefaults(suiteName: suiteName)!
            let s = AppSettings(defaults: tempDefaults, credentialStore: store)
            s.cloudASRPreset = .siliconFlow
            s.savedOrbCenter = CGPoint(x: 1380, y: 460)
            let ok = (s.activeCloudASRAPIKey == "test-only-placeholder"
                && s.activeCloudASRModel == "FunAudioLLM/SenseVoiceSmall"
                && s.savedOrbCenter == CGPoint(x: 1380, y: 460))
            tempDefaults.removePersistentDomain(forName: suiteName)
            return ok
        }
        check(settingsRoundTrip, "AppSettings resolves Multi-Cloud ASR credentials & persists savedOrbCenter")
        for (ok, name) in await keyboardChecks() { check(ok, name) }
        for (ok, name) in tabletChecks() { check(ok, name) }
        for (ok, name) in orbGestureChecks() { check(ok, name) }
        for (ok, name) in orbGeometryChecks() { check(ok, name) }
        for (ok, name) in orbTapChecks() { check(ok, name) }
        for (ok, name) in orbTuningChecks(store: store) { check(ok, name) }
        for (ok, name) in orbPositionChecks(store: store) { check(ok, name) }
        let suite = "FlickHaloVerifyVoice-\(UUID())"
        let isolated = UserDefaults(suiteName: suite)!
        let voiceSettings = AppSettings(defaults: isolated, credentialStore: store)
        for (ok, name) in await voiceChecks(settings: voiceSettings) { check(ok, name) }
        isolated.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: tempDir)

        print("==> Summary: \(passed) passed, \(failed) failed.")
        if failed > 0 {
            Foundation.exit(1)
        }
    }
}
