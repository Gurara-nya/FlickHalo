import Metal
import SwiftUI

enum RenderPerformance {
    /// Non-Apple / translated Metal GPUs (such as Adreno TurnipMetal on ported tablets)
    /// suffer shader-compilation stalls and RenderBox timeouts with macOS 26+ Liquid Glass
    /// refraction passes. Fall back to crisp, GPU-friendly translucent surfaces there.
    static let preferLightweightBackdrop: Bool = {
        guard let name = MTLCreateSystemDefaultDevice()?.name.lowercased() else { return true }
        return !name.contains("apple")
    }()
}

enum FlickHaloMotion {
    static let selection = Animation.spring(duration: 0.32, bounce: 0.13)
    static let press = Animation.spring(duration: 0.21, bounce: 0.15)
    static let fade = Animation.easeInOut(duration: 0.18)
}

// Use one continuous pane of system glass. Controls inside it only need tonal contrast.
struct FloatingGlass: ViewModifier {
    let radius: CGFloat
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var opaque

    @ViewBuilder func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        if opaque {
            content.background(Color(nsColor: .windowBackgroundColor), in: shape)
                .overlay(shape.strokeBorder(.primary.opacity(0.14), lineWidth: 1))
        } else if RenderPerformance.preferLightweightBackdrop {
            content
                .background(
                    Color(nsColor: .windowBackgroundColor).opacity(scheme == .dark ? 0.88 : 0.92),
                    in: shape
                )
                .overlay(shape.strokeBorder(.primary.opacity(scheme == .dark ? 0.18 : 0.14), lineWidth: 1))
        } else if #available(macOS 26, *) {
            content
                .background(scheme == .dark ? Color.black.opacity(0.26) : Color.white.opacity(0.1), in: shape)
                .glassEffect(.regular, in: shape)
        } else {
            content.background(.regularMaterial, in: shape)
                .overlay(shape.strokeBorder(.primary.opacity(0.12), lineWidth: 1))
        }
    }
}

struct SoftSurface: ViewModifier {
    var radius: CGFloat = 18
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background(scheme == .dark ? Color.black.opacity(0.18) : .white.opacity(0.41), in: shape)
            .overlay(shape.strokeBorder(.primary.opacity(0.055), lineWidth: 1).allowsHitTesting(false))
    }
}

struct TouchStyle: ButtonStyle {
    enum Tone { case plain, subtle, primary }
    var tone: Tone = .plain
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        let pressed = enabled && configuration.isPressed
        let hot = hovering && enabled
        let opacity: Double = tone == .subtle ? 0.08 : 0
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .lineLimit(1)
            .foregroundStyle(tone == .primary ? Color(nsColor: .windowBackgroundColor) : Color.primary)
            .background(
                Capsule().fill(Color.primary.opacity(tone == .primary ? (pressed ? 0.76 : (hot ? 0.9 : 1))
                    : opacity + (pressed ? 0.14 : (hot ? 0.07 : 0))))
            )
            .contentShape(Capsule())
            .opacity(enabled ? 1 : 0.38)
            .scaleEffect(pressed && !reduceMotion ? 0.955 : 1)
            .onHover { hovering = $0 }
            .animation(reduceMotion ? nil : FlickHaloMotion.press, value: pressed)
            .animation(FlickHaloMotion.fade, value: hot)
    }
}

struct ToolButton: View {
    let symbol: String
    let title: String
    var size: CGFloat = 32
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .medium))
                .frame(width: size, height: size)
                .contentShape(Rectangle())
        }
        .buttonStyle(TouchStyle())
        .help(title)
        .accessibilityLabel(title)
    }
}

struct ActionPill: View {
    let title: String
    var symbol: String?
    var tone: TouchStyle.Tone = .subtle
    var height: CGFloat = 32
    var wide = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let symbol { Image(systemName: symbol) }
                Text(title).minimumScaleFactor(0.84)
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: wide ? .infinity : nil, minHeight: height)
        }
        .buttonStyle(TouchStyle(tone: tone))
    }
}

struct SpeechLanguage: Identifiable, Hashable {
    let id: String
    let name: String

    static let choices = [
        Self(id: "zh-CN", name: "普通话"), Self(id: "zh-HK", name: "粤语"),
        Self(id: "en-US", name: "English"), Self(id: "ja-JP", name: "日本語")
    ]
    static func name(for identifier: String) -> String {
        choices.first { $0.id == identifier }?.name ?? identifier
    }
}

struct LanguageMenu: View {
    @Bindable var settings: AppSettings

    var body: some View {
        Menu {
            Picker("识别语言", selection: $settings.speechLocaleIdentifier) {
                ForEach(SpeechLanguage.choices) { choice in Text(choice.name).tag(choice.id) }
            }.pickerStyle(.inline)
            Divider()
            Menu("麦克风", systemImage: "mic") {
                Picker("麦克风", selection: $settings.microphoneID) {
                    Text("跟随系统").tag("")
                    ForEach(InputChoice.connected()) { choice in Text(choice.name).tag(choice.id) }
                }.pickerStyle(.inline)
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "globe")
                Text(SpeechLanguage.name(for: settings.speechLocaleIdentifier))
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(Color.secondaryInk)
            .frame(minHeight: 28)
            .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.visible)
        .fixedSize()
        .help("识别语言与麦克风")
    }
}

// The standalone Command Line Tools ship the State wrapper but may omit SwiftUIMacros.
typealias ViewState<Value> = SwiftUI.State<Value>

extension Color {
    static let secondaryInk = Color(nsColor: .labelColor).opacity(0.74)
}
