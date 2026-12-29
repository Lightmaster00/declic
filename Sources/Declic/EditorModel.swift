import AppKit
import CoreImage
import UniformTypeIdentifiers

enum EditorTool: String, CaseIterable, Identifiable {
    case select, arrow, line, rectangle, ellipse, pen, text, highlight, spotlight, pixelate, counter, crop

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .select: return "cursorarrow"
        case .arrow: return "arrow.up.right"
        case .line: return "line.diagonal"
        case .rectangle: return "rectangle"
        case .ellipse: return "circle"
        case .pen: return "scribble.variable"
        case .text: return "textformat"
        case .highlight: return "highlighter"
        case .spotlight: return "flashlight.on.fill"
        case .pixelate: return "checkerboard.rectangle"
        case .counter: return "1.circle"
        case .crop: return "crop"
        }
    }

    var shortcut: String {
        switch self {
        case .select: return "V"
        case .arrow: return "A"
        case .line: return "L"
        case .rectangle: return "R"
        case .ellipse: return "O"
        case .pen: return "D"
        case .text: return "T"
        case .highlight: return "H"
        case .spotlight: return "S"
        case .pixelate: return "P"
        case .counter: return "N"
        case .crop: return "C"
        }
    }

    var label: String {
        let name: String
        switch self {
        case .select: name = S.toolSelect
        case .arrow: name = S.toolArrow
        case .line: name = S.toolLine
        case .rectangle: name = S.toolRectangle
        case .ellipse: name = S.toolEllipse
        case .pen: name = S.toolPen
        case .text: name = S.toolText
        case .highlight: name = S.toolHighlight
        case .spotlight: name = S.toolSpotlight
        case .pixelate: name = S.toolPixelate
        case .counter: name = S.toolCounter
        case .crop: name = S.toolCrop
        }
        return "\(name) (\(shortcut))"
    }

    static func forKey(_ key: String) -> EditorTool? {
        allCases.first { $0.shortcut.lowercased() == key }
    }
}

enum AnnotationKind: Equatable {
    case arrow, line, rectangle, ellipse, highlight, spotlight, pixelate
    /// Freehand stroke: points relative to the annotation's rectangle (0…1), so it moves and resizes like a shape.
    case pen([CGPoint])
    case text(String)
    case counter(Int)
}

/// Annotation, in image pixels, origin at top left.
struct Annotation: Identifiable {
    var id = UUID()
    var kind: AnnotationKind
    var start: CGPoint
    var end: CGPoint
    var color: NSColor
    var width: CGFloat
    /// Rectangles and ellipses: filled instead of outlined (a filled rectangle hides for good what is under it).
    var filled = false

    var rect: CGRect {
        CGRect(x: min(start.x, end.x), y: min(start.y, end.y),
               width: abs(end.x - start.x), height: abs(end.y - start.y))
    }

    /// Freehand stroke through `points` (image pixels).
    static func pen(through points: [CGPoint], color: NSColor, width: CGFloat) -> Annotation {
        let xs = points.map(\.x), ys = points.map(\.y)
        let r = CGRect(x: xs.min() ?? 0, y: ys.min() ?? 0,
                       width: (xs.max() ?? 0) - (xs.min() ?? 0), height: (ys.max() ?? 0) - (ys.min() ?? 0))
        let unit = points.map {
            CGPoint(x: r.width > 0 ? ($0.x - r.minX) / r.width : 0.5, y: r.height > 0 ? ($0.y - r.minY) / r.height : 0.5)
        }
        return Annotation(kind: .pen(unit), start: r.origin, end: CGPoint(x: r.maxX, y: r.maxY), color: color, width: width)
    }

    /// Points of a freehand stroke, back in image pixels.
    static func penPoints(_ unit: [CGPoint], in r: CGRect) -> [CGPoint] {
        unit.map { CGPoint(x: r.minX + $0.x * r.width, y: r.minY + $0.y * r.height) }
    }
}

enum EditorPalette {
    static let colors: [NSColor] = [
        .systemRed, .systemOrange, .systemYellow, .systemGreen,
        .systemBlue, .systemPurple, .black, .white,
    ]
}

