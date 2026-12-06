import AppKit
@preconcurrency import AVFoundation
import CoreImage
import CoreText

// MARK: - Renderer

/// Draws one frame of a Studio video: background, zoomed recording with rounded
/// corners and shadow, smoothed cursor, click ripples and captions.
/// Immutable snapshot of the settings: safe to use from the compositor's threads.
final class StudioRenderer: @unchecked Sendable {
    let settings: StudioSettings
    let map: TimeMap
    let renderSize: CGSize
    let sourceSize: CGSize

    /// Where the recording goes, in render pixels (origin at the bottom left).
    private let contentRect: CGRect
    private let background: CIImage
    private let mask: CIImage?
    private let cursor: CursorTrack?
    private let cursorTimes: [Double]
    private let smoothed: SmoothedCursor?
    private let cursorImages: [Int: CIImage]
    private let arrow: (image: CIImage, shape: CursorTrack.Shape)
    private let ring: CIImage
    /// Source pixels per point of the recorded screen.
    private let sourcePixelsPerPoint: CGFloat

    private let lock = NSLock()
    private var captionCache: [String: CIImage] = [:]

    init(settings: StudioSettings, sourceSize: CGSize, duration: Double, cursor: CursorTrack?,
         cursorImages: [Int: CGImage], shortSide: Int) {
        self.settings = settings
        self.sourceSize = sourceSize
        map = TimeMap(duration: duration, settings: settings)
        self.cursor = cursor
        cursorTimes = cursor?.times ?? []
        smoothed = cursor.map { SmoothedCursor(track: $0, smoothing: settings.cursorSmoothing) }
        sourcePixelsPerPoint = cursor.map { sourceSize.width / CGFloat(max($0.frameWidth, 1)) } ?? 2

        let b = settings.backdrop
        let layout = b.enabled
            ? Backdrop.layout(content: sourceSize, backdrop: b)
            : (canvas: sourceSize, content: CGRect(origin: .zero, size: sourceSize))
        let size = Self.renderSize(canvas: layout.canvas, shortSide: shortSide)
        renderSize = size
        let k = size.width / layout.canvas.width
        let content = CGRect(x: (layout.content.minX * k).rounded(),
                             y: (size.height - layout.content.maxY * k).rounded(),
                             width: (layout.content.width * k).rounded(),
                             height: (layout.content.height * k).rounded())
        contentRect = content
        let radius = b.enabled ? CGFloat(b.cornerRadius) * sourcePixelsPerPoint * k : 0
        background = Self.makeBackground(size: size, content: content, radius: radius, backdrop: b,
                                         shadowScale: sourcePixelsPerPoint * k)
        mask = radius > 0.5 ? Self.makeMask(size: size, content: content, radius: radius) : nil

        var images: [Int: CIImage] = [:]
        for (i, image) in cursorImages { images[i] = CIImage(cgImage: image) }
        self.cursorImages = images
        arrow = Self.defaultArrow()
        ring = Self.makeRing()
    }

    /// Even dimensions, `shortSide` on the shorter side, never more than 4096 on the longer one.
    static func renderSize(canvas: CGSize, shortSide: Int) -> CGSize {
        guard canvas.width > 0, canvas.height > 0 else { return CGSize(width: 2, height: 2) }
        var k = CGFloat(shortSide) / min(canvas.width, canvas.height)
        let long = max(canvas.width, canvas.height) * k
        if long > 4096 { k *= 4096 / long }
        func even(_ v: CGFloat) -> CGFloat { CGFloat(max(2, Int(v.rounded()) & ~1)) }
        return CGSize(width: even(canvas.width * k), height: even(canvas.height * k))
    }

    // MARK: Frame

