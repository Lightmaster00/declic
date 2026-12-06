import AppKit
import QuartzCore

// MARK: - Project on disk

/// A Studio project: a folder holding the raw video, the recorded cursor and the edits.
struct StudioProject {
    let folder: URL

    var videoURL: URL { folder.appendingPathComponent("screen.mp4") }
    var cursorURL: URL { folder.appendingPathComponent("cursor.json") }
    var settingsURL: URL { folder.appendingPathComponent("project.json") }
    var cursorsFolder: URL { folder.appendingPathComponent("cursors", isDirectory: true) }
    var name: String { folder.deletingPathExtension().lastPathComponent }

    static var root: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        let url = base.appendingPathComponent("Declic/Studio", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func create() -> StudioProject {
        let folder = root.appendingPathComponent("\(S.recordingPrefix) \(FileUtil.timestamp()).declicstudio", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let project = StudioProject(folder: folder)
        try? FileManager.default.createDirectory(at: project.cursorsFolder, withIntermediateDirectories: true)
        return project
    }

    func loadCursor() -> CursorTrack? {
        guard let data = try? Data(contentsOf: cursorURL) else { return nil }
        return try? JSONDecoder().decode(CursorTrack.self, from: data)
    }

    func save(cursor: CursorTrack) {
        if let data = try? JSONEncoder().encode(cursor) { try? data.write(to: cursorURL, options: .atomic) }
    }

    func loadSettings() -> StudioSettings? {
        guard let data = try? Data(contentsOf: settingsURL) else { return nil }
        return try? JSONDecoder().decode(StudioSettings.self, from: data)
    }

    func save(settings: StudioSettings) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(settings) { try? data.write(to: settingsURL, options: .atomic) }
    }

    func cursorImage(_ shape: CursorTrack.Shape) -> CGImage? {
        FileUtil.loadImage(cursorsFolder.appendingPathComponent(shape.file))
    }
}

// MARK: - Cursor recording

/// Records the pointer (position, shape, clicks) while the screen is recorded without it.
@MainActor
final class CursorRecorder {
    /// Recorded frame in global Cocoa coordinates (points).
    private let frame: CGRect
    private let project: StudioProject
    private var samples: [CursorTrack.Sample] = []
    private var clicks: [CursorTrack.Click] = []
    private var shapes: [CursorTrack.Shape] = []
    private var shapeKeys: [Int: Int] = [:]
    private var currentShape = -1
    private var tick = 0
    private var timer: Timer?
    private var monitors: [Any] = []

    init(frame: CGRect, project: StudioProject) {
        self.frame = frame
        self.project = project
    }

    func start() {
        sample()
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.sample() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { _ in
            MainActor.assumeIsolated { CursorRecorder.active?.click() }
        }) { monitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { event in
            MainActor.assumeIsolated { CursorRecorder.active?.click() }
            return event
        }) { monitors.append(local) }
        CursorRecorder.active = self
    }

    private static weak var active: CursorRecorder?

    private func normalized(_ p: CGPoint) -> (Double, Double) {
        (Double((p.x - frame.minX) / max(frame.width, 1)), Double((frame.maxY - p.y) / max(frame.height, 1)))
    }

    private func sample() {
        let now = CACurrentMediaTime()
        // The cursor's shape changes rarely: checked 10 times per second.
        if tick % 6 == 0 { updateShape() }
        tick += 1
        let (x, y) = normalized(NSEvent.mouseLocation)
        if let last = samples.last, last.x == x, last.y == y, last.shape == currentShape, now - last.t < 0.5 { return }
        samples.append(CursorTrack.Sample(t: now, x: x, y: y, shape: currentShape))
    }

    private func click() {
        let (x, y) = normalized(NSEvent.mouseLocation)
        clicks.append(CursorTrack.Click(t: CACurrentMediaTime(), x: x, y: y))
    }

    private func updateShape() {
        guard let cursor = NSCursor.currentSystem else { return }
        let image = cursor.image
        guard let tiff = image.tiffRepresentation else { return }
        let key = tiff.hashValue ^ Int(cursor.hotSpot.x * 31 + cursor.hotSpot.y)
        if let index = shapeKeys[key] {
            currentShape = index
            return
        }
        guard let cg = Self.render(image, scale: 2), let data = FileUtil.pngData(cg) else { return }
        let index = shapes.count
        let file = "\(index).png"
        try? data.write(to: project.cursorsFolder.appendingPathComponent(file))
        shapes.append(CursorTrack.Shape(file: file, hotX: Double(cursor.hotSpot.x), hotY: Double(cursor.hotSpot.y),
                                        width: Double(image.size.width), height: Double(image.size.height)))
        shapeKeys[key] = index
        currentShape = index
    }

    /// NSImage drawn at `scale` pixels per point.
    private static func render(_ image: NSImage, scale: CGFloat) -> CGImage? {
        let w = Int((image.size.width * scale).rounded()), h = Int((image.size.height * scale).rounded())
        guard w > 0, h > 0,
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        image.draw(in: CGRect(x: 0, y: 0, width: w, height: h))
        NSGraphicsContext.restoreGraphicsState()
        return ctx.makeImage()
    }

    /// Stops and returns the track, with times relative to the first video frame.
    func finish(startHostTime: Double?) -> CursorTrack {
        timer?.invalidate()
        timer = nil
        for m in monitors { NSEvent.removeMonitor(m) }
        monitors.removeAll()
        if CursorRecorder.active === self { CursorRecorder.active = nil }

        let origin = startHostTime ?? samples.first?.t ?? 0
        var track = CursorTrack()
        track.frameWidth = Double(frame.width)
        track.shapes = shapes
        // Keeps the last position before time zero (moved to 0), then everything after.
        var shifted = samples.map { CursorTrack.Sample(t: $0.t - origin, x: $0.x, y: $0.y, shape: $0.shape) }
        if let lastBefore = shifted.lastIndex(where: { $0.t < 0 }) {
            shifted[lastBefore].t = 0
            shifted.removeFirst(lastBefore)
        }
        track.samples = shifted.filter { $0.t >= 0 }
        track.clicks = clicks.map { CursorTrack.Click(t: $0.t - origin, x: $0.x, y: $0.y) }.filter { $0.t >= 0 }
        return track
    }
}
