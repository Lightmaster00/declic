import AppKit
import SwiftUI
import XCTest
@testable import Phos

@MainActor
final class EditorTests: XCTestCase {
    override func setUp() async throws {
        for key in [PrefKey.editorColor, PrefKey.editorWidth, PrefKey.monthlyFolders] { UserDefaults.standard.removeObject(forKey: key) }
        Backdrop.saved.enabled = false
    }

    /// Plain light picture, 800 × 500 pixels.
    private func picture(_ gray: CGFloat = 0.9) -> CGImage {
        let ctx = CGContext(data: nil, width: 800, height: 500, bitsPerComponent: 8, bytesPerRow: 0, space: ImageTools.sRGB,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(srgbRed: gray, green: gray, blue: gray, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 800, height: 500))
        return ctx.makeImage()!
    }

    private func brightness(_ image: CGImage, _ x: Int, _ y: Int) -> CGFloat {
        NSBitmapImageRep(cgImage: image).colorAt(x: x, y: y)!.usingColorSpace(.sRGB)!.brightnessComponent
    }

    private func shape(_ kind: AnnotationKind, _ r: CGRect, color: NSColor = .black, filled: Bool = false) -> Annotation {
        Annotation(kind: kind, start: r.origin, end: CGPoint(x: r.maxX, y: r.maxY), color: color, width: 6, filled: filled)
    }

    func testCornerHandleKeepsTheOppositeCorner() {
        let a = shape(.rectangle, CGRect(x: 100, y: 100, width: 200, height: 100))
        XCTAssertEqual(AnnotationRenderer.resized(a, handle: 3, to: CGPoint(x: 400, y: 300), scale: 1).rect,
                       CGRect(x: 100, y: 100, width: 300, height: 200))
        XCTAssertEqual(AnnotationRenderer.resized(a, handle: 0, to: CGPoint(x: 50, y: 60), scale: 1).rect,
                       CGRect(x: 50, y: 60, width: 250, height: 140))
        // Past the opposite corner, the shape turns over instead of breaking.
        XCTAssertEqual(AnnotationRenderer.resized(a, handle: 3, to: CGPoint(x: 40, y: 40), scale: 1).rect,
                       CGRect(x: 40, y: 40, width: 60, height: 60))
    }

    func testArrowEndsMoveSeparately() {
        let a = shape(.arrow, CGRect(x: 10, y: 10, width: 90, height: 40))
        let moved = AnnotationRenderer.resized(a, handle: 1, to: CGPoint(x: 5, y: 200), scale: 1)
        XCTAssertEqual(moved.start, a.start)
        XCTAssertEqual(moved.end, CGPoint(x: 5, y: 200))
    }

    func testTextAndNumbersGrowFromTheirHandle() {
        let text = shape(.text("Bonjour"), CGRect(x: 100, y: 100, width: 0, height: 0))
        let size = AnnotationRenderer.bounds(of: text, scale: 1).size
        let bigger = AnnotationRenderer.resized(text, handle: 0, to: CGPoint(x: 100 + size.width * 2, y: 0), scale: 1)
        XCTAssertEqual(AnnotationRenderer.bounds(of: bigger, scale: 1).width, size.width * 2, accuracy: size.width * 0.1)
        let tiny = AnnotationRenderer.resized(text, handle: 0, to: .zero, scale: 1)
        XCTAssertGreaterThan(tiny.width, 0)
        let number = shape(.counter(1), CGRect(x: 100, y: 100, width: 0, height: 0))
        XCTAssertEqual(AnnotationRenderer.counterRadius(AnnotationRenderer.resized(number, handle: 0, to: CGPoint(x: 130, y: 140), scale: 1)), 50)
    }

    func testPenStrokeMovesAndResizesLikeAShape() {
        let points = [CGPoint(x: 10, y: 10), CGPoint(x: 60, y: 30), CGPoint(x: 110, y: 20)]
        let stroke = Annotation.pen(through: points, color: .red, width: 4)
        XCTAssertEqual(stroke.rect, CGRect(x: 10, y: 10, width: 100, height: 20))
        guard case .pen(let unit) = AnnotationRenderer.resized(stroke, handle: 3, to: CGPoint(x: 210, y: 50), scale: 1).kind else { return XCTFail() }
        XCTAssertEqual(Annotation.penPoints(unit, in: CGRect(x: 10, y: 10, width: 200, height: 40)),
                       [CGPoint(x: 10, y: 10), CGPoint(x: 110, y: 50), CGPoint(x: 210, y: 30)])
        // A perfectly flat stroke and a single point stay finite.
        for flat in [[CGPoint(x: 5, y: 7), CGPoint(x: 50, y: 7)], [CGPoint(x: 5, y: 7)]] {
            guard case .pen(let unit) = Annotation.pen(through: flat, color: .red, width: 4).kind else { return XCTFail() }
            XCTAssertTrue(unit.allSatisfy { $0.x.isFinite && $0.y.isFinite })
        }
    }

    func testFilledRectangleHidesAndSpotlightDimsTheRest() throws {
        let state = EditorState(image: picture(), scale: 1)
        state.add(shape(.rectangle, CGRect(x: 50, y: 50, width: 100, height: 60), filled: true))
        state.add(shape(.spotlight, CGRect(x: 300, y: 200, width: 200, height: 100)))
        state.add(shape(.spotlight, CGRect(x: 400, y: 250, width: 200, height: 100)))
        let image = try XCTUnwrap(state.renderFinal())
        XCTAssertLessThan(brightness(image, 100, 80), 0.05)
        XCTAssertEqual(brightness(image, 350, 220), 0.9, accuracy: 0.03)
        XCTAssertEqual(brightness(image, 450, 275), 0.9, accuracy: 0.03, "two overlapping spotlights stay bright")
        XCTAssertLessThan(brightness(image, 700, 450), 0.5)
    }