@MainActor
final class EditorState: ObservableObject {
    @Published var tool: EditorTool = .arrow
    @Published var color: NSColor = .systemRed {
        didSet {
            updateSelected { $0.color = color }
            if !syncing { Self.savedColor = color }
        }
    }
    @Published var widthLevel: Int = 2 {
        didSet {
            updateSelected { $0.width = strokeWidth }
            if !syncing { UserDefaults.standard.set(widthLevel, forKey: PrefKey.editorWidth) }
        }
    }
    @Published var filled = false {
        didSet {
            guard let a = annotations.first(where: { $0.id == selectedID }), a.kind == .rectangle || a.kind == .ellipse else { return }
            updateSelected { $0.filled = filled }
        }
    }
    /// Text being edited in place (hidden meanwhile).
    @Published var editingID: UUID?
    @Published private(set) var image: CGImage
    @Published var annotations: [Annotation] = []
    @Published var selectedID: UUID?
    @Published var draft: Annotation?
    @Published var cropRect: CGRect?
    @Published var toast: String?
    /// Background, padding, corners and shadow around the screenshot (remembered).
    @Published var backdrop = Backdrop.saved {
        didSet { Backdrop.saved = backdrop }
    }
    /// Zoom relative to the fitted image (1 = fit), and view offset in points.
    @Published var zoom: CGFloat = 1
    @Published var pan: CGPoint = .zero
    /// Actual zoom in % (100% = actual size), updated by the canvas.
    @Published var zoomPercent: Int = 100

    /// Pixels per point of the capture (2 on a Retina display).
    let pixelScale: CGFloat

    private struct Snapshot {
        let image: CGImage
        let annotations: [Annotation]
        let nextCounter: Int
    }

    private var nextCounter = 1
    /// True while the controls take the values of the selected annotation, or the saved ones.
    private var syncing = false
    private var revision = 0
    private var exportedRevision = 0
    private var undoStack: [Snapshot] = []
    private var redoStack: [Snapshot] = []
    private var pixelatedCache: CGImage?

    init(image: CGImage, scale: CGFloat) {
        self.image = image
        self.pixelScale = max(1, scale)
        syncing = true
        color = Self.savedColor
        let level = UserDefaults.standard.integer(forKey: PrefKey.editorWidth)
        if (1...4).contains(level) { widthLevel = level }
        syncing = false
    }

    /// Last color used: one of the palette, or any other color as sRGB hex.
    private static var savedColor: NSColor {
        get {
            guard let stored = UserDefaults.standard.string(forKey: PrefKey.editorColor) else { return .systemRed }
            if let index = Int(stored), EditorPalette.colors.indices.contains(index) { return EditorPalette.colors[index] }
            return NSColor(hex: stored) ?? .systemRed
        }
        set {
            let stored = EditorPalette.colors.firstIndex(of: newValue).map(String.init) ?? newValue.hexString
            UserDefaults.standard.set(stored, forKey: PrefKey.editorColor)
        }
    }

    /// Annotations or a crop that were neither saved nor copied since the last change.
    var hasUnsavedChanges: Bool { canUndo && revision != exportedRevision }

