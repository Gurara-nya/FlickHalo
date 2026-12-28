import AppKit
import Carbon.HIToolbox

/// Only a fresh tap, explicit request, or verified external focus entry can open the panel.
/// A background focus notification can update a visible session, never manufacture an intent.
package struct KeyboardGate {
    package enum Intent { case click, manual, notification, focusChange }
    package private(set) var revision: UInt64 = 0
    package private(set) var visible = false
    package private(set) var suppressed = false
    package var automatic = true
    package var hardware = false
    package init() {}

    private func allows(_ intent: Intent) -> Bool {
        switch intent {
        case .notification: return visible && !suppressed
        case .click, .focusChange: return visible || (automatic && !hardware)
        case .manual: return true
        }
    }

    package mutating func begin(_ intent: Intent) -> UInt64? {
        guard allows(intent) else { return nil }
        revision &+= 1
        return revision
    }

    package mutating func confirm(_ ticket: UInt64, _ intent: Intent) -> Bool {
        guard ticket == revision, allows(intent) else { return false }
        visible = true
        suppressed = false
        return true
    }

    package mutating func dismiss(manual: Bool = false) {
        revision &+= 1
        visible = false
        suppressed = manual || suppressed
    }
}

package enum KeyboardLanguage: String, CaseIterable, Sendable {
    case chinese = "简体拼音", english = "英文", system = "系统直通"
}

package enum Stroke: Equatable, Sendable {
    case text(String)
    case key(String, CGEventFlags = [])
}

package enum KeyInput: Sendable {
    case glyph(String), space, enter, modifiedReturn(CGEventFlags), erase, pick(Int, UInt64), cancel, direct(Stroke)
}

/// Serialize composition and delivery together. A pending lookup can never
/// overtake Space or Return, even when a target takes time to accept text.
@MainActor
package final class KeyboardSession {
    package private(set) var composition = Composition()
    package private(set) var revision: UInt64 = 0
    package private(set) var generation: UInt64 = 0
    private let engine: any PinyinEngine
    private var tail: Task<Void, Never>?
    private var composing = false
    package var onChange: () -> Void = {}
    package var onFailure: (String) -> Void = { _ in }
    package var valid: (UInt64) async -> Bool = { _ in false }
    package var deliver: (Stroke, UInt64) async -> Bool = { _, _ in false }
    package init(engine: any PinyinEngine = RimePinyin.shared) { self.engine = engine }

    package func invalidate() {
        generation &+= 1
        revision &+= 1
        composition = Composition()
        if composing {
            let previous = tail
            tail = Task { [engine] in
                await previous?.value
                _ = try? await engine.process(.cancel)
            }
            composing = false
        }
        onChange()
    }

    package func enqueue(_ key: KeyInput, language: KeyboardLanguage) {
        let previous = tail, issued = generation
        tail = Task { [weak self] in
            await previous?.value
            guard let self, self.generation == issued else { return }
            guard await self.valid(issued), self.generation == issued else {
                self.reject(issued)
                return
            }
            do {
                if let stroke = try await self.process(key, language, issued), self.generation == issued,
                   !(await self.deliver(stroke, issued)) { self.reject(issued) }
            } catch {
                guard self.generation == issued else { return }
                self.invalidate()
                self.onFailure("组词失败，请缩短拼音或切换输入模式")
            }
        }
    }

    package func flush() async { await tail?.value }

    private func reject(_ issued: UInt64) {
        guard generation == issued else { return }
        invalidate()
        onFailure("输入目标已变，请重新点按输入框")
    }

    private func process(_ input: KeyInput, _ language: KeyboardLanguage, _ issued: UInt64) async throws -> Stroke? {
        let active = !composition.raw.isEmpty
        let action: PinyinAction
        var suffix = ""
        switch input {
        case .cancel:
            action = .cancel
        case .direct(let stroke):
            if active { _ = try await apply(.cancel, issued) }
            return stroke
        case .enter, .modifiedReturn:
            guard active else {
                if case .modifiedReturn(let flags) = input { return .key("return", flags) }
                return .key("return")
            }
            let raw = composition.raw
            _ = try await apply(.cancel, issued)
            return .text(raw)
        case .erase:
            guard active else { return .key("backspace") }
            action = .backspace
        case .space:
            guard active else { return .key("space") }
            guard !composition.words.isEmpty else { return nil }
            action = .pick(0)
        case .pick(let index, let version):
            guard active, version == revision, composition.words.indices.contains(index) else { return nil }
            action = .pick(index)
        case .glyph(let value):
            if language == .system, MacActionExecutor.mapKeyNameToCode(value) != nil {
                return .key(value, value.first?.isUppercase == true ? .maskShift : [])
            }
            if language == .chinese, value.count == 1,
               ("abcdefghijklmnopqrstuvwxyz".contains(value) || (active && value == "'")) {
                action = .letter(value)
            } else if active {
                guard !composition.words.isEmpty else { return nil }
                suffix = value
                action = .pick(0)
            } else {
                return .text(value)
            }
        }
        guard let result = try await apply(action, issued), !result.commit.isEmpty else { return nil }
        return .text(result.commit + suffix)
    }

    private func apply(_ action: PinyinAction, _ issued: UInt64) async throws -> Composition? {
        composing = true
        var updated = try await engine.process(action)
        guard generation == issued else { return nil }
        composing = !updated.raw.isEmpty
        let result = updated
        updated.commit = ""
        composition = updated
        revision &+= 1
        onChange()
        return result
    }
}
