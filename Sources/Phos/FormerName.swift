import AppKit

/// The app used to be called Declic: an update installs it inside "Declic.app", so at the first
/// launch it renames its own bundle, then reopens. Same identifier and same signature, so macOS
/// keeps its permissions and settings.
enum FormerName {
    static let bundle = "Declic.app"
    static let newBundle = "Phos.app"

    /// Where the bundle should go; nil when there is nothing to do, or when that place is taken.
    static func destination(for app: URL, fileManager: FileManager = .default) -> URL? {
        guard app.lastPathComponent == bundle else { return nil }
        let target = app.deletingLastPathComponent().appendingPathComponent(newBundle, isDirectory: true)
        return fileManager.fileExists(atPath: target.path) ? nil : target
    }

    /// True when the app was renamed: this process must end, the renamed app is about to open.
    static func renameBundle(at app: URL = Bundle.main.bundleURL) -> Bool {
        guard let target = destination(for: app) else { return false }
        do {
            try FileManager.default.moveItem(at: app, to: target)
        } catch {
            NSLog("Phos: could not rename the app: \(error)") // works as well under its old file name
            return false
        }
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", "sleep 1; /usr/bin/open \"$0\"", target.path]
        do {
            try task.run()
            return true
        } catch {
            try? FileManager.default.moveItem(at: target, to: app)
            return false
        }
    }
}