    private func markExported() { exportedRevision = revision }

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }
    var imageSize: CGSize { CGSize(width: image.width, height: image.height) }
    var imageBounds: CGRect { CGRect(origin: .zero, size: imageSize) }

    var strokeWidth: CGFloat {
        Self.strokeLevels[min(max(widthLevel, 1), 4) - 1] * pixelScale
    }

    private static let strokeLevels: [CGFloat] = [2, 3, 5, 8]

    // MARK: History

    private var snapshot: Snapshot {
        Snapshot(image: image, annotations: annotations, nextCounter: nextCounter)
    }

    func registerUndo() {
        undoStack.append(snapshot)
        if undoStack.count > 200 { undoStack.removeFirst() }
        redoStack.removeAll()
        revision += 1
    }

    private func restore(_ s: Snapshot) {
        if s.image !== image { pixelatedCache = nil }
        image = s.image
        annotations = s.annotations
        nextCounter = s.nextCounter
        selectedID = nil
    }

    func undo() {
        guard let s = undoStack.popLast() else { return }
        redoStack.append(snapshot)
        restore(s)
        revision += 1
    }

    func redo() {
        guard let s = redoStack.popLast() else { return }
        undoStack.append(snapshot)
        restore(s)
        revision += 1
    }

    // MARK: Annotations

    func makeAnnotation(_ kind: AnnotationKind, at p: CGPoint) -> Annotation {
        Annotation(kind: kind, start: p, end: p, color: color, width: strokeWidth,
                   filled: filled && (kind == .rectangle || kind == .ellipse))
    }

    func takeCounterValue() -> Int {
        defer { nextCounter += 1 }
        return nextCounter
    }

    func add(_ annotation: Annotation) {
        registerUndo()
        annotations.append(annotation)
    }

    func moveAnnotation(_ id: UUID, dx: CGFloat, dy: CGFloat) {
        guard let i = annotations.firstIndex(where: { $0.id == id }) else { return }
        annotations[i].start.x += dx
        annotations[i].start.y += dy
        annotations[i].end.x += dx
        annotations[i].end.y += dy
    }

    func deleteSelected() {
        guard let id = selectedID, let i = annotations.firstIndex(where: { $0.id == id }) else { return }
        registerUndo()
        annotations.remove(at: i)
        selectedID = nil
    }

    /// Selects an annotation: the color, width and fill controls show its values.
    func select(_ id: UUID?) {
        selectedID = nil
        if let a = annotations.first(where: { $0.id == id }) {
            syncing = true
            color = a.color
            let levels = (1...4).map { Self.strokeLevels[$0 - 1] * pixelScale }
            if let level = levels.firstIndex(of: a.width) { widthLevel = level + 1 }
            if a.kind == .rectangle || a.kind == .ellipse { filled = a.filled }
            syncing = false
        }
        selectedID = id
    }

    /// Copy of the selected annotation, slightly offset, which becomes the selected one.
    func duplicateSelected() {
        guard var copy = annotations.first(where: { $0.id == selectedID }) else { return }
        copy.id = UUID()
        add(copy)
        moveAnnotation(copy.id, dx: 12 * pixelScale, dy: 12 * pixelScale)
        select(copy.id)
    }

    func nudgeSelected(dx: CGFloat, dy: CGFloat, undoable: Bool) {
        guard let id = selectedID else { return }
        if undoable { registerUndo() }
        moveAnnotation(id, dx: dx, dy: dy)
    }

    /// Drags one of the handles of `original` to `p`.
    func resize(_ original: Annotation, handle: Int, to p: CGPoint) {
        guard let i = annotations.firstIndex(where: { $0.id == original.id }) else { return }
        annotations[i] = AnnotationRenderer.resized(original, handle: handle, to: p, scale: pixelScale)
    }

    /// New text of an existing annotation (empty: the annotation goes away).
    func setText(_ text: String, of id: UUID) {
        guard let i = annotations.firstIndex(where: { $0.id == id }), annotations[i].kind != .text(text) else { return }
        registerUndo()
        if text.isEmpty {
            annotations.remove(at: i)
            if selectedID == id { selectedID = nil }
        } else {
            annotations[i].kind = .text(text)
        }
    }

    private func updateSelected(_ change: (inout Annotation) -> Void) {
        guard !syncing, let id = selectedID, let i = annotations.firstIndex(where: { $0.id == id }) else { return }
        registerUndo()
        change(&annotations[i])
    }

    func applyCrop(_ rect: CGRect) {
        let r = rect.intersection(imageBounds).integral
        guard r.width >= 2, r.height >= 2, let cropped = image.cropping(to: r) else { return }
        registerUndo()
        image = cropped
        pixelatedCache = nil
        annotations = annotations.map { a in
            var a = a
            a.start.x -= r.minX; a.start.y -= r.minY
            a.end.x -= r.minX; a.end.y -= r.minY
            return a
        }
        selectedID = nil
    }

    /// Pixelated version of the whole image (only the blurred areas show it).
    func pixelatedImage() -> CGImage? {
        if let pixelatedCache { return pixelatedCache }
        let input = CIImage(cgImage: image)
        guard let filter = CIFilter(name: "CIPixellate") else { return nil }
        filter.setValue(input.clampedToExtent(), forKey: kCIInputImageKey)
        filter.setValue(max(8 * pixelScale, CGFloat(image.width) / 120), forKey: kCIInputScaleKey)
        guard let output = filter.outputImage?.cropped(to: input.extent),
              let cg = CIContext().createCGImage(output, from: input.extent) else { return nil }
        pixelatedCache = cg
        return cg
    }

    // MARK: Export

    /// Image as exported: annotations, then the backdrop.
    func renderFinal() -> CGImage? {
        guard let flat = renderFlattened() else { return nil }
        return backdrop.apply(to: flat, scale: pixelScale)
    }

    /// Size of the exported image (pixels).
    var finalSize: CGSize {
        backdrop.enabled ? Backdrop.layout(content: imageSize, backdrop: backdrop).canvas : imageSize
    }

    func renderFlattened() -> CGImage? {
        let w = image.width, h = image.height
        let space: CGColorSpace = {
            if let cs = image.colorSpace, cs.model == .rgb, cs.supportsOutput { return cs }
            return CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        }()
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: 1, y: -1)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        AnnotationRenderer.draw(state: self, in: ctx, includeDraft: false, showSelection: false)
        NSGraphicsContext.restoreGraphicsState()
        return ctx.makeImage()
    }

    func copyToClipboard() {
        guard let img = renderFinal() else { return }
        Clipboard.copy(image: img, scale: pixelScale)
        markExported()
        flash(S.copied)
    }

    /// False when the image could not be written.
    @discardableResult
    func saveToFolder() -> Bool {
        guard let img = renderFinal() else { return false }
        do {
            let url = try FileUtil.savePNG(img)
            markExported()
            flash(S.saved(url.lastPathComponent))
            return true
        } catch {
            flash(S.error(error.localizedDescription))
            return false
        }
    }

    func saveAs(from window: NSWindow?) {
        guard let img = renderFinal() else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "\(Prefs.shared.screenshotPrefix) \(FileUtil.timestamp()).png"
        panel.directoryURL = Prefs.shared.saveFolder
        let handler: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard response == .OK, let url = panel.url, let data = FileUtil.pngData(img) else { return }
            do {
                try data.write(to: url)
                self?.markExported()
                self?.flash(S.saved(url.lastPathComponent))
            } catch {
                self?.flash(S.error(error.localizedDescription))
            }
        }
        if let window { panel.beginSheetModal(for: window, completionHandler: handler) }
        else { handler(panel.runModal()) }
    }

    /// Pixelates every e-mail, phone number, IBAN and card number read in the capture (undoable in one step).
    func redactSensitive() {
        let image = self.image
        Task { @MainActor [weak self] in
            let boxes = await Redactor.sensitiveBoxes(in: image)
            guard let self, self.image === image else { return }
            let covered = self.annotations.filter { $0.kind == .pixelate }.map(\.rect)
            let fresh = boxes.filter { box in !covered.contains { $0.contains(box) } }
            guard !fresh.isEmpty else { return self.flash(S.nothingSensitive) }
            self.registerUndo()
            self.annotations += fresh.map {
                Annotation(kind: .pixelate, start: $0.origin, end: CGPoint(x: $0.maxX, y: $0.maxY), color: self.color, width: self.strokeWidth)
            }
            self.flash(S.redacted(fresh.count))
        }
    }

    func flash(_ message: String) {
        toast = message
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            if self?.toast == message { self?.toast = nil }
        }
    }
}