    func image(source: CIImage, outputTime t: Double) -> CIImage {
        let st = map.sourceTime(forOutput: t)
        let (zoom, segment) = ZoomPlanner.zoom(at: st, segments: settings.segments)
        let pointer = smoothed?.position(at: st)

        var focus = CGPoint(x: 0.5, y: 0.5)
        if let segment, let fx = segment.focusX, let fy = segment.focusY {
            focus = CGPoint(x: fx, y: fy)
        } else if let pointer {
            focus = CGPoint(x: min(max(pointer.x, 0), 1), y: min(max(pointer.y, 0), 1))
        }
        let vp = ZoomPlanner.viewport(scale: zoom, focus: focus)

        let cr = contentRect
        let w = sourceSize.width, h = sourceSize.height
        let vx = vp.minX * w, vy = (1 - vp.maxY) * h
        let sx = cr.width / (vp.width * w), sy = cr.height / (vp.height * h)
        var content = source
            .transformed(by: CGAffineTransform(translationX: -vx, y: -vy))
            .transformed(by: CGAffineTransform(scaleX: sx, y: sy))
            .transformed(by: CGAffineTransform(translationX: cr.minX, y: cr.minY))
            .cropped(to: cr)

        // Render pixels per point of the recorded screen, at this zoom.
        let pointScale = sourcePixelsPerPoint * sx
        func place(_ p: CGPoint) -> CGPoint {
            CGPoint(x: cr.minX + (p.x - vp.minX) / vp.width * cr.width,
                    y: cr.maxY - (p.y - vp.minY) / vp.height * cr.height)
        }

        if settings.showCursor, let cursor {
            if settings.clickEffect {
                for c in cursor.clicks where st >= c.t && st - c.t < 0.5 {
                    let progress = (st - c.t) / 0.5
                    let radius = (8 + 22 * progress) * pointScale * CGFloat(settings.cursorSize) / 1.4
                    let alpha = 0.6 * (1 - progress)
                    let center = place(CGPoint(x: c.x, y: c.y))
                    let r = ring.extent.width / 2
                    let k = radius / r
                    let ripple = ring
                        .applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: CGFloat(alpha))])
                        .transformed(by: CGAffineTransform(scaleX: k, y: k))
                        .transformed(by: CGAffineTransform(translationX: center.x - radius, y: center.y - radius))
                    content = ripple.composited(over: content)
                }
            }
            if let p = pointer {
                let shapeIndex = cursor.shape(at: st, times: cursorTimes)
                let shape = cursor.shapes.indices.contains(shapeIndex) ? cursor.shapes[shapeIndex] : arrow.shape
                let image = cursorImages[shapeIndex] ?? arrow.image
                let f = pointScale * CGFloat(settings.cursorSize)
                let target = place(p)
                let k = CGFloat(shape.width) * f / max(image.extent.width, 1)
                let origin = CGPoint(x: target.x - CGFloat(shape.hotX) * f,
                                     y: target.y - CGFloat(shape.height - shape.hotY) * f)
                let drawn = image
                    .transformed(by: CGAffineTransform(scaleX: k, y: k))
                    .transformed(by: CGAffineTransform(translationX: origin.x, y: origin.y))
                content = drawn.composited(over: content).cropped(to: cr)
            }
        }

        if let mask {
            content = content.applyingFilter("CIBlendWithMask", parameters: [
                kCIInputBackgroundImageKey: CIImage.empty(),
                kCIInputMaskImageKey: mask,
            ])
        }
        var output = content.composited(over: background)

        if settings.showCaptions,
           let caption = settings.captions.first(where: { st >= $0.start && st < $0.end }),
           let text = captionImage(caption) {
            let margin = renderSize.height * 0.06
            let x = ((renderSize.width - text.extent.width) / 2).rounded()
            let y = settings.captionPosition == .bottom ? margin : renderSize.height - margin - text.extent.height
            output = text.transformed(by: CGAffineTransform(translationX: x, y: y)).composited(over: output)
        }
        return output.cropped(to: CGRect(origin: .zero, size: renderSize))
    }

    // MARK: Captions

    private func captionImage(_ caption: CaptionSegment) -> CIImage? {
        let key = "\(caption.id.uuidString)|\(caption.text)"
        lock.lock()
        defer { lock.unlock() }
        if let cached = captionCache[key] { return cached }
        let image = Self.renderCaption(caption.text, renderSize: renderSize, size: settings.captionSize)
        captionCache[key] = image
        return image
    }

    static func renderCaption(_ text: String, renderSize: CGSize, size: Double) -> CIImage? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let fontSize = max(12, min(renderSize.width, renderSize.height) * 0.048 * CGFloat(size))
        let font = CTFontCreateUIFontForLanguage(.system, fontSize, nil)
            .map { CTFontCreateCopyWithSymbolicTraits($0, fontSize, nil, .boldTrait, .boldTrait) ?? $0 }
            ?? CTFontCreateWithName("Helvetica-Bold" as CFString, fontSize, nil)
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        let attributed = NSAttributedString(string: trimmed, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 1, alpha: 1),
            .paragraphStyle: paragraph,
        ])
        let maxWidth = renderSize.width * 0.8
        let framesetter = CTFramesetterCreateWithAttributedString(attributed)
        let fit = CTFramesetterSuggestFrameSizeWithConstraints(framesetter, CFRange(location: 0, length: 0), nil,
                                                               CGSize(width: maxWidth, height: .greatestFiniteMagnitude), nil)
        let padX = fontSize * 0.7, padY = fontSize * 0.38
        let w = Int((fit.width + padX * 2).rounded(.up)), h = Int((fit.height + padY * 2).rounded(.up))
        guard w > 0, h > 0,
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let pill = CGRect(x: 0, y: 0, width: w, height: h)
        ctx.addPath(CGPath(roundedRect: pill, cornerWidth: fontSize * 0.45, cornerHeight: fontSize * 0.45, transform: nil))
        ctx.setFillColor(CGColor(gray: 0, alpha: 0.62))
        ctx.fillPath()
        let path = CGPath(rect: CGRect(x: padX, y: padY, width: fit.width + 1, height: fit.height), transform: nil)
        let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: 0, length: 0), path, nil)
        CTFrameDraw(frame, ctx)
        return ctx.makeImage().map { CIImage(cgImage: $0) }
    }

    // MARK: Static images

    private static var sRGB: CGColorSpace { CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB() }

    private static func context(_ size: CGSize) -> CGContext? {
        CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                  space: sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    /// Background with the content's shadow already drawn (it never moves).
    private static func makeBackground(size: CGSize, content: CGRect, radius: CGFloat, backdrop b: Backdrop,
                                       shadowScale: CGFloat) -> CIImage {
        guard let ctx = context(size) else { return CIImage(color: .black).cropped(to: CGRect(origin: .zero, size: size)) }
        ctx.setFillColor(CGColor(gray: 0, alpha: 1))
        ctx.fill(CGRect(origin: .zero, size: size))
        if b.enabled {
            b.drawBackground(in: ctx, rect: CGRect(origin: .zero, size: size))
            if b.shadow > 0 {
                let s = b.shadowStyle(for: CGSize(width: content.width / shadowScale * 2, height: content.height / shadowScale * 2),
                                      scale: 2)
                let k = shadowScale / 2
                ctx.saveGState()
                ctx.setShadow(offset: CGSize(width: 0, height: -s.offset * k), blur: s.blur * k,
                              color: CGColor(gray: 0, alpha: s.alpha))
                ctx.addPath(CGPath(roundedRect: content, cornerWidth: radius, cornerHeight: radius, transform: nil))
                ctx.setFillColor(CGColor(gray: 0, alpha: 1))
                ctx.fillPath()
                ctx.restoreGState()
            }
        }
        guard let image = ctx.makeImage() else { return CIImage.empty() }
        return CIImage(cgImage: image)
    }

    private static func makeMask(size: CGSize, content: CGRect, radius: CGFloat) -> CIImage? {
        guard let ctx = context(size) else { return nil }
        let r = min(radius, content.width / 2, content.height / 2)
        ctx.addPath(CGPath(roundedRect: content, cornerWidth: r, cornerHeight: r, transform: nil))
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fillPath()
        return ctx.makeImage().map { CIImage(cgImage: $0) }
    }

    /// Click ripple: a soft white ring (128 px).
    private static func makeRing() -> CIImage {
        let size = CGSize(width: 128, height: 128)
        guard let ctx = context(size) else { return CIImage.empty() }
        ctx.setStrokeColor(CGColor(gray: 1, alpha: 1))
        ctx.setLineWidth(9)
        ctx.strokeEllipse(in: CGRect(origin: .zero, size: size).insetBy(dx: 6, dy: 6))
        ctx.setFillColor(CGColor(gray: 1, alpha: 0.25))
        ctx.fillEllipse(in: CGRect(origin: .zero, size: size).insetBy(dx: 10, dy: 10))
        return ctx.makeImage().map { CIImage(cgImage: $0) } ?? CIImage.empty()
    }

    /// The system arrow, when the recorded shape is unknown.
    private static func defaultArrow() -> (image: CIImage, shape: CursorTrack.Shape) {
        let cursor = NSCursor.arrow
        let image = cursor.image
        let shape = CursorTrack.Shape(file: "", hotX: Double(cursor.hotSpot.x), hotY: Double(cursor.hotSpot.y),
                                      width: Double(image.size.width), height: Double(image.size.height))
        var rect = CGRect(origin: .zero, size: image.size)
        let cg = image.cgImage(forProposedRect: &rect, context: nil, hints: nil)
        return (cg.map { CIImage(cgImage: $0) } ?? CIImage.empty(), shape)
    }
}

