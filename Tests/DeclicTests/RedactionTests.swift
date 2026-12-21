import CoreText
import XCTest
@testable import Declic

final class RedactionTests: XCTestCase {
    private func kinds(_ text: String) -> [SensitiveText.Kind] { SensitiveText.find(in: text).map(\.kind) }
    private func parts(_ text: String) -> [String] { SensitiveText.find(in: text).map { String(text[$0.range]) } }

    func testFindsEmailsPhonesIBANsAndCards() {
        XCTAssertEqual(parts("Écrivez à jean.dupont@example.com demain"), ["jean.dupont@example.com"])
        XCTAssertEqual(parts("Tél. 06 12 34 56 78 ou +33 6 12 34 56 78"), ["06 12 34 56 78", "+33 6 12 34 56 78"])
        XCTAssertEqual(parts("Mobile 0612345678."), ["0612345678"])
        XCTAssertEqual(kinds("IBAN FR76 3000 6000 0112 3456 7890 189"), [.iban])
        XCTAssertEqual(parts("Carte 4111 1111 1111 1111 exp 12/29"), ["4111 1111 1111 1111"])
        XCTAssertEqual(kinds("a@b.fr, 4111-1111-1111-1111"), [.email, .card])
    }

    func testLeavesOrdinaryNumbersAlone() {
        XCTAssertEqual(parts("Le 2026-12-21 à 14:30, 1 299,00 €, version 15.2.1, page 42"), [])
        // 16 digits that fail the Luhn check are not a card.
        XCTAssertEqual(kinds("Commande 4111 1111 1111 1112"), [])
        // A wrong check digit is not an IBAN.
        XCTAssertEqual(kinds("FR76 3000 6000 0112 3456 7890 188").filter { $0 == .iban }, [])
    }

    func testChecks() {
        XCTAssertTrue(SensitiveText.isIBAN("GB82 WEST 1234 5698 7654 32"))
        XCTAssertTrue(SensitiveText.isIBAN("DE89370400440532013000"))
        XCTAssertFalse(SensitiveText.isIBAN("DE89370400440532013001"))
        XCTAssertTrue(SensitiveText.isCardNumber("5555 5555 5555 4444"))
        XCTAssertFalse(SensitiveText.isCardNumber("1234 5678 9012 3456"))
        XCTAssertFalse(SensitiveText.isPhoneNumber("12345678"))
    }

    func testVisionBoxesBecomeImagePixelsFromTheTop() {
        let size = CGSize(width: 1000, height: 500)
        // Vision: the lower left quarter.
        let r = Redactor.imageRect(fromNormalized: CGRect(x: 0, y: 0, width: 0.5, height: 0.5), imageSize: size, margin: 0)
        XCTAssertEqual(r, CGRect(x: 0, y: 250, width: 500, height: 250))
        // The margin never goes past the image.
        let edge = Redactor.imageRect(fromNormalized: CGRect(x: 0, y: 0.9, width: 0.2, height: 0.1), imageSize: size, margin: 5)
        XCTAssertEqual(edge.minY, 0)
        XCTAssertEqual(edge.minX, 0)
    }

    /// The whole path: text drawn in an image, read by Vision, boxed where it is.
    func testReadsAnEmailInAnImage() async throws {
        let width = 1400, height = 300
        let ctx = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let font = CTFontCreateWithName("Helvetica" as CFString, 56, nil)
        let text = NSAttributedString(string: "Contact : jean.dupont@example.com",
                                      attributes: [.init(kCTFontAttributeName as String): font,
                                                   .init(kCTForegroundColorAttributeName as String): CGColor(red: 0, green: 0, blue: 0, alpha: 1)])
        ctx.textPosition = CGPoint(x: 40, y: 120)
        CTLineDraw(CTLineCreateWithAttributedString(text), ctx)
        let image = try XCTUnwrap(ctx.makeImage())

        let boxes = await Redactor.sensitiveBoxes(in: image)
        XCTAssertEqual(boxes.count, 1, "\(boxes)")
        let box = try XCTUnwrap(boxes.first)
        // The text sits around y = 300 - 120 from the top, after "Contact : ".
        XCTAssertTrue(box.minY < 180 && box.maxY > 130, "\(box)")
        XCTAssertGreaterThan(box.minX, 200, "\(box)")
        XCTAssertGreaterThan(box.width, 500, "\(box)")
    }

    func testPinnedCaptureFitsTheScreen() {
        let visible = CGRect(x: 0, y: 0, width: 1440, height: 900)
        // A Retina capture shows at its size in points, where it was taken.
        let small = PinGeometry.frame(pixelSize: CGSize(width: 800, height: 400), scale: 2, origin: CGRect(x: 100, y: 200, width: 400, height: 200), visible: visible)
        XCTAssertEqual(small, CGRect(x: 100, y: 200, width: 400, height: 200))
        // Too large: shrunk to 80 % of the screen, proportions kept, centered.
        let big = PinGeometry.frame(pixelSize: CGSize(width: 4000, height: 1000), scale: 1, origin: nil, visible: visible)
        XCTAssertEqual(big.width, 1152)
        XCTAssertEqual(big.height, 288)
        XCTAssertEqual(big.midX, visible.midX, accuracy: 1)
        // Taken on a screen that is gone: centered.
        let gone = PinGeometry.frame(pixelSize: CGSize(width: 200, height: 100), scale: 1, origin: CGRect(x: 5000, y: 5000, width: 200, height: 100), visible: visible)
        XCTAssertEqual(gone.midY, visible.midY, accuracy: 1)
    }
}
