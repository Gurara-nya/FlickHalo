import Foundation
import ServiceManagement

/// Manages launch-at-login for FlickHalo using macOS ServiceManagement (`SMAppService.mainApp`),
/// with a user-scoped LaunchAgent fallback for ad-hoc signed app bundles when `SMAppService` rejects registration.
@MainActor
public enum LaunchAtLogin {
    public enum Status: Equatable, Sendable {
        case disabled
        case enabled
        case requiresApproval
        case launchAgent
    }

    private static let agentLabel = "io.github.gurara-nya.FlickHalo"

    private static var agentURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/\(agentLabel).plist")
    }

    public static var status: Status {
        switch SMAppService.mainApp.status {
        case .enabled:
            return .enabled
        case .requiresApproval:
            return .requiresApproval
        case .notRegistered, .notFound:
            return FileManager.default.fileExists(atPath: agentURL.path) ? .launchAgent : .disabled
        @unknown default:
            return FileManager.default.fileExists(atPath: agentURL.path) ? .launchAgent : .disabled
        }
    }

    public static var isEnabled: Bool {
        status != .disabled
    }

    public static var requiresApproval: Bool {
        status == .requiresApproval
    }

    @discardableResult
    public static func setEnabled(_ enable: Bool) -> (enabled: Bool, message: String?) {
        if enable {
            do {
                try SMAppService.mainApp.register()
                switch SMAppService.mainApp.status {
                case .enabled:
                    removeFallbackAgent()
                    return (true, nil)
                case .requiresApproval:
                    removeFallbackAgent()
                    return (true, "请在「系统设置 → 通用 → 登录项」中允许 FlickHalo。")
                default:
                    break
                }
            } catch {
                // Fall through to user LaunchAgent fallback when ad-hoc signing prevents SMAppService registration.
            }

            let bundleURL = Bundle.main.bundleURL
            guard bundleURL.pathExtension == "app" else {
                return (false, "请先将 FlickHalo.app 放入「应用程序」并运行后再开启开机自启。")
            }
            do {
                try installFallbackAgent(bundlePath: bundleURL.path)
                return (true, "已启用开机自启（登录代理模式）。")
            } catch {
                return (false, "无法写入开机自启配置：\(error.localizedDescription)")
            }
        } else {
            let serviceStatus = SMAppService.mainApp.status
            if serviceStatus == .enabled || serviceStatus == .requiresApproval {
                try? SMAppService.mainApp.unregister()
            }
            removeFallbackAgent()
            if isEnabled {
                return (true, "未能取消开机自启，请前往系统登录项设置关闭。")
            }
            return (false, nil)
        }
    }

    public static func openSystemSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    package static func launchAgentDictionary(bundlePath: String) -> [String: Any] {
        [
            "Label": agentLabel,
            "ProgramArguments": ["/usr/bin/open", "-a", bundlePath],
            "RunAtLoad": true,
            "LimitLoadToSessionType": ["Aqua"]
        ]
    }

    private static func installFallbackAgent(bundlePath: String) throws {
        let dir = agentURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dict = launchAgentDictionary(bundlePath: bundlePath)
        let data = try PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0)
        try data.write(to: agentURL, options: .atomic)
    }

    private static func removeFallbackAgent() {
        if FileManager.default.fileExists(atPath: agentURL.path) {
            try? FileManager.default.removeItem(at: agentURL)
        }
    }
}