// MARK: - Compositor

final class StudioInstruction: NSObject, AVVideoCompositionInstructionProtocol, @unchecked Sendable {
    let timeRange: CMTimeRange
    let enablePostProcessing = false
    let containsTweening = true
    let requiredSourceTrackIDs: [NSValue]?
    let passthroughTrackID = kCMPersistentTrackID_Invalid
    let renderer: StudioRenderer
    let trackID: CMPersistentTrackID

    init(timeRange: CMTimeRange, trackID: CMPersistentTrackID, renderer: StudioRenderer) {
        self.timeRange = timeRange
        self.trackID = trackID
        self.renderer = renderer
        requiredSourceTrackIDs = [NSNumber(value: trackID)]
    }
}

final class StudioCompositor: NSObject, AVVideoCompositing, @unchecked Sendable {
    private static let pixelAttributes: [String: Any] = [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
    ]
    let sourcePixelBufferAttributes: [String: Any]? = StudioCompositor.pixelAttributes
    let requiredPixelBufferAttributesForRenderContext: [String: Any] = StudioCompositor.pixelAttributes
    private let context = CIContext(options: [.cacheIntermediates: false])
    private let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

    func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {}

    func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
        guard let instruction = request.videoCompositionInstruction as? StudioInstruction,
              let source = request.sourceFrame(byTrackID: instruction.trackID),
              let output = request.renderContext.newPixelBuffer() else {
            request.finish(with: NSError(domain: "Declic.Studio", code: 1))
            return
        }
        let renderer = instruction.renderer
        let frame = renderer.image(source: CIImage(cvPixelBuffer: source),
                                   outputTime: request.compositionTime.seconds)
        context.render(frame, to: output, bounds: CGRect(origin: .zero, size: renderer.renderSize), colorSpace: colorSpace)
        request.finish(withComposedVideoFrame: output)
    }

    func cancelAllPendingVideoCompositionRequests() {}
}