/// Draws annotations in a y-down context, in image pixels.
@MainActor
enum AnnotationRenderer {
    static func draw(state: EditorState, in ctx: CGContext, includeDraft: Bool, showSelection: Bool) {
        drawImage(state.image, in: state.imageBounds, ctx: ctx)
        var list = state.annotations.filter { $0.id != state.editingID }
        if includeDraft, let draft = state.draft { list.append(draft) }
        // The spotlight dims the picture itself: arrows and text stay bright.
        let spots = list.filter { $0.kind == .spotlight }.map(\.rect)
        drawDimming(around: spots, state: state, ctx: ctx)
        for a in list { draw(a, state: state, spots: spots, ctx: ctx) }

        if showSelection, let id = state.selectedID, let a = list.first(where: { $0.id == id }) {
            let s = state.pixelScale
            let r = bounds(of: a, scale: s).insetBy(dx: -5 * s, dy: -5 * s)
            ctx.saveGState()
            ctx.setStrokeColor(NSColor.controlAccentColor.cgColor)
            ctx.setLineWidth(1.5 * s)
            ctx.setLineDash(phase: 0, lengths: [5 * s, 4 * s])
            ctx.addPath(CGPath(roundedRect: r, cornerWidth: 4 * s, cornerHeight: 4 * s, transform: nil))
            ctx.strokePath()
            ctx.setLineDash(phase: 0, lengths: [])
            ctx.setFillColor(NSColor.white.cgColor)
            ctx.setStrokeColor(NSColor.controlAccentColor.cgColor)
            for p in handles(of: a, scale: s) {
                let dot = CGRect(x: p.x - 3.5 * s, y: p.y - 3.5 * s, width: 7 * s, height: 7 * s)
                ctx.fillEllipse(in: dot)
                ctx.strokeEllipse(in: dot)
            }
            ctx.restoreGState()
        }
    }

