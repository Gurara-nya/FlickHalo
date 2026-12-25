import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Foundation
import Observation

/// Tracks the currently focused external application (excluding FlickHalo itself),
/// maintains a quick-switcher list of recent apps for keyboardless touch switching,
/// checks Accessibility trust, and extracts currently selected text from the target app.
@Observable
@MainActor
public final class FocusContextMonitor {
    public private(set) var targetApp: TrackedAppInfo?
    public private(set) var recentApps: [TrackedAppInfo] = []
    public private(set) var isAccessibilityTrusted: Bool = AXIsProcessTrusted()

    @ObservationIgnored private let selfPID = ProcessInfo.processInfo.processIdentifier
    @ObservationIgnored private nonisolated(unsafe) var workspaceObserver: NSObjectProtocol?
    @ObservationIgnored private nonisolated(unsafe) var trustPollTimer: Timer?

    @ObservationIgnored var onTrustChanged: ((Bool) -> Void)?

    public init() {
        refreshCurrentFrontmost()

        workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let runningApp = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            Task { @MainActor [weak self] in
                if let runningApp {
                    self?.recordActivatedApplication(runningApp)
                } else {
                    self?.refreshCurrentFrontmost()
                }
            }
        }

        // Periodically refresh Accessibility trust status so UI updates automatically once user toggles it in System Settings
        trustPollTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshAccessibilityTrust()
            }
        }
    }

    deinit {
        if let workspaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(workspaceObserver)
        }
        trustPollTimer?.invalidate()
    }

    public func refreshAccessibilityTrust() {
        let trusted = AXIsProcessTrusted()
        if trusted != isAccessibilityTrusted {
            isAccessibilityTrusted = trusted
            onTrustChanged?(trusted)
        }
    }

    public func promptAccessibilityPermission() {
        let promptKey = "AXTrustedCheckOptionPrompt" as CFString
        let options = [promptKey: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        refreshAccessibilityTrust()
    }

    public func openSystemAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    public func refreshCurrentFrontmost() {
        if let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier != selfPID {
            recordActivatedApplication(front)
        } else {
            // Seed recentApps with visible regular apps if none recorded yet
            let regularApps = NSWorkspace.shared.runningApplications.filter {
                $0.activationPolicy == .regular && $0.processIdentifier != selfPID && !$0.isTerminated
            }
            for app in regularApps.prefix(5) {
                let info = Self.makeInfo(from: app)
                if !recentApps.contains(where: { $0.pid == info.pid }) {
                    recentApps.append(info)
                }
            }
            if targetApp == nil {
                targetApp = recentApps.first
            }
        }
    }

    private func recordActivatedApplication(_ app: NSRunningApplication) {
        guard app.processIdentifier != selfPID,
              !app.isTerminated,
              app.activationPolicy == .regular else {
            return
        }

        let info = Self.makeInfo(from: app)
        targetApp = info
        recentApps.removeAll { $0.pid == info.pid || $0.bundleIdentifier == info.bundleIdentifier }
        recentApps.insert(info, at: 0)
        if recentApps.count > 6 {
            recentApps = Array(recentApps.prefix(6))
        }
    }

    /// Ensures the tracked target app holds active keyboard focus before injecting text or shortcuts.
    @discardableResult
    public func ensureTargetAppFocused() async -> Bool {
        guard let target = targetApp else { return false }
        if NSWorkspace.shared.frontmostApplication?.processIdentifier == target.pid {
            return true
        }
        guard let running = NSRunningApplication(processIdentifier: target.pid), !running.isTerminated else {
            refreshCurrentFrontmost()
            return false
        }
        guard running.activate() else { return false }
        for _ in 0..<12 {
            try? await Task.sleep(for: .milliseconds(20))
            guard !Task.isCancelled, targetApp?.pid == target.pid else { return false }
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == target.pid { return true }
        }
        return false
    }

    /// Activates one of the recent apps from the touch quick-switcher bar.
    public func activateRecentApp(_ info: TrackedAppInfo) {
        guard let running = NSRunningApplication(processIdentifier: info.pid), !running.isTerminated else {
            recentApps.removeAll { $0.pid == info.pid }
            return
        }
        running.activate()
        recordActivatedApplication(running)
    }

    /// Switches back to the previous regular app (touch equivalent of Cmd+Tab).
    public func switchToPreviousApp() {
        if recentApps.count >= 2 {
            activateRecentApp(recentApps[1])
        } else if let first = recentApps.first {
            activateRecentApp(first)
        }
    }

    /// Reads currently selected text from the target app using Accessibility API first,
    /// then gracefully falling back to transient Cmd+C capture (preserving user's original clipboard).
    public func grabSelectedTextFromTarget() async -> String? {
        refreshAccessibilityTrust()
        guard isAccessibilityTrusted else {
            promptAccessibilityPermission()
            return nil
        }

        guard await ensureTargetAppFocused() else { return nil }

        if let pid = targetApp?.pid, let axText = Self.readAXSelectedText(pid: pid), !axText.isEmpty {
            return axText
        }

        // Fallback for Electron / Web views: transient Cmd+C with full clipboard snapshot restore
        let pasteboard = NSPasteboard.general
        let backup = ClipboardSnapshot.capture(from: pasteboard)
        let priorChangeCount = pasteboard.changeCount

        MacActionExecutor.postKeyStroke(keyCode: CGKeyCode(kVK_ANSI_C), flags: .maskCommand)

        for _ in 0..<6 {
            try? await Task.sleep(nanoseconds: 25_000_000)
            if pasteboard.changeCount != priorChangeCount {
                let copied = pasteboard.string(forType: .string)
                backup.restore(to: pasteboard)
                if let copied, !copied.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    return copied
                }
                break
            }
        }
        return nil
    }

    private static func readAXSelectedText(pid: pid_t) -> String? {
        let appElem = AXUIElementCreateApplication(pid)
        var focusedValue: CFTypeRef?
        let focusErr = AXUIElementCopyAttributeValue(appElem, kAXFocusedUIElementAttribute as CFString, &focusedValue)
        guard focusErr == .success, let focusedValue else {
            return nil
        }
        // Safe CFTypeVerify
        guard CFGetTypeID(focusedValue) == AXUIElementGetTypeID() else {
            return nil
        }
        let focusedElem = unsafeDowncast(focusedValue, to: AXUIElement.self)

        var selectedValue: CFTypeRef?
        let selErr = AXUIElementCopyAttributeValue(focusedElem, kAXSelectedTextAttribute as CFString, &selectedValue)
        if selErr == .success, let str = selectedValue as? String {
            let trimmed = str.trimmingCharacters(in: .newlines)
            return trimmed.isEmpty ? nil : str
        }
        return nil
    }

    private static func makeInfo(from app: NSRunningApplication) -> TrackedAppInfo {
        TrackedAppInfo(
            pid: app.processIdentifier,
            bundleIdentifier: app.bundleIdentifier ?? "unknown.\(app.processIdentifier)",
            name: app.localizedName ?? "未知应用",
            icon: app.icon
        )
    }
}

