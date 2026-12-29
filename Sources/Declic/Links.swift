import Foundation

/// A `declic://` link, so that Raycast, Shortcuts or a script can start a capture:
/// `declic://capture-area`, `declic://capture-area?then=copy`, `declic://annotate-clipboard`…
enum DeclicLink: Equatable {
    case action(ShortcutAction, then: DeliveryAction)
    case annotateClipboard

    static let scheme = "declic"

    private static let names: [(name: String, action: ShortcutAction)] = [
        ("all-in-one", .allInOne),
        ("capture-area", .captureArea),
        ("capture-previous-area", .capturePreviousArea),
        ("capture-fullscreen", .captureFullscreen),
        ("capture-window", .captureWindow),
        ("capture-scrolling", .scrollingCapture),
        ("capture-text", .captureText),
        ("record", .recordVideo),
        ("history", .history),
    ]

    /// Captures that can be copied or saved straight away, whatever the settings say.
    static func acceptsThen(_ action: ShortcutAction) -> Bool {
        [.captureArea, .capturePreviousArea, .captureFullscreen, .captureWindow].contains(action)
    }

    /// nil for anything that isn't exactly one of Declic's links.
    init?(_ url: URL) {
        guard url.scheme?.lowercased() == Self.scheme, let host = url.host()?.lowercased(),
              url.path().isEmpty || url.path() == "/" else { return nil }
        if host == "annotate-clipboard" {
            self = .annotateClipboard
            return
        }
        guard let action = Self.names.first(where: { $0.name == host })?.action else { return nil }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        switch items.first(where: { $0.name == "then" })?.value {
        case nil: self = .action(action, then: .settings)
        case "copy" where Self.acceptsThen(action): self = .action(action, then: .copy)
        case "save" where Self.acceptsThen(action): self = .action(action, then: .save)
        default: return nil
        }
    }

    var string: String {
        switch self {
        case .annotateClipboard:
            return "\(Self.scheme)://annotate-clipboard"
        case .action(let action, let then):
            let name = Self.names.first { $0.action == action }?.name ?? ""
            let suffix = then == .copy ? "?then=copy" : then == .save ? "?then=save" : ""
            return "\(Self.scheme)://\(name)\(suffix)"
        }
    }
}
