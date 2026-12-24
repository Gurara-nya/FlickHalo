import AppKit

extension OrbApplication {
    /// Launch only local applications, never evaluate the display name as a command.
    @MainActor
    package init?(url: URL) {
        guard url.isFileURL, url.pathExtension.lowercased() == "app",
              let bundle = Bundle(url: url), let id = bundle.bundleIdentifier, !id.isEmpty,
              let executable = bundle.executableURL,
              FileManager.default.isExecutableFile(atPath: executable.path) else { return nil }
        let display = FileManager.default.displayName(atPath: url.path)
        let name = display.hasSuffix(".app") ? String(display.dropLast(4)) : display
        self.init(bundleID: id, path: url.standardizedFileURL.path, name: name)
    }

    @MainActor
    package var resolvedURL: URL? {
        if let path, path.hasPrefix("/") {
            let candidate = URL(fileURLWithPath: path, isDirectory: true)
            if OrbApplication(url: candidate)?.bundleID == bundleID { return candidate }
        }
        // A bundle may have moved since its slot was configured.
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID),
              OrbApplication(url: url)?.bundleID == bundleID else { return nil }
        return url
    }

    @MainActor
    package func open() async throws {
        guard let url = resolvedURL else { throw CocoaError(.fileNoSuchFile) }
        let options = NSWorkspace.OpenConfiguration()
        options.activates = true
        options.createsNewApplicationInstance = false
        _ = try await NSWorkspace.shared.openApplication(at: url, configuration: options)
    }

    @MainActor
    var icon: NSImage? {
        let identifier = (path ?? bundleID) as NSString
        if let image = Self.icons.object(forKey: identifier) { return image }
        guard let url = resolvedURL else { return nil }
        let image = NSWorkspace.shared.icon(forFile: url.path)
        Self.icons.setObject(image, forKey: identifier)
        return image
    }

    @MainActor private static let icons: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 48
        return cache
    }()
}
