import AppKit
import SwiftUI

struct AskAITabView: View {
    @Bindable var coordinator: AppCoordinator
    private var scale: CGFloat { coordinator.settings.touchScaleMode.factor }
    private var context: String {
        coordinator.askAIContextText.isEmpty ? coordinator.draftText : coordinator.askAIContextText
    }

    var body: some View {
        VStack(spacing: 10 * scale) {
            VStack(spacing: 9) {
                if coordinator.isSpeechBusy {
                    SpeechStatus(coordinator: coordinator)
                } else if coordinator.isLLMStreaming {
                    StreamingStatus(coordinator: coordinator)
                } else {
                    HStack(spacing: 4) {
                        ActionPill(title: "选取文字", symbol: "text.viewfinder", height: 29, action: coordinator.grabSelectionForAskAI)
                            .help("读取选中的文字，未选中时使用剪贴板")
                        if !context.isEmpty {
                            Text("\(coordinator.askAIContextText.isEmpty ? "草稿" : "已选") \(context.count) 字")
                                .font(.caption).foregroundStyle(Color.secondaryInk)
                            if !coordinator.askAIContextText.isEmpty {
                                ToolButton(symbol: "xmark.circle", title: "移除选中文字", size: 24) {
                                    coordinator.askAIContextText = ""
                                }
                            }
                        }
                        Spacer(minLength: 1)
                        LanguageMenu(settings: coordinator.settings)
                        if !coordinator.askAIExchanges.isEmpty {
                            ToolButton(symbol: "trash", title: "清空问答") { coordinator.askAIExchanges.removeAll() }
                        }
                    }
                }
                if coordinator.isSpeechBusy {
                    VStack(spacing: 15) {
                        WaveformView(levels: coordinator.waveformLevels)
                        Text(coordinator.activeUtterancePreview.isEmpty ? "请说出问题" : coordinator.activeUtterancePreview)
                            .font(.title3).lineLimit(5)
                    }
                    .frame(maxHeight: .infinity)
                } else if coordinator.askAIExchanges.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "sparkles").font(.system(size: 30, weight: .medium)).padding(.bottom, 4)
                        Text(context.isEmpty ? "想问点什么？" : "参考内容")
                            .font(.system(size: 18 * scale, weight: .semibold))
                        Text(context.isEmpty ? "直接说出问题，或先选取一段文字" : context)
                            .font(.system(size: 13 * scale))
                            .foregroundStyle(Color.secondaryInk)
                            .lineLimit(3)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 14) {
                            ForEach(coordinator.askAIExchanges) { item in
                                Text(item.question).font(.headline)
                                Text(item.answer).font(.system(size: 14 * scale)).lineSpacing(4)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                HStack {
                                    ActionPill(title: "存入草稿", symbol: "square.and.pencil") {
                                        coordinator.useAsDraft(item.answer, label: "AI 回答")
                                    }
                                    ActionPill(title: "上屏", symbol: "text.cursor") {
                                        coordinator.injectArbitraryText(item.answer)
                                    }
                                    ToolButton(symbol: "doc.on.doc", title: "复制回答") {
                                        NSPasteboard.general.clearContents()
                                        NSPasteboard.general.setString(item.answer, forType: .string)
                                        coordinator.showToast(.success, "已复制回答")
                                    }
                                }
                                .disabled(coordinator.isLLMStreaming)
                                Divider()
                            }
                        }
                        .padding(5)
                    }
                }
                if !coordinator.isSpeechBusy {
                    HStack(spacing: 5) {
                        ask("总结", "请用三到五条简明要点总结上述内容。")
                        ask("解释", "请解释这段内容的含义。如果是代码报错，请指出原因与修复方法。")
                        ask("翻译", "请将上述内容准确流畅地翻译为中文。")
                        ask("拟回复", "请针对上述消息拟写三条简短回复，分别表示同意、婉拒和进一步确认。")
                    }
                    .disabled(context.isEmpty || coordinator.isLLMStreaming)
                }
            }
            .padding(12 * scale)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .modifier(SoftSurface())
            VoiceButton(coordinator: coordinator, purpose: .voiceAskAI, title: "语音提问", symbol: "mic.fill", prominent: true, height: 45 * scale)
        }
    }

    private func ask(_ title: String, _ question: String) -> some View {
        ActionPill(title: title, wide: true) { coordinator.runAskAIQuestion(question) }
    }
}

struct SnippetsTabView: View {
    @Bindable var coordinator: AppCoordinator
    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Text("轻点短语直接输入").font(.callout).foregroundStyle(Color.secondaryInk)
                Spacer()
                ActionPill(title: "从剪贴板添加", symbol: "plus", action: addClipboardAsSnippet)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    if !coordinator.recentInjectedHistory.isEmpty {
                        Text("最近上屏").font(.headline)
                        ForEach(coordinator.recentInjectedHistory) { entry in
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(entry.label).font(.caption).foregroundStyle(Color.secondaryInk)
                                    Text(entry.text).lineLimit(1)
                                }
                                Spacer()
                                ToolButton(symbol: "square.and.pencil", title: "存入草稿") {
                                    coordinator.useAsDraft(entry.text, label: "找回记录")
                                }
                                ActionPill(title: "重输") { coordinator.injectArbitraryText(entry.text) }
                            }
                            Divider()
                        }
                    }
                    Text("常用短语").font(.headline)
                    ForEach(coordinator.settings.snippets) { snippet in
                        HStack(spacing: 3) {
                            Button {
                                coordinator.injectSnippet(snippet)
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack {
                                        Text(snippet.title).fontWeight(.medium).lineLimit(1)
                                        if snippet.autoReturn {
                                            Label("自动回车", systemImage: "return")
                                                .font(.caption).foregroundStyle(Color.secondaryInk)
                                        }
                                    }
                                    Text(snippet.content).font(.callout).foregroundStyle(Color.secondaryInk).lineLimit(1)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            ToolButton(symbol: "square.and.pencil", title: "存入草稿") {
                                coordinator.useAsDraft(snippet.content, label: snippet.title)
                            }
                            Menu {
                                Button(snippet.autoReturn ? "关闭自动回车" : "开启自动回车", systemImage: "return") {
                                    if let idx = coordinator.settings.snippets.firstIndex(where: { $0.id == snippet.id }) {
                                        coordinator.settings.snippets[idx].autoReturn.toggle()
                                    }
                                }
                                Divider()
                                Button("删除短语", systemImage: "trash") {
                                    coordinator.settings.snippets.removeAll { $0.id == snippet.id }
                                }
                            } label: {
                                Image(systemName: "ellipsis").frame(width: 30, height: 30)
                            }
                            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                        }
                        Divider()
                    }
                    if coordinator.settings.snippets.isEmpty {
                        Text("复制一段文字，点上方按钮存为短语。").foregroundStyle(Color.secondaryInk)
                    }
                }
                .padding(.horizontal, 4)
            }
        }
        .padding(12)
        .modifier(SoftSurface())
    }

    private func addClipboardAsSnippet() {
        guard let text = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty else {
            coordinator.showToast(.warning, "剪贴板中没有文本")
            return
        }
        coordinator.settings.snippets.insert(QuickSnippet(title: String(text.prefix(12)), content: text), at: 0)
        coordinator.showToast(.success, "已保存短语")
    }
}
