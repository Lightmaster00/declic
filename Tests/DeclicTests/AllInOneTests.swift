import XCTest
import CoreText
@testable import Declic

final class SelectionGeometryTests: XCTestCase {
    private let bounds = CGRect(x: 0, y: 0, width: 1000, height: 800)

    func testConstrainedKeepsRatioAndDirection() {
        let r = SelectionGeometry.constrained(anchor: CGPoint(x: 100, y: 100), to: CGPoint(x: 500, y: 150),
                                              ratio: 16.0 / 9.0, in: bounds)
        XCTAssertEqual(r.minX, 100, accuracy: 0.001)
        XCTAssertEqual(r.minY, 100, accuracy: 0.001)
        XCTAssertEqual(r.width / r.height, 16.0 / 9.0, accuracy: 0.001)
        XCTAssertEqual(r.width, 400, accuracy: 0.001)

        // Dragging towards the bottom left grows from the anchor in that direction.
        let l = SelectionGeometry.constrained(anchor: CGPoint(x: 600, y: 600), to: CGPoint(x: 500, y: 300),
                                              ratio: 1, in: bounds)
        XCTAssertEqual(l.maxX, 600, accuracy: 0.001)
        XCTAssertEqual(l.maxY, 600, accuracy: 0.001)
        XCTAssertEqual(l.width, 300, accuracy: 0.001)
        XCTAssertEqual(l.height, 300, accuracy: 0.001)
    }

    func testConstrainedStaysInsideBounds() {
        let r = SelectionGeometry.constrained(anchor: CGPoint(x: 900, y: 100), to: CGPoint(x: 1000, y: 800),
                                              ratio: 1, in: bounds)
        XCTAssertTrue(bounds.insetBy(dx: -0.001, dy: -0.001).contains(r))
        XCTAssertEqual(r.width, r.height, accuracy: 0.001)
        XCTAssertEqual(r.width, 100, accuracy: 0.001)
    }

    func testEdgeResizeKeepsRatioAndOppositeEdge() {
        let start = CGRect(x: 200, y: 200, width: 160, height: 90)
        let r = SelectionGeometry.resized(start, handle: 3, to: CGPoint(x: 520, y: 250), ratio: 16.0 / 9.0, in: bounds)
        XCTAssertEqual(r.minX, 200, accuracy: 0.001)
        XCTAssertEqual(r.width, 320, accuracy: 0.001)
        XCTAssertEqual(r.height, 180, accuracy: 0.001)
        XCTAssertEqual(r.midY, start.midY, accuracy: 0.001)
    }

    func testCornerResizeUsesOppositeCornerAsAnchor() {
        let start = CGRect(x: 200, y: 200, width: 100, height: 100)
        // Handle 4 = top right: the bottom-left corner stays put.
        let r = SelectionGeometry.resized(start, handle: 4, to: CGPoint(x: 400, y: 330), ratio: 1, in: bounds)
        XCTAssertEqual(r.minX, 200, accuracy: 0.001)
        XCTAssertEqual(r.minY, 200, accuracy: 0.001)
        XCTAssertEqual(r.width, 200, accuracy: 0.001)
        XCTAssertEqual(r.height, 200, accuracy: 0.001)
    }

    func testCenteredFitsAndClamps() {
        let r = SelectionGeometry.centered(size: CGSize(width: 2000, height: 1000), on: CGPoint(x: 10, y: 10), in: bounds)
        XCTAssertEqual(r.width, 1000, accuracy: 0.001)
        XCTAssertEqual(r.height, 500, accuracy: 0.001)
        XCTAssertTrue(bounds.insetBy(dx: -0.001, dy: -0.001).contains(r))

        let small = SelectionGeometry.centered(size: CGSize(width: 200, height: 100), on: CGPoint(x: 990, y: 400), in: bounds)
        XCTAssertEqual(small.maxX, 1000, accuracy: 0.001)
        XCTAssertEqual(small.midY, 400, accuracy: 0.001)
    }

    func testAspectChoices() {
        XCTAssertNil(AspectChoice.free.ratio)
        XCTAssertEqual(AspectChoice.sixteenNine.ratio!, 16.0 / 9.0, accuracy: 0.0001)
        XCTAssertEqual(AspectChoice(rawValue: "9:16"), .nineSixteen)
    }
}

final class TextRecognizerTests: XCTestCase {
    func testReadingOrder() {
        // Vision boxes: origin at the bottom left, so higher midY = higher on the page.
        let items: [(text: String, box: CGRect)] = [
            ("world", CGRect(x: 0.5, y: 0.80, width: 0.2, height: 0.05)),
            ("second line", CGRect(x: 0.1, y: 0.60, width: 0.5, height: 0.05)),
            ("Hello", CGRect(x: 0.1, y: 0.81, width: 0.2, height: 0.05)),
        ]
        XCTAssertEqual(TextRecognizer.orderedLines(items), ["Hello world", "second line"])
    }

    func testRecognizesRenderedText() async throws {
        let width = 600, height = 120
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return XCTFail("context")
        }
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let font = CTFontCreateWithName("Helvetica" as CFString, 48, nil)
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0, alpha: 1),
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: "Declic OCR 2026", attributes: attributes))
        ctx.textPosition = CGPoint(x: 20, y: 40)
        CTLineDraw(line, ctx)
        let image = try XCTUnwrap(ctx.makeImage())

        let text = try await TextRecognizer.recognize(image)
        XCTAssertTrue(text.contains("Declic"), "recognized: \(text)")
        XCTAssertTrue(text.contains("2026"), "recognized: \(text)")
    }
}

final class BackdropTests: XCTestCase {
    func testLayoutAddsPaddingAndCentersContent() {
        var b = Backdrop()
        b.enabled = true
        b.padding = 0.1
        let (canvas, rect) = Backdrop.layout(content: CGSize(width: 400, height: 400), backdrop: b)
        XCTAssertEqual(canvas, CGSize(width: 480, height: 480))
        XCTAssertEqual(rect, CGRect(x: 40, y: 40, width: 400, height: 400))
    }

    func testLayoutHonoursAspectRatio() {
        var b = Backdrop()
        b.enabled = true
        b.padding = 0
        b.aspect = AspectChoice.sixteenNine.rawValue
        let (canvas, rect) = Backdrop.layout(content: CGSize(width: 900, height: 900), backdrop: b)
        XCTAssertEqual(canvas.width / canvas.height, 16.0 / 9.0, accuracy: 0.01)
        XCTAssertEqual(canvas.height, 900)
        XCTAssertEqual(rect.midX, canvas.width / 2, accuracy: 1)
    }

    func testApplyProducesCanvasSizedImage() throws {
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 200, height: 100, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 200, height: 100))
        let image = try XCTUnwrap(ctx.makeImage())
        var b = Backdrop()
        b.enabled = true
        b.padding = 0.2
        let out = b.apply(to: image, scale: 2)
        let expected = Backdrop.layout(content: CGSize(width: 200, height: 100), backdrop: b).canvas
        XCTAssertEqual(out.width, Int(expected.width))
        XCTAssertEqual(out.height, Int(expected.height))
        b.enabled = false
        XCTAssertEqual(b.apply(to: image, scale: 2).width, 200)
    }

    func testCodableRoundTrip() throws {
        var b = Backdrop()
        b.enabled = true
        b.kind = .solid
        b.color = "#123456"
        let data = try JSONEncoder().encode(b)
        XCTAssertEqual(try JSONDecoder().decode(Backdrop.self, from: data), b)
    }
}