// MARK: - Multi-item Transient Clipboard Snapshot

public struct ClipboardSnapshot {
    private let itemsData: [[(NSPasteboard.PasteboardType, Data)]]

    public static func capture(from pasteboard: NSPasteboard) -> ClipboardSnapshot {
        guard let items = pasteboard.pasteboardItems else {
            return ClipboardSnapshot(itemsData: [])
        }
        let captured: [[(NSPasteboard.PasteboardType, Data)]] = items.map { item in
            item.types.compactMap { type in
                guard let data = item.data(forType: type) else { return nil }
                return (type, data)
            }
        }
        return ClipboardSnapshot(itemsData: captured)
    }

    public func restore(to pasteboard: NSPasteboard, ifUnchangedSince changeCount: Int? = nil) {
        if let changeCount, pasteboard.changeCount != changeCount { return }
        pasteboard.clearContents()
        guard !itemsData.isEmpty else { return }
        let restoredItems: [NSPasteboardItem] = itemsData.compactMap { entries in
            guard !entries.isEmpty else { return nil }
            let item = NSPasteboardItem()
            for (type, data) in entries {
                item.setData(data, forType: type)
            }
            return item
        }
        if !restoredItems.isEmpty {
            pasteboard.writeObjects(restoredItems)
        }
    }
}
