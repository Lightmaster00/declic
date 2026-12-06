import AppKit
import Carbon
import SwiftUI
@preconcurrency import Vision

// MARK: - Text recognition (OCR)

enum TextRecognizer {
    /// Recognizes the text in an image, on the device (Vision). Lines are joined with line breaks.
    static func recognize(_ image: CGImage) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.usesLanguageCorrection = true
                request.automaticallyDetectsLanguage = true
                let handler = VNImageRequestHandler(cgImage: upscaledIfSmall(image), options: [:])
                do {
                    try handler.perform([request])
                    let observations = request.results ?? []
                    let lines = orderedLines(observations.compactMap { obs in
                        obs.topCandidates(1).first.map { (text: $0.string, box: obs.boundingBox) }
                    })
                    continuation.resume(returning: lines.joined(separator: "\n"))
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    /// Reading order: top to bottom, then left to right for pieces on the same line.
    /// Boxes are normalized, origin at the bottom left (Vision).
    static func orderedLines(_ items: [(text: String, box: CGRect)]) -> [String] {
        let sorted = items.sorted { $0.box.midY > $1.box.midY }
        var rows: [[(text: String, box: CGRect)]] = []
        for item in sorted {
            if let last = rows.last?.first,
               abs(last.box.midY - item.box.midY) < min(last.box.height, item.box.height) * 0.5 {
                rows[rows.count - 1].append(item)
            } else {
                rows.append([item])
            }
        }
        return rows.map { row in
            row.sorted { $0.box.minX < $1.box.minX }.map(\.text).joined(separator: " ")
        }
    }

    /// Small captures (a word, a line) are recognized better once enlarged.
    private static func upscaledIfSmall(_ image: CGImage) -> CGImage {
        guard image.height < 64 || image.width < 64 else { return image }
        let k = 3
        guard let ctx = CGContext(data: nil, width: image.width * k, height: image.height * k,
                                  bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return image }
        ctx.interpolationQuality = .high
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: ctx.width, height: ctx.height))
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: ctx.width, height: ctx.height))
        return ctx.makeImage() ?? image
    }
}

// MARK: - Aspect ratios and sizes

enum AspectChoice: String, CaseIterable, Identifiable {
    case free, square = "1:1", fourThree = "4:3", threeTwo = "3:2", sixteenNine = "16:9",
         nineSixteen = "9:16", twentyOneNine = "21:9"

    var id: String { rawValue }

    /// Width / height, nil when free.
    var ratio: CGFloat? {
        switch self {
        case .free: return nil
        case .square: return 1
        case .fourThree: return 4.0 / 3.0
        case .threeTwo: return 3.0 / 2.0
        case .sixteenNine: return 16.0 / 9.0
        case .nineSixteen: return 9.0 / 16.0
        case .twentyOneNine: return 21.0 / 9.0
        }
    }

    var title: String { self == .free ? S.aspectFree : rawValue }
}

/// Common sizes, in pixels.
enum SizePreset {
    static let all: [CGSize] = [
        CGSize(width: 640, height: 480),
        CGSize(width: 800, height: 600),
        CGSize(width: 1280, height: 720),
        CGSize(width: 1920, height: 1080),
        CGSize(width: 2560, height: 1440),
        CGSize(width: 1080, height: 1080),
        CGSize(width: 1080, height: 1350),
        CGSize(width: 1080, height: 1920),
    ]

    static func title(_ size: CGSize) -> String { "\(Int(size.width)) × \(Int(size.height))" }
}

// MARK: - Controller

/// All-in-One mode: one shortcut, then every kind of capture from the same bar
/// (area, text, window, full screen, scrolling, video, GIF), with self-timer,
/// exact size, locked aspect ratio, and direct copy (⌘C) or save (⌘S).
@MainActor
final class AllInOneController {
    static let shared = AllInOneController()

    enum Action {
        case capture, copy, save, text, window, fullscreen, scrolling, video, gif
    }

    private let model = AllInOneModel()
    private var picker: RecordAreaPicker?
    private var panel: FloatingPanel?
    private var keys: [UInt32?] = []
    private var lastArea: AreaResult?

    var isOpen: Bool { panel != nil }

    func toggle() {
        if isOpen { close() } else { open() }
    }