    // MARK: Handles

    /// Points to drag to resize an annotation: ends of a line, corners of a shape, one corner for text and numbers.
    static func handles(of a: Annotation, scale: CGFloat) -> [CGPoint] {
        let r = a.rect
        switch a.kind {
        case .line, .arrow:
            return [a.start, a.end]
        case .text:
            let b = bounds(of: a, scale: scale)
            return [CGPoint(x: b.maxX, y: b.maxY)]
        case .counter:
            let d = counterRadius(a) / 2.squareRoot()
            return [CGPoint(x: a.start.x + d, y: a.start.y + d)]
        case .rectangle, .ellipse, .highlight, .spotlight, .pixelate, .pen:
            return [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY),
                    CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.maxX, y: r.maxY)]
        }
    }

    static func resized(_ a: Annotation, handle: Int, to p: CGPoint, scale: CGFloat) -> Annotation {
        var a = a
        switch a.kind {
        case .line, .arrow:
            if handle == 0 { a.start = p } else { a.end = p }
        case .text:
            let old = bounds(of: a, scale: scale).width
            guard old > 0 else { return a }
            let font = fontSize(width: a.width, scale: scale) * max(0.05, (p.x - a.start.x) / old)
            a.width = min(max(font, 14 * scale), 400 * scale) / 5
        case .counter:
            a.width = min(max(hypot(p.x - a.start.x, p.y - a.start.y), 12), 200 * scale) / 4
        default:
            // The opposite corner stays in place.
            let corners = handles(of: a, scale: scale)
            guard corners.indices.contains(handle) else { return a }
            a.start = corners[3 - handle]
            a.end = p
        }
        return a
    }

    /// Darkens the picture everywhere except in `spots` (only where the picture isn't transparent).
    private static func drawDimming(around spots: [CGRect], state: EditorState, ctx: CGContext) {
        guard !spots.isEmpty else { return }
        ctx.saveGState()
        ctx.setBlendMode(.sourceAtop)
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        ctx.setBlendMode(.normal)
        ctx.setFillColor(NSColor.black.withAlphaComponent(0.6).cgColor)
        ctx.fill(state.imageBounds)
        ctx.setBlendMode(.clear)
        for spot in spots {
            let radius = min(8 * state.pixelScale, spot.width / 2, spot.height / 2)
            ctx.addPath(CGPath(roundedRect: spot, cornerWidth: radius, cornerHeight: radius, transform: nil))
            ctx.fillPath()
        }
        ctx.endTransparencyLayer()
        ctx.restoreGState()
    }

    /// Draws a CGImage upright in a flipped context.
    static func drawImage(_ image: CGImage, in rect: CGRect, ctx: CGContext) {
        ctx.saveGState()
        ctx.translateBy(x: rect.minX, y: rect.maxY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(image, in: CGRect(origin: .zero, size: rect.size))
        ctx.restoreGState()
    }

    static func fontSize(width: CGFloat, scale: CGFloat) -> CGFloat {
        max(14 * scale, width * 5)
    }

    static func textString(_ text: String, _ a: Annotation, scale: CGFloat) -> NSAttributedString {
        let shadow = NSShadow()
        shadow.shadowBlurRadius = 3 * scale
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
        return NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: fontSize(width: a.width, scale: scale), weight: .bold),
            .foregroundColor: a.color,
            .shadow: shadow,
        ])
    }

    static func counterRadius(_ a: Annotation) -> CGFloat { max(12, a.width * 4) }

    static func bounds(of a: Annotation, scale: CGFloat) -> CGRect {
        switch a.kind {
        case .text(let s):
            return CGRect(origin: a.start, size: textString(s, a, scale: scale).size())
        case .counter:
            let r = counterRadius(a)
            return CGRect(x: a.start.x - r, y: a.start.y - r, width: r * 2, height: r * 2)
        default:
            return a.rect.insetBy(dx: -a.width / 2, dy: -a.width / 2)
        }
    }

    static func draw(_ a: Annotation, state: EditorState, spots: [CGRect] = [], ctx: CGContext) {
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.setStrokeColor(a.color.cgColor)
        ctx.setFillColor(a.color.cgColor)
        ctx.setLineWidth(a.width)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        switch a.kind {
        case .line:
            ctx.move(to: a.start)
            ctx.addLine(to: a.end)
            ctx.strokePath()

        case .arrow:
            drawArrow(a, ctx: ctx)

        case .rectangle:
            let radius = min(a.width, a.rect.width / 2, a.rect.height / 2)
            ctx.addPath(CGPath(roundedRect: a.rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
            ctx.drawPath(using: a.filled ? .fillStroke : .stroke)

        case .ellipse:
            ctx.addEllipse(in: a.rect)
            ctx.drawPath(using: a.filled ? .fillStroke : .stroke)

        case .pen(let unit):
            drawPen(Annotation.penPoints(unit, in: a.rect), width: a.width, ctx: ctx)

        case .spotlight:
            break // drawn once for all of them, under the annotations

        case .highlight:
            ctx.setBlendMode(.multiply)
            ctx.setFillColor(a.color.withAlphaComponent(0.45).cgColor)
            ctx.fill(a.rect)

        case .pixelate:
            if let pixelated = state.pixelatedImage() {
                ctx.clip(to: a.rect)
                drawImage(pixelated, in: state.imageBounds, ctx: ctx)
                drawDimming(around: spots, state: state, ctx: ctx)
            }

        case .text(let s):
            textString(s, a, scale: state.pixelScale).draw(at: a.start)

        case .counter(let n):
            let r = counterRadius(a)
            let circle = CGRect(x: a.start.x - r, y: a.start.y - r, width: r * 2, height: r * 2)
            ctx.setShadow(offset: CGSize(width: 0, height: r * 0.08), blur: r * 0.3,
                          color: NSColor.black.withAlphaComponent(0.3).cgColor)
            ctx.fillEllipse(in: circle)
            ctx.setShadow(offset: .zero, blur: 0, color: nil)
            let light = a.color == .white || a.color == .systemYellow
            let str = NSAttributedString(string: "\(n)", attributes: [
                .font: NSFont.systemFont(ofSize: r * 1.1, weight: .bold),
                .foregroundColor: light ? NSColor.black : NSColor.white,
            ])
            let size = str.size()
            str.draw(at: CGPoint(x: a.start.x - size.width / 2, y: a.start.y - size.height / 2))
        }
    }

    /// Smooth line: curves through the middle of each segment.
    private static func drawPen(_ points: [CGPoint], width: CGFloat, ctx: CGContext) {
        guard let first = points.first, let last = points.last else { return }
        if points.count == 1 {
            ctx.fillEllipse(in: CGRect(x: first.x - width / 2, y: first.y - width / 2, width: width, height: width))
            return
        }
        ctx.move(to: first)
        for (a, b) in zip(points.dropFirst(), points.dropFirst(2)) {
            ctx.addQuadCurve(to: CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2), control: a)
        }
        ctx.addLine(to: last)
        ctx.strokePath()
    }

    private static func drawArrow(_ a: Annotation, ctx: CGContext) {
        let dx = a.end.x - a.start.x, dy = a.end.y - a.start.y
        let length = hypot(dx, dy)
        guard length > 1 else { return }
        let angle = atan2(dy, dx)
        let head = min(max(a.width * 4, 12), length * 0.6)
        let spread: CGFloat = .pi / 7
        let base = CGPoint(x: a.end.x - cos(angle) * head * 0.8, y: a.end.y - sin(angle) * head * 0.8)
        ctx.move(to: a.start)
        ctx.addLine(to: base)
        ctx.strokePath()
        let p1 = CGPoint(x: a.end.x - head * cos(angle - spread), y: a.end.y - head * sin(angle - spread))
        let p2 = CGPoint(x: a.end.x - head * cos(angle + spread), y: a.end.y - head * sin(angle + spread))
        ctx.move(to: a.end)
        ctx.addLine(to: p1)
        ctx.addLine(to: p2)
        ctx.closePath()
        ctx.fillPath()
    }
}
