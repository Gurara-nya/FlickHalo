import AppKit
import SwiftUI

public struct CapsuleRootView: View {
    @Bindable var coordinator: AppCoordinator

    public init(coordinator: AppCoordinator) {
        self.coordinator = coordinator
    }

    public var body: some View {
        let expanded = coordinator.visualState == .expandedPod
        let orb = coordinator.currentOrbSize
        let pod = coordinator.currentPodSize
        GeometryReader { geometry in
            // Drive both faces from the window's actual animated bounds. A second
            // implicit animation here would crop the toolbar as the panel grows.
            let width = max(1, geometry.size.width - 8)
            let height = max(1, geometry.size.height - 8)
            let progress = min(1, max(0, (geometry.size.width - orb.width) / (pod.width - orb.width)))
            let radius = (orb.width - 8) / 2 * (1 - progress) + 30 * progress
            let faceScale = min(1, width / (pod.width - 8), height / (pod.height - 8))
            ZStack {
                if progress < 0.55 {
                    IdleOrbView(coordinator: coordinator)
                        .frame(width: orb.width - 8, height: orb.height - 8)
                        .opacity(max(0, 1 - progress * 2.1))
                        .allowsHitTesting(!expanded)
                }
                if progress > 0.25 {
                    ExpandedPodView(coordinator: coordinator)
                        .frame(width: pod.width - 8, height: pod.height - 8)
                        .scaleEffect(faceScale)
                        .opacity(min(1, max(0, (progress - 0.25) / 0.66)))
                        .allowsHitTesting(expanded)
                }
            }
            .frame(width: width, height: height)
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .modifier(FloatingGlass(radius: radius))
            .opacity(coordinator.settings.idleOrbOpacity + (1 - coordinator.settings.idleOrbOpacity) * progress)
            .padding(4)
        }
        .environment(\.appearsActive, true)
        .symbolRenderingMode(.monochrome)
    }
}

private struct ExpandedPodView: View {
    @Bindable var coordinator: AppCoordinator
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var scale: CGFloat { coordinator.settings.touchScaleMode.factor }

    var body: some View {
        VStack(spacing: 10 * scale) {
            header
            ZStack {
                switch coordinator.selectedTab {
                case .voice: VoiceStagingView(coordinator: coordinator)
                case .askAI: AskAITabView(coordinator: coordinator)
                case .keystrip: TouchKeystripView(coordinator: coordinator)
                case .snippets: SnippetsTabView(coordinator: coordinator)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(reduceMotion ? nil : FlickHaloMotion.fade, value: coordinator.selectedTab)

            if coordinator.settings.showMiniTouchBarInPod && coordinator.selectedTab != .keystrip {
                miniKeys
                    .allowsHitTesting(!coordinator.isSpeechBusy && !coordinator.isInjecting)
                    .opacity(coordinator.isSpeechBusy || coordinator.isInjecting ? 0.45 : 1)
            }
        }
        .padding(13 * scale)
        .overlay(alignment: .top) {
            if let toast = coordinator.toast {
                ToastBanner(toast: toast) { coordinator.toast = nil }
                    .padding(.horizontal, 16)
                    .padding(.top, 11)
                    .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
                    .id(toast.id)
            }
        }
        .animation(reduceMotion ? nil : FlickHaloMotion.selection, value: coordinator.toast?.id)
    }

    private var header: some View {
        HStack(spacing: 2) {
            Picker("面板", selection: Binding(get: { coordinator.selectedTab }, set: { tab in
                if tab != .voice && coordinator.draftInteractionMode == .manualTextEdit {
                    coordinator.setDraftInteractionMode(.streamPreview)
                }
                coordinator.selectedTab = tab
            })) {
                ForEach(PodTab.allCases) { tab in
                    Text(tab.title).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.large)
            .fixedSize()
            .disabled(coordinator.isSpeechBusy || coordinator.isInjecting)
            ScreenDragHandle(onMoveDelta: coordinator.movePanelByScreenDelta, onDragEnd: coordinator.finishPanelDrag) {
                Color.clear.frame(maxWidth: .infinity).frame(height: 34).contentShape(Rectangle())
            }
            .help("拖移悬浮窗")
            if NSScreen.screens.count > 1 {
                ToolButton(symbol: "display.2", title: "移至另一台显示器", action: coordinator.movePanelToNextScreen)
            }
            ToolButton(symbol: "gearshape", title: "设置", size: 32 * scale) {
                coordinator.onOpenSettingsRequested?()
            }
            ToolButton(symbol: "chevron.down", title: "收起", size: 32 * scale, action: coordinator.collapseToOrb)
        }
    }

    private var miniKeys: some View {
        HStack(spacing: 6) {
            miniKey("delete.left", "退格", .backspace, repeatable: true)
            miniKey("arrow.left", "左移", .arrowLeft, repeatable: true)
            miniKey("arrow.right", "右移", .arrowRight, repeatable: true)
            miniKey("arrow.uturn.backward", "撤销", .undo)
            miniKey("escape", "退出", .escape)
            miniKey("return", "回车", .returnKey)
        }
    }

    private func miniKey(_ symbol: String, _ title: String, _ action: MacActionExecutor.TouchKeyAction, repeatable: Bool = false) -> some View {
        RepeatableTouchKeyButton(label: "", systemImage: symbol, minHeight: 32 * scale, repeatable: repeatable) {
            Task { await MacActionExecutor.performTouchKey(action, focusMonitor: coordinator.focusMonitor) }
        }
        .accessibilityLabel(title)
        .help(title)
    }
}

private struct ToastBanner: View {
    let toast: ToastMessage
    let dismiss: () -> Void

    private var symbol: String {
        switch toast.kind {
        case .success: "checkmark.circle"
        case .info: "info.circle"
        case .warning: "exclamationmark.triangle"
        case .error: "exclamationmark.circle"
        }
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
            Text(toast.text)
                .font(.system(size: 12.5, weight: .medium))
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            ToolButton(symbol: "xmark", title: "关闭提示", size: 26, action: dismiss)
        }
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .padding(.vertical, 7)
        .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 18))
        .shadow(color: .black.opacity(0.13), radius: 8, y: 3)
    }
}
