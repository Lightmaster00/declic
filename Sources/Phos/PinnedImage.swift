import AppKit

/// Where a capture pinned to the screen first appears.
enum PinGeometry {
    /// At its original place when known and still on a screen, else centered on `visible`.
    /// Never larger than 80 % of `visible`, proportions kept.
    static func frame(pixelSize: CGSize, scale: CGFloat, origin: CGRect?, visible: CGRect) -> CGRect {
        var size = CGSize(width: pixelSize.width / max(scale, 1), height: pixelSize.height / max(scale, 1))
        let fit = min(1, visible.width * 0.8 / max(size.width, 1), visible.height * 0.8 / max(size.height, 1))
        size = CGSize(width: (size.width * fit).rounded(), height: (size.height * fit).rounded())
        if let origin, fit == 1, visible.intersects(origin) {
            return CGRect(origin: origin.origin, size: size)
        }
        return CGRect(x: (visible.midX - size.width / 2).rounded(), y: (visible.midY - size.height / 2).rounded(),
                      width: size.width, height: size.height)
    }

    /// The opacities offered in the window's menu.
    static let opacities: [CGFloat] = [1, 0.75, 0.5, 0.25]
}

/// A capture kept above the other windows, to compare or copy from: drag it, resize it from its edges,
/// change its opacity from its menu, close it with a double click or Escape.
@MainActor
final class PinnedImages {
    static let shared = PinnedImages()
    private var windows: [PinnedWindow] = []

    func pin(_ image: CGImage, scale: CGFloat, origin: CGRect?) {
        let screen = NSScreen.screens.first { origin.map($0.frame.intersects) ?? false } ?? NSScreen.main ?? NSScreen.screens.first
        guard let visible = screen?.visibleFrame else { return }
        let frame = PinGeometry.frame(pixelSize: CGSize(width: image.width, height: image.height), scale: scale, origin: origin, visible: visible)
        let window = PinnedWindow(image: image, frame: frame) { [weak self] closed in
            self?.windows.removeAll { $0 === closed }
        }
        windows.append(window)
        window.orderFrontRegardless()
        window.makeKey()
    }
}

final class PinnedWindow: NSPanel {
    private let image: CGImage
    private let onClose: (PinnedWindow) -> Void

    init(image: CGImage, frame: CGRect, onClose: @escaping (PinnedWindow) -> Void) {
        self.image = image
        self.onClose = onClose
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel, .resizable], backing: .buffered, defer: false)
        isFloatingPanel = true
        // A panel hides when its app is not active: this one stays, whatever app is in front.
        hidesOnDeactivate = false
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isMovableByWindowBackground = true
        hasShadow = true
        isReleasedWhenClosed = false
        contentAspectRatio = frame.size
        minSize = CGSize(width: 40, height: 40)
        let view = PinnedImageView(frame: CGRect(origin: .zero, size: frame.size))
        view.image = NSImage(cgImage: image, size: frame.size)
        view.imageScaling = .scaleProportionallyUpOrDown
        view.autoresizingMask = [.width, .height]
        view.wantsLayer = true
        view.layer?.cornerRadius = 6
        view.layer?.masksToBounds = true
        view.menu = makeMenu()
        view.onDoubleClick = { [weak self] in self?.close() }
        contentView = view
        setAccessibilityLabel(S.pinnedCapture)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not implemented") }

    override var canBecomeKey: Bool { true }

    override func cancelOperation(_ sender: Any?) { close() }

    override func close() {
        super.close()
        onClose(self)
    }

    private func makeMenu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(withTitle: S.copy, action: #selector(copyImage), keyEquivalent: "c").target = self
        let opacity = NSMenuItem(title: S.opacity, action: nil, keyEquivalent: "")
        let sub = NSMenu()
        for value in PinGeometry.opacities {
            let item = sub.addItem(withTitle: "\(Int(value * 100)) %", action: #selector(setOpacity(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = value
        }
        opacity.submenu = sub
        menu.addItem(opacity)
        menu.addItem(.separator())
        menu.addItem(withTitle: S.close, action: #selector(closeFromMenu), keyEquivalent: "w").target = self
        return menu
    }

    @objc private func copyImage() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.writeObjects([NSImage(cgImage: image, size: frame.size)])
    }

    @objc private func setOpacity(_ sender: NSMenuItem) {
        if let value = sender.representedObject as? CGFloat { alphaValue = value }
    }

    @objc private func closeFromMenu() { close() }
}

private final class PinnedImageView: NSImageView {
    var onDoubleClick: (() -> Void)?

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { onDoubleClick?(); return }
        window?.performDrag(with: event)
    }

    override var mouseDownCanMoveWindow: Bool { true }
}
