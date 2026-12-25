import CRime
import Foundation

package struct Composition: Equatable, Sendable {
    package var raw = ""
    package var preedit = ""
    package var words = [String]()
    package var commit = ""
    package init() {}
}

package enum PinyinAction: Sendable { case letter(String), backspace, pick(Int), cancel }
package protocol PinyinEngine: Sendable {
    func process(_ action: PinyinAction) async throws -> Composition
}

package actor RimePinyin: PinyinEngine {
    package static let shared = RimePinyin()
    private init() {}
    private var root: URL?
    private enum Failure: Error { case unavailable, invalidKey, selection, tooLong }

    package func prepare(directory: URL? = nil) throws {
        guard root == nil else { return }
        let bundle = Bundle.main
        let data: URL, lib: URL
        if bundle.bundleURL.pathExtension == "app" {
            data = bundle.resourceURL!.appendingPathComponent("Rime")
            lib = bundle.privateFrameworksURL!.appendingPathComponent("librime.1.dylib")
        } else {
            // SwiftPM executables live beneath the checkout's .build directory.
            guard var path = bundle.executableURL?.resolvingSymlinksInPath() else { throw Failure.unavailable }
            while path.pathComponents.count > 1 && path.lastPathComponent != ".build" {
                path.deleteLastPathComponent()
            }
            guard path.lastPathComponent == ".build" else { throw Failure.unavailable }
            let vendor = path.deletingLastPathComponent().appendingPathComponent("Vendor")
            data = vendor.appendingPathComponent("Rime")
            lib = vendor.appendingPathComponent("librime.1.dylib")
        }
        let base = directory ?? URL.applicationSupportDirectory.appendingPathComponent("FlickHalo/Keyboard")
        let user = base.appendingPathComponent("Learning")
        try FileManager.default.createDirectory(at: user, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        guard fh_open(lib.path, data.path, user.path) else { throw Failure.unavailable }
        root = base
    }

    package func shutdown() {
        fh_close()
        root = nil
    }

    package func resetLearning() throws {
        try prepare()
        guard let base = root else { return }
        shutdown()
        try FileManager.default.removeItem(at: base.appendingPathComponent("Learning"))
        try prepare(directory: base)
    }

    package func process(_ action: PinyinAction) throws -> Composition {
        try prepare()
        switch action {
        case .letter(let ch):
            guard let byte = ch.utf8.first, ch.utf8.count == 1, (97...122).contains(byte) || byte == 39 else {
                throw Failure.invalidKey
            }
            guard (fh_input().map { strlen($0) } ?? 0) < 80 else { throw Failure.tooLong }
            guard fh_type(Int32(byte)) else { throw Failure.invalidKey }
        case .backspace: _ = fh_type(0xff08)
        case .pick(let index):
            guard let n = UInt32(exactly: index), fh_select(n) else { throw Failure.selection }
        case .cancel: fh_clear()
        }
        var result = Composition()
        result.raw = fh_input().map { String(cString: $0) } ?? ""
        withUnsafeMutablePointer(to: &result) { buffer in
            fh_read(buffer, { context, kind, pointer in
                guard let context, let pointer else { return }
                let value = String(cString: pointer)
                let output = context.assumingMemoryBound(to: Composition.self)
                switch kind {
                case 0: output.pointee.commit = value
                case 1: output.pointee.preedit = value
                default: output.pointee.words.append(value)
                }
            }, 96)
        }
        return result
    }
}
