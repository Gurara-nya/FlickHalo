import Foundation

/// Secure local credential storage designed specifically for keyboardless / touch macOS setups.
/// Stores credentials in `~/Library/Application Support/FlickHalo/credentials.json` with strict `0600` owner-only POSIX permissions,
/// avoiding repeated macOS legacy Keychain login-password popups on ad-hoc signed builds (which would block users without a physical keyboard),
/// while also seamlessly falling back to process environment variables.
public final class CredentialStore: @unchecked Sendable {
    public static let shared = CredentialStore()

    public enum AccountKey: String, Codable, CaseIterable, Sendable {
        case deepSeekAPIKey = "deepseek_api_key"
        case openAIAPIKey = "openai_api_key"
        case customAPIKey = "custom_api_key"
        case siliconFlowAPIKey = "siliconflow_api_key"
        case groqAPIKey = "groq_api_key"
        case customASRAPIKey = "custom_asr_api_key"
    }

    private let lock = NSLock()
    private let fileURL: URL
    private var cache: [String: String] = [:]

    public init(customDirectory: URL? = nil) {
        let baseDir: URL
        if let customDirectory {
            baseDir = customDirectory
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
            baseDir = appSupport.appendingPathComponent("FlickHalo", isDirectory: true)
        }
        try? FileManager.default.createDirectory(at: baseDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        self.fileURL = baseDir.appendingPathComponent("credentials.json")
        self.cache = Self.loadFromDisk(url: self.fileURL)
    }

    public func apiKey(for account: AccountKey) -> String {
        let stored = lock.withLock {
            cache[account.rawValue]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        }

        if !stored.isEmpty {
            return stored
        }

        let env = ProcessInfo.processInfo.environment
        switch account {
        case .deepSeekAPIKey:
            return env["DEEPSEEK_API_KEY"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        case .openAIAPIKey:
            return env["OPENAI_API_KEY"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        case .customAPIKey:
            return env["CUSTOM_LLM_API_KEY"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        case .siliconFlowAPIKey:
            return env["SILICONFLOW_API_KEY"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        case .groqAPIKey:
            return env["GROQ_API_KEY"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        case .customASRAPIKey:
            return env["CUSTOM_ASR_API_KEY"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        }
    }

    public func setAPIKey(_ value: String, for account: AccountKey) {
        let cleaned = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let snapshot: [String: String] = lock.withLock {
            if cleaned.isEmpty {
                cache.removeValue(forKey: account.rawValue)
            } else {
                cache[account.rawValue] = cleaned
            }
            return cache
        }

        Self.saveToDisk(snapshot, url: fileURL)
    }

    private static func loadFromDisk(url: URL) -> [String: String] {
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([String: String].self, from: data) else {
            return [:]
        }
        return decoded
    }

    private static func saveToDisk(_ dict: [String: String], url: URL) {
        guard let data = try? JSONEncoder().encode(dict) else { return }
        try? data.write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
