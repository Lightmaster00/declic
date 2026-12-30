import CoreGraphics
import Foundation
import Vision

/// Text that should not leave the screen: e-mail addresses, phone numbers, IBANs and card numbers.
enum SensitiveText {
    enum Kind: Equatable { case email, iban, card, phone }

    private static let email = try! NSRegularExpression(pattern: #"[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}"#, options: .caseInsensitive)
    private static let iban = try! NSRegularExpression(pattern: #"\b[A-Z]{2}\d{2}(?: ?[A-Z0-9]{4}){2,7}(?: ?[A-Z0-9]{1,4})?\b"#)
    private static let card = try! NSRegularExpression(pattern: #"(?<!\d)\d(?:[ -]?\d){12,18}(?!\d)"#)
    private static let phone = try! NSRegularExpression(pattern: #"(?<![\w+])(?:\+\d{1,3}[ .-]?)?(?:\(\d{1,4}\)[ .-]?)?\d{1,4}(?:[ .-]?\d{2,4}){2,5}(?!\w)"#)

    /// The sensitive parts of `text`, in order, never overlapping.
    static func find(in text: String) -> [(kind: Kind, range: Range<String.Index>)] {
        var found: [(kind: Kind, range: Range<String.Index>)] = []
        func add(_ kind: Kind, _ regex: NSRegularExpression, valid: (String) -> Bool) {
            for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                guard let range = Range(match.range, in: text), valid(String(text[range])),
                      !found.contains(where: { $0.range.overlaps(range) }) else { continue }
                found.append((kind, range))
            }
        }
        add(.email, email) { _ in true }
        add(.iban, iban, valid: isIBAN)
        add(.card, card, valid: isCardNumber)
        add(.phone, phone, valid: isPhoneNumber)
        return found.sorted { $0.range.lowerBound < $1.range.lowerBound }
    }

    /// The IBAN check: the country and check digits moved to the end, read as a number, modulo 97 is 1.
    static func isIBAN(_ s: String) -> Bool {
        let compact = s.uppercased().filter { !$0.isWhitespace }
        guard (15...34).contains(compact.count), compact.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return false }
        var remainder = 0
        for ch in compact.dropFirst(4) + compact.prefix(4) {
            let value = ch.isNumber ? Int(String(ch))! : Int(ch.asciiValue! - 55)
            for digit in String(value) { remainder = (remainder * 10 + Int(String(digit))!) % 97 }
        }
        return remainder == 1
    }

    /// A card number: 13 to 19 digits passing the Luhn check.
    static func isCardNumber(_ s: String) -> Bool {
        let digits = s.compactMap(\.wholeNumberValue)
        guard (13...19).contains(digits.count) else { return false }
        let sum = digits.reversed().enumerated().reduce(0) { total, item in
            let doubled = item.offset % 2 == 1 ? item.element * 2 : item.element
            return total + (doubled > 9 ? doubled - 9 : doubled)
        }
        return sum % 10 == 0
    }

    /// A phone number: 9 to 15 digits, written with a + or a leading 0, or split by spaces, dots or dashes.
    /// A date (2026-12-21) or a price has too few digits.
    static func isPhoneNumber(_ s: String) -> Bool {
        let digits = s.filter(\.isNumber)
        guard (9...15).contains(digits.count) else { return false }
        return s.hasPrefix("+") || s.hasPrefix("0") || s.hasPrefix("(") || s.contains(where: { " .-".contains($0) })
    }
}

/// Finds the sensitive text of a capture, to pixelate it.
enum Redactor {
    /// Vision's box (normalized, origin at the bottom left) in image pixels with the origin at the top left,
    /// a little larger than the text so that nothing shows at the edges.
    static func imageRect(fromNormalized box: CGRect, imageSize: CGSize, margin: CGFloat = 3) -> CGRect {
        let r = CGRect(x: box.minX * imageSize.width, y: (1 - box.maxY) * imageSize.height,
                       width: box.width * imageSize.width, height: box.height * imageSize.height)
        return r.insetBy(dx: -margin, dy: -margin).intersection(CGRect(origin: .zero, size: imageSize)).integral
    }

    /// Boxes, in image pixels from the top left, around the e-mails, phone numbers, IBANs and card numbers read in `image`.
    static func sensitiveBoxes(in image: CGImage) async -> [CGRect] {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                // Corrections would turn numbers into words.
                request.usesLanguageCorrection = false
                let size = CGSize(width: image.width, height: image.height)
                var boxes: [CGRect] = []
                if (try? VNImageRequestHandler(cgImage: image, options: [:]).perform([request])) != nil {
                    for observation in request.results ?? [] {
                        guard let candidate = observation.topCandidates(1).first else { continue }
                        for match in SensitiveText.find(in: candidate.string) {
                            guard let box = try? candidate.boundingBox(for: match.range)?.boundingBox else { continue }
                            let rect = imageRect(fromNormalized: box, imageSize: size)
                            if !rect.isEmpty { boxes.append(rect) }
                        }
                    }
                }
                continuation.resume(returning: boxes)
            }
        }
    }
}
