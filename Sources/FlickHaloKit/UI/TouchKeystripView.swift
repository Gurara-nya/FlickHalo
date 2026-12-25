import AppKit
import SwiftUI

public struct TouchKeystripView: View {
    @Bindable var coordinator: AppCoordinator

    public init(coordinator: AppCoordinator) {
        self.coordinator = coordinator
    }

    private var btnHeight: CGFloat { 50 * coordinator.settings.touchScaleMode.factor }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public var body: some View {
        VStack(spacing: 11) {
            HStack {
                Button {
                    if !coordinator.keyboard.active { coordinator.keyboard.toggle() }
                    coordinator.collapseToOrb()
                } label: {
                    Image(systemName: "keyboard").frame(width: 39, height: 34)
                }.buttonStyle(TouchStyle(tone: .subtle)).help("返回触控键盘")
                Button {
                    coordinator.keyboard.toggleSystemKeyboard()
                } label: {
                    Image(systemName: "accessibility").frame(width: 36, height: 34)
                }.buttonStyle(TouchStyle(tone: coordinator.keyboard.isSystemKeyboardEnabled ? .primary : .subtle)).help("一键开关系统辅助功能键盘")
                ScrollView(.horizontal) {
                    HStack(spacing: 6) {
                        ForEach(coordinator.focusMonitor.recentApps) { app in
                            Button { coordinator.focusMonitor.activateRecentApp(app) } label: {
                                HStack(spacing: 5) {
                                    if let icon = app.icon {
                                        Image(nsImage: icon).resizable().grayscale(1).frame(width: 18, height: 18)
                                    }
                                    Text(app.name)
                                }
                                .padding(.horizontal, 10)
                                .frame(height: 32)
                            }
                            .buttonStyle(TouchStyle(tone: coordinator.focusMonitor.targetApp?.pid == app.pid ? .subtle : .plain))
                        }
                    }
                }
                .scrollIndicators(.hidden)
                .frame(height: 34)
                if !coordinator.focusMonitor.isAccessibilityTrusted {
                    ActionPill(title: "允许控制", symbol: "lock.open") {
                        coordinator.focusMonitor.promptAccessibilityPermission()
                        coordinator.focusMonitor.openSystemAccessibilitySettings()
                    }
                }
            }
            Picker("按键分类", selection: $coordinator.keystripCategory) {
                ForEach(KeystripCategory.allCases) { category in
                    Text(category.title).tag(category)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.large)

            ZStack {
                switch coordinator.keystripCategory {
                case .editing: editingGrid
                case .navigation: navigationGrid
                case .symbols: symbolsGrid
                case .windowAndTouch: windowAndTouchGrid
                case .systemAndDev: systemAndDevGrid
                }
            }
            .animation(reduceMotion ? nil : FlickHaloMotion.fade, value: coordinator.keystripCategory)
        }
        .frame(maxHeight: .infinity)
        .onAppear { _ = coordinator.keyboard.refreshSystemKeyboardState() }
    }

    private var editingGrid: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                key("⌘A", sub: "全选", action: .selectAll)
                key("⌘C", sub: "复制", action: .copy)
                key("⌘V", sub: "粘贴", action: .paste)
                key("⌘X", sub: "剪切", action: .cut)
            }
            HStack(spacing: 6) {
                key("⌘Z", sub: "撤销", action: .undo)
                key("⌘⇧Z", sub: "重做", action: .redo)
                key("⇧⏎", sub: "仅换行", action: .shiftReturn)
                key("⌫", sub: "长按连删", repeatable: true, action: .backspace)
            }
            HStack(spacing: 6) {
                key("Esc", sub: "取消", action: .escape)
                key("Tab", sub: "缩进/补全", action: .tab)
                key("空格", sub: "Space", repeatable: true, action: .space)
                key("⏎ 回车", sub: "发送/确认", action: .returnKey)
            }
        }
    }

    private var navigationGrid: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                key("⌘←", sub: "行首", action: .lineStart)
                key("↑", sub: "光标上", repeatable: true, action: .arrowUp)
                key("⌘→", sub: "行尾", action: .lineEnd)
                key("▲ 上滚", sub: "长按连滚", repeatable: true, action: .scrollUp)
            }
            HStack(spacing: 6) {
                key("←", sub: "左移(长按)", repeatable: true, action: .arrowLeft)
                key("↓", sub: "光标下", repeatable: true, action: .arrowDown)
                key("→", sub: "右移(长按)", repeatable: true, action: .arrowRight)
                key("▼ 下滚", sub: "长按连滚", repeatable: true, action: .scrollDown)
            }
            HStack(spacing: 6) {
                key("⇧←", sub: "左扩选", repeatable: true, action: .selectLeft)
                key("⇧→", sub: "右扩选", repeatable: true, action: .selectRight)
                key("⤒ 顶部", sub: "⌘↑", action: .docTop)
                key("⤓ 底部", sub: "⌘↓", action: .docBottom)
            }
        }
    }

    private var symbolsGrid: some View {
        VStack(spacing: 5) {
            HStack(spacing: 4) {
                ForEach(["1", "2", "3", "4", "5", "6", "7", "8", "9", "0"], id: \.self) { digit in
                    symbolButton(digit)
                }
            }
            HStack(spacing: 5) {
                ForEach(["/", "@", "#", ":", ".", "-", "_", "?"], id: \.self) { sym in
                    symbolButton(sym)
                }
            }
            HStack(spacing: 5) {
                ForEach(["!", "=", "+", "*", "\"", "(", ")", ".com"], id: \.self) { sym in
                    symbolButton(sym)
                }
            }
        }
    }

    private var windowAndTouchGrid: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                tileButton(.leftHalf, sub: "窗口靠左")
                tileButton(.rightHalf, sub: "窗口靠右")
                tileButton(.maximize, sub: "无全屏动画")
                tileButton(.center75, sub: "舒适阅读")
            }
            HStack(spacing: 6) {
                tileButton(.topHalf, sub: "上半屏")
                tileButton(.bottomHalf, sub: "下半屏")
                key("⌘+", sub: "界面放大", action: .zoomIn)
                key("⌘-", sub: "界面缩小", action: .zoomOut)
            }
            HStack(spacing: 6) {
                RepeatableTouchKeyButton(
                    label: coordinator.pendingRightClickCountdown > 0
                        ? "右键(\(coordinator.pendingRightClickCountdown)s)"
                        : "延时右键",
                    subtitle: "等待 2 秒",
                    minHeight: btnHeight
                ) {
                    coordinator.triggerDelayedTouchRightClick()
                }

                RepeatableTouchKeyButton(label: "音量-", subtitle: "-15%", minHeight: btnHeight) {
                    let msg = MacActionExecutor.adjustSystemVolume(delta: -15)
                    coordinator.showToast(.info, msg)
                }

                RepeatableTouchKeyButton(label: "音量+", subtitle: "+15%", minHeight: btnHeight) {
                    let msg = MacActionExecutor.adjustSystemVolume(delta: 15)
                    coordinator.showToast(.info, msg)
                }

                RepeatableTouchKeyButton(label: "静音", subtitle: "切换", minHeight: btnHeight) {
                    let msg = MacActionExecutor.adjustSystemVolume(delta: 0)
                    coordinator.showToast(.info, msg)
                }
            }
        }
    }

    private func tileButton(_ layout: WindowTileLayout, sub: String) -> some View {
        RepeatableTouchKeyButton(
            label: layout.title,
            subtitle: sub,
            minHeight: btnHeight
        ) {
            Task {
                let ok = await MacActionExecutor.tileTargetWindow(layout, focusMonitor: coordinator.focusMonitor)
                if !ok {
                    coordinator.showToast(.warning, "请先开启辅助功能权限并选中目标窗口")
                }
            }
        }
    }

    private func symbolButton(_ sym: String) -> some View {
        RepeatableTouchKeyButton(
            label: sym,
            minHeight: btnHeight,
            repeatable: false
        ) {
            if coordinator.keyboard.active { coordinator.keyboard.sendShortcut(.text(sym)) }
            else { coordinator.injectDirectSymbol(sym) }
        }
    }

    private var systemAndDevGrid: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                key("调度中心", sub: "所有窗口", icon: "rectangle.3.group", action: .missionControl)
                RepeatableTouchKeyButton(
                    label: "切上个应用",
                    subtitle: "⌘Tab",
                    systemImage: "arrow.left.arrow.right",
                    minHeight: btnHeight
                ) {
                    coordinator.focusMonitor.switchToPreviousApp()
                }
                key("区域截图", sub: "进剪贴板", icon: "viewfinder", action: .interactiveScreenshot)
            }
            HStack(spacing: 6) {
                key("⌃C", sub: "中断终端", action: .ctrlC)
                key("⌃L", sub: "终端清屏", action: .ctrlL)
                key("↑ 历史", sub: "上条命令", repeatable: true, action: .arrowUp)
                key("Tab", sub: "自动补全", action: .tab)
            }
            HStack(spacing: 6) {
                key("⌘T", sub: "新建标签", action: .newTab)
                key("⌘W", sub: "关闭标签", action: .closeTab)
                key("Esc", sub: "退出模式", action: .escape)
                key("⏎ 执行", sub: "Return", action: .returnKey)
            }
        }
    }

    private func key(
        _ label: String,
        sub: String? = nil,
        icon: String? = nil,
        repeatable: Bool = false,
        action: MacActionExecutor.TouchKeyAction
    ) -> some View {
        RepeatableTouchKeyButton(
            label: label,
            subtitle: sub,
            systemImage: icon,
            minHeight: btnHeight,
            repeatable: repeatable
        ) {
            if coordinator.keyboard.active, let stroke = MacActionExecutor.stroke(for: action) {
                coordinator.keyboard.sendShortcut(stroke)
            } else {
                Task { await MacActionExecutor.performTouchKey(action, focusMonitor: coordinator.focusMonitor) }
            }
        }
    }
}