    func open() {
        let recording = RecordingController.shared
        guard !isOpen, !CaptureCoordinator.shared.busy, !recording.isRecording, !recording.isChoosing else { return }
        let screen = NSScreen.underMouse
        let aspect = AspectChoice(rawValue: UserDefaults.standard.string(forKey: PrefKey.aioAspect) ?? "") ?? .free

        let picker = RecordAreaPicker(initial: lastArea, hint: S.hintAllInOne)
        picker.onChange = { [weak self] area in
            guard let self else { return }
            if let area { self.lastArea = area }
            self.updateSize(area)
        }
        picker.onConfirm = { [weak self] in self?.perform(.capture) }
        self.picker = picker
        picker.setAspectRatio(aspect.ratio)
        updateSize(picker.current)

        let view = AllInOneView(
            model: model,
            onAction: { [weak self] action in self?.perform(action) },
            onAspect: { [weak self] choice in self?.setAspect(choice) },
            onSize: { [weak self] size in self?.picker?.setPixelSize(size) },
            onCustomSize: { [weak self] in self?.askCustomSize() },
            onClose: { [weak self] in self?.close() }
        )
        let host = FirstMouseHostingView(rootView: view)
        let size = host.fittingSize
        host.frame = CGRect(origin: .zero, size: size)
        let panel = FloatingPanel(size: size)
        panel.level = .aboveOverlay
        panel.contentView = host
        let vf = screen.visibleFrame
        let frame = CGRect(x: vf.midX - size.width / 2, y: vf.minY + 36, width: size.width, height: size.height)
        panel.setFrame(frame.offsetBy(dx: 0, dy: -16), display: false)
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.2
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.25, 1)
            panel.animator().setFrame(frame, display: true)
            panel.animator().alphaValue = 1
        }
        self.panel = panel
        registerKeys()
    }

    func close() {
        unregisterKeys()
        picker?.close()
        picker = nil
        panel?.orderOut(nil)
        panel = nil
    }

    private func registerKeys() {
        unregisterKeys()
        let center = HotKeyCenter.shared
        keys = [
            center.register(keyCode: kVK_Escape, modifiers: 0) { [weak self] in self?.back() },
            center.register(keyCode: kVK_Return, modifiers: 0) { [weak self] in self?.perform(.capture) },
            center.register(keyCode: kVK_ANSI_KeypadEnter, modifiers: 0) { [weak self] in self?.perform(.capture) },
            center.register(keyCode: kVK_ANSI_C, modifiers: cmdKey) { [weak self] in self?.perform(.copy) },
            center.register(keyCode: kVK_ANSI_S, modifiers: cmdKey) { [weak self] in self?.perform(.save) },
        ]
    }

    private func unregisterKeys() {
        for key in keys { HotKeyCenter.shared.unregister(key) }
        keys = []
    }

    /// Escape: clears the selection, otherwise closes the bar.
    private func back() {
        if let picker, picker.clearSelection() { return }
        close()
    }

    private func updateSize(_ area: AreaResult?) {
        model.hasSelection = area != nil
        if let area {
            let scale = area.shot.screen.backingScaleFactor
            model.sizeLabel = SizePreset.title(CGSize(width: (area.rect.width * scale).rounded(),
                                                      height: (area.rect.height * scale).rounded()))
        } else {
            model.sizeLabel = S.fullScreenShort
        }
    }

    private func setAspect(_ choice: AspectChoice) {
        UserDefaults.standard.set(choice.rawValue, forKey: PrefKey.aioAspect)
        model.aspect = choice
        picker?.setAspectRatio(choice.ratio)
    }

    /// Exact size typed by the user (pixels).
    private func askCustomSize() {
        unregisterKeys()
        defer { if isOpen { registerKeys() } }

        let alert = NSAlert()
        alert.messageText = S.customSize
        alert.informativeText = S.customSizeHelp
        let width = NSTextField(frame: CGRect(x: 0, y: 0, width: 80, height: 24))
        let height = NSTextField(frame: CGRect(x: 100, y: 0, width: 80, height: 24))
        let times = NSTextField(labelWithString: "×")
        times.frame = CGRect(x: 84, y: 3, width: 14, height: 18)
        let current = picker?.current
        let scale = current?.shot.screen.backingScaleFactor ?? NSScreen.underMouse.backingScaleFactor
        width.stringValue = String(Int((current?.rect.width ?? 640) * scale))
        height.stringValue = String(Int((current?.rect.height ?? 480) * scale))
        let accessory = NSView(frame: CGRect(x: 0, y: 0, width: 180, height: 24))
        accessory.addSubview(width)
        accessory.addSubview(times)
        accessory.addSubview(height)
        alert.accessoryView = accessory
        alert.addButton(withTitle: S.ok)
        alert.addButton(withTitle: S.cancel)
        alert.window.level = .aboveOverlay
        alert.window.initialFirstResponder = width
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn,
              let w = Int(width.stringValue.trimmingCharacters(in: .whitespaces)),
              let h = Int(height.stringValue.trimmingCharacters(in: .whitespaces)),
              w >= 8, h >= 8 else { return }
        // An exact size frees the aspect ratio unless it matches.
        if let ratio = model.aspect.ratio, abs(CGFloat(w) / CGFloat(h) - ratio) > 0.01 {
            setAspect(.free)
        }
        picker?.setPixelSize(CGSize(width: w, height: h))
    }

    private func perform(_ action: Action) {
        guard isOpen else { return }
        let area = picker?.current
        let screen = area?.shot.screen ?? NSScreen.underMouse
        let timer = model.timer
        close()

        let coordinator = CaptureCoordinator.shared
        switch action {
        case .capture: coordinator.capture(area: area, screen: screen, delay: timer, action: .settings)
        case .copy: coordinator.capture(area: area, screen: screen, delay: timer, action: .copy)
        case .save: coordinator.capture(area: area, screen: screen, delay: timer, action: .save)
        case .text: coordinator.capture(area: area, screen: screen, delay: timer, action: .text)
        case .fullscreen: coordinator.capture(area: nil, screen: screen, delay: timer, action: .settings)
        case .window: coordinator.captureWindow(delay: timer)
        case .scrolling: ScrollCaptureController.shared.start()
        case .video: RecordingController.shared.record(area: area, screen: screen, format: .mp4)
        case .gif: RecordingController.shared.record(area: area, screen: screen, format: .gif)
        }
    }
}

