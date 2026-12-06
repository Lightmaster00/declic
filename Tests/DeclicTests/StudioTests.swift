import XCTest
import CoreImage
@testable import Declic

final class StudioModelTests: XCTestCase {
    func testTimeMapTrimCutAndSpeed() {
        var s = StudioSettings()
        s.trimStart = 1
        s.trimEnd = 9
        s.speed = 2
        s.segments = [TimelineSegment(kind: .cut, start: 3, end: 5)]
        let map = TimeMap(duration: 10, settings: s)
        XCTAssertEqual(map.pieces.count, 2)
        // Kept: [1, 3] and [5, 9] = 6 s, at 2× = 3 s.
        XCTAssertEqual(map.outputDuration, 3, accuracy: 0.0001)
        XCTAssertEqual(map.sourceTime(forOutput: 0), 1, accuracy: 0.0001)
        XCTAssertEqual(map.sourceTime(forOutput: 1.5), 6, accuracy: 0.0001)
        XCTAssertEqual(map.outputTime(forSource: 5)!, 1, accuracy: 0.0001)
        XCTAssertNil(map.outputTime(forSource: 4))
        XCTAssertNil(map.outputTime(forSource: 0.5))
    }

    func testAutoZoomsGroupClicks() {
        let clicks = [1.0, 1.5, 2.0, 10.0].map { CursorTrack.Click(t: $0, x: 0.5, y: 0.5) }
        let zooms = ZoomPlanner.autoZooms(clicks: clicks, duration: 20, scale: 2)
        XCTAssertEqual(zooms.count, 2)
        XCTAssertEqual(zooms[0].start, 0.5, accuracy: 0.001)
        XCTAssertEqual(zooms[0].end, 3.6, accuracy: 0.001)
        XCTAssertEqual(zooms[1].start, 9.5, accuracy: 0.001)
    }

    func testZoomRampsInAndOut() {
        let seg = TimelineSegment(kind: .zoom, start: 2, end: 6, scale: 2)
        XCTAssertEqual(ZoomPlanner.zoom(at: 1, segments: [seg]).scale, 1)
        XCTAssertEqual(ZoomPlanner.zoom(at: 4, segments: [seg]).scale, 2, accuracy: 0.0001)
        let mid = ZoomPlanner.zoom(at: 2.2, segments: [seg]).scale
        XCTAssertGreaterThan(mid, 1)
        XCTAssertLessThan(mid, 2)
        let vp = ZoomPlanner.viewport(scale: 2, focus: CGPoint(x: 0.95, y: 0.05))
        XCTAssertEqual(vp.maxX, 1, accuracy: 0.0001)
        XCTAssertEqual(vp.minY, 0, accuracy: 0.0001)
        XCTAssertEqual(vp.width, 0.5, accuracy: 0.0001)
    }

    func testSmoothedCursorConvergesAndRawMatches() {
        var track = CursorTrack()
        track.samples = [CursorTrack.Sample(t: 0, x: 0, y: 0, shape: -1),
                         CursorTrack.Sample(t: 0.01, x: 1, y: 1, shape: -1),
                         CursorTrack.Sample(t: 3, x: 1, y: 1, shape: -1)]
        let raw = SmoothedCursor(track: track, smoothing: 0)
        XCTAssertEqual(raw.position(at: 1)!.x, 1, accuracy: 0.0001)
        let smooth = SmoothedCursor(track: track, smoothing: 0.8)
        XCTAssertLessThan(smooth.position(at: 0.05)!.x, 0.9)
        XCTAssertEqual(smooth.position(at: 2.9)!.x, 1, accuracy: 0.01)
        XCTAssertEqual(track.position(at: 0.005, times: track.times)!.x, 0.5, accuracy: 0.0001)
    }

    func testCaptionLinesAndSRT() {
        let words: [(text: String, start: Double, end: Double)] = [
            ("Hello", 0.0, 0.4), ("there.", 0.5, 0.9), ("This", 2.5, 2.7), ("is", 2.8, 2.9), ("Declic", 3.0, 3.5),
        ]
        let lines = CaptionBuilder.lines(words: words)
        XCTAssertEqual(lines.map(\.text), ["Hello there.", "This is Declic"])
        var s = StudioSettings()
        s.trimStart = 0.2
        let srt = SRTWriter.srt(lines, map: TimeMap(duration: 10, settings: s))
        XCTAssertTrue(srt.hasPrefix("1\n00:00:00,000 --> 00:00:00,700\nHello there.\n"), srt)
        XCTAssertTrue(srt.contains("2\n00:00:02,300 --> 00:00:03,300\nThis is Declic"), srt)
        XCTAssertEqual(SRTWriter.timestamp(3725.5), "01:02:05,500")
    }

    func testSettingsCodable() throws {
        var s = StudioSettings()
        s.segments = [TimelineSegment(kind: .zoom, start: 1, end: 2)]
        s.captions = [CaptionSegment(start: 0, end: 1, text: "Hi")]
        let data = try JSONEncoder().encode(s)
        XCTAssertEqual(try JSONDecoder().decode(StudioSettings.self, from: data), s)
    }
}

final class StudioRendererTests: XCTestCase {
    func testRenderSize() {
        XCTAssertEqual(StudioRenderer.renderSize(canvas: CGSize(width: 1920, height: 1080), shortSide: 1080),
                       CGSize(width: 1920, height: 1080))
        XCTAssertEqual(StudioRenderer.renderSize(canvas: CGSize(width: 1080, height: 1920), shortSide: 720),
                       CGSize(width: 720, height: 1280))
        let wide = StudioRenderer.renderSize(canvas: CGSize(width: 3000, height: 1000), shortSide: 2160)
        XCTAssertEqual(wide.width, 4096)
    }

    func testRendersAFrame() throws {
        var settings = StudioSettings()
        settings.segments = [TimelineSegment(kind: .zoom, start: 0, end: 4, scale: 2)]
        settings.captions = [CaptionSegment(start: 0, end: 4, text: "Bonjour")]
        var track = CursorTrack()
        track.frameWidth = 800
        track.samples = [CursorTrack.Sample(t: 0, x: 0.5, y: 0.5, shape: -1)]
        track.clicks = [CursorTrack.Click(t: 1.9, x: 0.5, y: 0.5)]
        let renderer = StudioRenderer(settings: settings, sourceSize: CGSize(width: 1600, height: 1000), duration: 4,
                                      cursor: track, cursorImages: [:], shortSide: 720)
        let source = CIImage(color: CIColor(red: 0.2, green: 0.6, blue: 0.9)).cropped(to: CGRect(x: 0, y: 0, width: 1600, height: 1000))
        let frame = renderer.image(source: source, outputTime: 2)
        XCTAssertEqual(frame.extent, CGRect(origin: .zero, size: renderer.renderSize))
        let context = CIContext()
        let cg = try XCTUnwrap(context.createCGImage(frame, from: frame.extent))
        XCTAssertEqual(cg.width, Int(renderer.renderSize.width))
    }
}