    func testUnsavedChanges() {
        let state = EditorState(image: picture(), scale: 1)
        XCTAssertFalse(state.hasUnsavedChanges)
        state.add(shape(.arrow, CGRect(x: 10, y: 10, width: 50, height: 50)))
        XCTAssertTrue(state.hasUnsavedChanges)
        state.undo()
        XCTAssertFalse(state.hasUnsavedChanges, "nothing left to lose")
        state.redo()
        XCTAssertTrue(state.hasUnsavedChanges)
    }

    func testEditingTextIsOneUndoStep() {
        let state = EditorState(image: picture(), scale: 1)
        let text = shape(.text("Bonjuor"), CGRect(x: 100, y: 100, width: 0, height: 0))
        state.add(text)
        state.setText("Bonjour", of: text.id)
        XCTAssertEqual(state.annotations.first?.kind, .text("Bonjour"))
        state.undo()
        XCTAssertEqual(state.annotations.first?.kind, .text("Bonjuor"))
        state.setText("", of: text.id)
        XCTAssertTrue(state.annotations.isEmpty)
    }

    func testSelectingShowsTheStyleWithoutChangingAnything() {
        let state = EditorState(image: picture(), scale: 1)
        let a = Annotation(kind: .ellipse, start: .zero, end: CGPoint(x: 40, y: 40), color: .systemBlue, width: 5, filled: true)
        state.add(a)
        state.color = .systemGreen
        state.select(a.id)
        XCTAssertEqual(state.color, .systemBlue)
        XCTAssertEqual(state.widthLevel, 3)
        XCTAssertTrue(state.filled)
        XCTAssertEqual(EditorState(image: picture(), scale: 1).color, .systemGreen, "the last color chosen is remembered")
        state.duplicateSelected()
        XCTAssertEqual(state.annotations.count, 2)
        XCTAssertEqual(state.annotations[1].start, CGPoint(x: 12, y: 12))
        XCTAssertEqual(state.selectedID, state.annotations[1].id)
    }

    func testLinks() throws {
        func link(_ s: String) -> PhosLink? { URL(string: s).flatMap { PhosLink($0) } }
        XCTAssertEqual(link("phos://capture-area"), .action(.captureArea, then: .settings))
        XCTAssertEqual(link("PHOS://capture-fullscreen/?then=copy"), .action(.captureFullscreen, then: .copy))
        XCTAssertEqual(link("phos://annotate-clipboard"), .annotateClipboard)
        XCTAssertEqual(link("declic://capture-window"), .action(.captureWindow, then: .settings), "links of the former name")
        for wrong in ["https://capture-area", "phos://nothing", "phos://capture-area/etc", "phos://record?then=copy", "phos://capture-area?then=delete"] {
            XCTAssertNil(link(wrong), wrong)
        }
        for action in ShortcutAction.allCases {
            let l = PhosLink.action(action, then: .settings)
            XCTAssertEqual(link(l.string), l)
        }
    }

    func testClipboardImage() throws {
        let pb = NSPasteboard(name: NSPasteboard.Name("declic-tests-\(UUID().uuidString)"))
        defer { pb.releaseGlobally() }
        pb.clearContents()
        pb.setString("texte", forType: .string)
        XCTAssertNil(Clipboard.image(from: pb))
        pb.clearContents()
        pb.setData(FileUtil.pngData(picture()), forType: .png)
        XCTAssertEqual(Clipboard.image(from: pb)?.width, 800)
    }

    func testMonthFolder() {
        XCTAssertEqual(FileUtil.monthFolder(Date(timeIntervalSince1970: 1_797_000_000)), "2026-12")
    }

    /// Pictures of the editor to look at (written only when PHOS_SHOTS is set, on GitHub).
    func testDrawTheEditor() throws {
        guard let path = ProcessInfo.processInfo.environment["PHOS_SHOTS"] else { throw XCTSkip("PHOS_SHOTS not set") }
        let folder = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let state = EditorState(image: picture(), scale: 1)
        let wave = (0...60).map { CGPoint(x: 60 + Double($0) * 4, y: 400 + sin(Double($0) / 5) * 30) }
        state.add(.pen(through: wave, color: .systemRed, width: 5))
        state.add(shape(.spotlight, CGRect(x: 320, y: 120, width: 240, height: 140)))
        state.add(shape(.pixelate, CGRect(x: 600, y: 380, width: 120, height: 60)))
        state.add(shape(.rectangle, CGRect(x: 60, y: 60, width: 160, height: 40), filled: true))
        state.add(shape(.ellipse, CGRect(x: 620, y: 60, width: 100, height: 60), color: .systemGreen, filled: true))
        state.add(shape(.arrow, CGRect(x: 230, y: 290, width: 120, height: 60), color: .systemOrange))
        state.add(shape(.text("Ici"), CGRect(x: 380, y: 160, width: 0, height: 0), color: .systemBlue))
        try XCTUnwrap(FileUtil.pngData(try XCTUnwrap(state.renderFinal()))).write(to: folder.appendingPathComponent("export.png"))

        state.tool = .select
        state.select(state.annotations.last { $0.kind == .rectangle }?.id)
        let canvas = EditorCanvasView(state: state)
        for width in [1120, 1300] {
            let host = NSHostingView(rootView: EditorView(state: state, canvas: canvas))
            let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: width, height: 700),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: .darkAqua)
            window.titlebarAppearsTransparent = true
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.5))
            let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: folder.appendingPathComponent("editor-\(width).png"))
        }
    }
}