// MARK: - Composition

enum StudioComposer {
    /// Edited timeline (trim, cuts, speed) and the video composition drawing every frame.
    static func make(asset: AVAsset, renderer: StudioRenderer, fps: Int) async throws
        -> (composition: AVMutableComposition, video: AVMutableVideoComposition) {
        guard let sourceVideo = try await asset.loadTracks(withMediaType: .video).first else {
            throw CaptureError.emptyRecording
        }
        let sourceAudio = try await asset.loadTracks(withMediaType: .audio).first
        let audioRange = try await sourceAudio?.load(.timeRange)

        let composition = AVMutableComposition()
        guard let video = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw CaptureError.writerSetup
        }
        let audio = sourceAudio == nil ? nil
            : composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)

        var at = CMTime.zero
        for piece in renderer.map.pieces {
            let range = CMTimeRange(start: CMTime(seconds: piece.sourceStart, preferredTimescale: 600),
                                    end: CMTime(seconds: piece.sourceEnd, preferredTimescale: 600))
            try video.insertTimeRange(range, of: sourceVideo, at: at)
            if let audio, let sourceAudio, let audioRange {
                let clipped = range.intersection(audioRange)
                if clipped.duration > .zero {
                    try? audio.insertTimeRange(clipped, of: sourceAudio, at: at + (clipped.start - range.start))
                }
            }
            at = at + range.duration
        }
        guard at > .zero else { throw CaptureError.emptyRecording }
        let speed = renderer.map.speed
        if abs(speed - 1) > 0.001 {
            composition.scaleTimeRange(CMTimeRange(start: .zero, duration: at),
                                       toDuration: CMTimeMultiplyByFloat64(at, multiplier: 1 / speed))
        }

        let videoComposition = AVMutableVideoComposition()
        videoComposition.customVideoCompositorClass = StudioCompositor.self
        videoComposition.renderSize = renderer.renderSize
        videoComposition.frameDuration = CMTime(value: 1, timescale: CMTimeScale(max(1, fps)))
        videoComposition.instructions = [
            StudioInstruction(timeRange: CMTimeRange(start: .zero, duration: composition.duration),
                              trackID: video.trackID, renderer: renderer),
        ]
        return (composition, videoComposition)
    }

    static func export(composition: AVComposition, video: AVVideoComposition, to url: URL,
                       progress: @escaping @MainActor (Double) -> Void) async throws {
        try? FileManager.default.removeItem(at: url)
        guard let session = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality) else {
            throw CaptureError.writerSetup
        }
        session.videoComposition = video
        session.outputURL = url
        session.outputFileType = .mp4
        session.audioTimePitchAlgorithm = .spectral
        session.shouldOptimizeForNetworkUse = true
        let watcher = Task { @MainActor in
            while !Task.isCancelled {
                progress(Double(session.progress))
                try? await Task.sleep(nanoseconds: 150_000_000)
            }
        }
        await session.export()
        watcher.cancel()
        guard session.status == .completed else { throw session.error ?? CaptureError.writerSetup }
    }
}