// MARK: - Bar

final class AllInOneModel: ObservableObject {
    @Published var hasSelection = false
    @Published var sizeLabel = ""
    @Published var aspect: AspectChoice = AspectChoice(rawValue: UserDefaults.standard.string(forKey: PrefKey.aioAspect) ?? "") ?? .free
    var timer: Int { UserDefaults.standard.integer(forKey: PrefKey.aioTimer) }
}

@MainActor
struct AllInOneView: View {
    @ObservedObject var model: AllInOneModel
    let onAction: (AllInOneController.Action) -> Void
    let onAspect: (AspectChoice) -> Void
    let onSize: (CGSize) -> Void
    let onCustomSize: () -> Void
    let onClose: () -> Void

    @AppStorage(PrefKey.aioTimer) private var timer = 0

    var body: some View {
        HStack(spacing: 10) {
            HUDIconButton(symbol: "xmark", help: "\(S.cancel) (Esc)", action: onClose)

            HStack(spacing: 2) {
                AIOTile(symbol: "camera.viewfinder", title: S.aioImage, help: "\(S.aioImage) (↩)") { onAction(.capture) }
                AIOTile(symbol: "text.viewfinder", title: S.aioText, help: S.captureText) { onAction(.text) }
                AIOTile(symbol: "macwindow", title: S.modeApp, help: S.captureWindow) { onAction(.window) }
                AIOTile(symbol: "display", title: S.modeFullscreen, help: S.captureFullscreen) { onAction(.fullscreen) }
                AIOTile(symbol: "arrow.up.and.down.text.horizontal", title: S.aioScroll, help: S.scrollingCapture) { onAction(.scrolling) }
            }

            HUDDivider()

            HStack(spacing: 2) {
                AIOTile(symbol: "record.circle", title: S.video, help: S.video, tint: .red) { onAction(.video) }
                AIOTile(symbol: "photo.stack", title: "GIF", help: "GIF") { onAction(.gif) }
            }

            HUDDivider()

            VStack(alignment: .leading, spacing: 4) {
                Menu {
                    Section(S.size) {
                        ForEach(SizePreset.all.indices, id: \.self) { i in
                            Button(SizePreset.title(SizePreset.all[i])) { onSize(SizePreset.all[i]) }
                        }
                    }
                    Divider()
                    Button(S.customSize + "…", action: onCustomSize)
                } label: {
                    Label(model.sizeLabel, systemImage: "ruler")
                        .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help(S.size)

                HStack(spacing: 10) {
                    Menu {
                        Picker(S.aspectRatio, selection: Binding(get: { model.aspect }, set: { onAspect($0) })) {
                            ForEach(AspectChoice.allCases) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.inline)
                    } label: {
                        Label(model.aspect.title, systemImage: model.aspect == .free ? "lock.open" : "lock")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .help(S.aspectRatio)

                    Menu {
                        Picker(S.selfTimer, selection: $timer) {
                            Text(S.none).tag(0)
                            Text(S.seconds(3)).tag(3)
                            Text(S.seconds(5)).tag(5)
                            Text(S.seconds(10)).tag(10)
                        }
                        .pickerStyle(.inline)
                    } label: {
                        Label(timer == 0 ? S.off : "\(timer) s", systemImage: "timer")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .help(S.selfTimer)
                }
            }
            .foregroundColor(.white.opacity(0.9))
            .frame(minWidth: 150, alignment: .leading)

            HUDDivider()

            HUDIconButton(symbol: "doc.on.doc", help: "\(S.copy) (⌘C)") { onAction(.copy) }
            HUDIconButton(symbol: "square.and.arrow.down", help: "\(S.save) (⌘S)") { onAction(.save) }
            HUDTextButton(title: S.aioCapture, symbol: "camera.fill") { onAction(.capture) }
                .help("\(S.aioCapture) (↩)")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .hudBackground(cornerRadius: 20)
        .padding(18)
    }
}

/// Square bar button: icon above a short caption.
private struct AIOTile: View {
    let symbol: String
    let title: String
    let help: String
    var tint: Color = .white
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: symbol)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundColor(tint)
                    .frame(height: 20)
                Text(title)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(.white.opacity(0.85))
                    .lineLimit(1)
            }
            .frame(width: 62, height: 48)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.white.opacity(hover ? 0.14 : 0)))
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(PressableStyle())
        .onHover { hover = $0 }
        .animation(.easeOut(duration: 0.12), value: hover)
        .help(help)
    }
}
