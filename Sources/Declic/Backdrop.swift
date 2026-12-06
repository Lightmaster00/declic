import AppKit
import SwiftUI

/// "Beautify" settings shared by screenshots (editor) and videos (Studio):
/// background, padding, rounded corners, shadow and an optional aspect ratio.
struct Backdrop: Codable, Equatable {
    enum Kind: String, Codable, CaseIterable {
        case transparent, gradient, solid
    }

    var enabled = false
    var kind: Kind = .gradient
    var gradient = 1
    var color = "#1C1C22"
    /// Padding, relative to the size of the content (0…0.3).
    var padding: Double = 0.08
    /// Corner radius in points (0…40).
    var cornerRadius: Double = 12
    /// Shadow strength (0…1).
    var shadow: Double = 0.6
    /// Canvas aspect ratio (AspectChoice raw value); "free" follows the content.
    var aspect = AspectChoice.free.rawValue

    var aspectChoice: AspectChoice { AspectChoice(rawValue: aspect) ?? .free }

    // MARK: Presets

    /// Diagonal gradients (top-left → bottom-right), as sRGB hex stops.
    static let gradients: [[String]] = [
        ["#FF7E5F", "#FEB47B"],
        ["#6A11CB", "#2575FC"],
        ["#00C9FF", "#92FE9D"],
        ["#F857A6", "#FF5858"],
        ["#4568DC", "#B06AB3"],
        ["#0F2027", "#203A43", "#2C5364"],
        ["#1D2B64", "#F8CDDA"],
        ["#FDFBFB", "#E2E6EA"],
        ["#C6FFDD", "#FBD786", "#F7797D"],
        ["#232526", "#414345"],
    ]

    static let solids = ["#FFFFFF", "#ECEEF2", "#1C1C22", "#000000", "#5B5BD6", "#F2C94C"]

    static func nsColor(_ hex: String) -> NSColor { NSColor(hex: hex) ?? .black }

    // MARK: Persistence (last settings used in the editor)

    private static let key = "editor.backdrop"

    static var saved: Backdrop {
        get {
            guard let data = UserDefaults.standard.data(forKey: key),
                  let value = try? JSONDecoder().decode(Backdrop.self, from: data) else { return Backdrop() }
            return value
        }
        set {
            if let data = try? JSONEncoder().encode(newValue) { UserDefaults.standard.set(data, forKey: key) }
        }
    }

    // MARK: Geometry

    /// Canvas size and where the content goes in it (pixels, origin at the top left).
    static func layout(content: CGSize, backdrop b: Backdrop) -> (canvas: CGSize, content: CGRect) {
        let w = content.width, h = content.height
        let pad = (b.padding * Double(sqrt(max(w * h, 1)))).rounded()
        var cw = w + 2 * pad
        var ch = h + 2 * pad
        if let ratio = b.aspectChoice.ratio {
            if cw / ch < ratio { cw = ch * ratio } else { ch = cw / ratio }
        }
        cw = cw.rounded()
        ch = ch.rounded()
        return (CGSize(width: cw, height: ch),
                CGRect(x: ((cw - w) / 2).rounded(), y: ((ch - h) / 2).rounded(), width: w, height: h))
    }

    // MARK: Drawing

    /// Fills `rect` with the background (nothing when transparent).
    /// `flipped`: the context is y-down (the gradient still goes from top left to bottom right).
    func drawBackground(in ctx: CGContext, rect: CGRect, flipped: Bool = false) {
        switch kind {
        case .transparent:
            break
        case .solid:
            ctx.setFillColor(Self.nsColor(color).cgColor)
            ctx.fill(rect)
        case .gradient:
            let stops = Self.gradients[max(0, min(gradient, Self.gradients.count - 1))]
            let colors = stops.map { Self.nsColor($0).cgColor } as CFArray
            let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
            guard let g = CGGradient(colorsSpace: space, colors: colors, locations: nil) else { return }
            ctx.saveGState()
            ctx.clip(to: rect)
            let top = flipped ? rect.minY : rect.maxY
            let bottom = flipped ? rect.maxY : rect.minY
            ctx.drawLinearGradient(g, start: CGPoint(x: rect.minX, y: top), end: CGPoint(x: rect.maxX, y: bottom),
                                   options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            ctx.restoreGState()
        }
    }

    /// Shadow parameters for content of the given size (pixels).
    func shadowStyle(for content: CGSize, scale: CGFloat) -> (blur: CGFloat, offset: CGFloat, alpha: CGFloat) {
        let base = max(8, min(content.width, content.height) * 0.04)
        return (blur: base * CGFloat(shadow) * 1.6 + 2 * scale,
                offset: base * CGFloat(shadow) * 0.35,
                alpha: 0.55 * CGFloat(shadow))
    }

    /// The final image: background, padding, rounded corners and shadow around `image`.
    func apply(to image: CGImage, scale: CGFloat) -> CGImage {
        guard enabled else { return image }
        let content = CGSize(width: image.width, height: image.height)
        let (canvas, rect) = Self.layout(content: content, backdrop: self)
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: nil, width: Int(canvas.width), height: Int(canvas.height),
                                  bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return image }
        // CGContext is y-up: the content rect (top-left origin) is flipped.
        let r = CGRect(x: rect.minX, y: canvas.height - rect.maxY, width: rect.width, height: rect.height)
        drawBackground(in: ctx, rect: CGRect(origin: .zero, size: canvas))

        let radius = CGFloat(cornerRadius) * max(scale, 1)
        let path = CGPath(roundedRect: r, cornerWidth: min(radius, r.width / 2), cornerHeight: min(radius, r.height / 2),
                          transform: nil)
        if shadow > 0 {
            let s = shadowStyle(for: content, scale: max(scale, 1))
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: -s.offset), blur: s.blur,
                          color: NSColor.black.withAlphaComponent(s.alpha).cgColor)
            ctx.addPath(path)
            ctx.setFillColor(NSColor.black.cgColor)
            ctx.fillPath()
            ctx.restoreGState()
        }
        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()
        ctx.interpolationQuality = .high
        ctx.draw(image, in: r)
        ctx.restoreGState()
        return ctx.makeImage() ?? image
    }
}

// MARK: - Controls

/// Swatch of a background preset.
struct BackdropSwatch: View {
    let backdrop: Backdrop
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Canvas { ctx, size in
                ctx.withCGContext { cg in
                    backdrop.drawBackground(in: cg, rect: CGRect(origin: .zero, size: size), flipped: true)
                }
            }
            .background(CheckerboardView())
            .frame(width: 30, height: 30)
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(selected ? Color.accentColor : Color.primary.opacity(0.15), lineWidth: selected ? 2.5 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Grey checkerboard (transparent background).
struct CheckerboardView: View {
    var body: some View {
        Canvas { ctx, size in
            let cell: CGFloat = 6
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(white: 0.85)))
            var y: CGFloat = 0
            var row = 0
            while y < size.height {
                var x: CGFloat = row % 2 == 0 ? 0 : cell
                while x < size.width {
                    ctx.fill(Path(CGRect(x: x, y: y, width: cell, height: cell)), with: .color(Color(white: 0.7)))
                    x += cell * 2
                }
                y += cell
                row += 1
            }
        }
    }
}

/// Background / padding / corners / shadow / ratio settings (editor popover and Studio inspector).
struct BackdropControls: View {
    @Binding var backdrop: Backdrop
    var showsToggle = true

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if showsToggle {
                Toggle(S.beautify, isOn: $backdrop.enabled)
                    .toggleStyle(.switch)
                    .font(.system(size: 13, weight: .semibold))
            }
            Group {
                Text(S.background).font(.system(size: 11, weight: .semibold)).foregroundColor(.secondary)
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(30), spacing: 7), count: 6), alignment: .leading, spacing: 7) {
                    BackdropSwatch(backdrop: variant { $0.kind = .transparent },
                                   selected: backdrop.kind == .transparent) { backdrop.kind = .transparent }
                    ForEach(Backdrop.gradients.indices, id: \.self) { i in
                        BackdropSwatch(backdrop: variant { $0.kind = .gradient; $0.gradient = i },
                                       selected: backdrop.kind == .gradient && backdrop.gradient == i) {
                            backdrop.kind = .gradient
                            backdrop.gradient = i
                        }
                    }
                    ForEach(Backdrop.solids, id: \.self) { hex in
                        BackdropSwatch(backdrop: variant { $0.kind = .solid; $0.color = hex },
                                       selected: backdrop.kind == .solid && backdrop.color == hex) {
                            backdrop.kind = .solid
                            backdrop.color = hex
                        }
                    }
                    ColorPicker("", selection: Binding(
                        get: { Color(nsColor: Backdrop.nsColor(backdrop.color)) },
                        set: { backdrop.kind = .solid; backdrop.color = NSColor($0).hexString }
                    ), supportsOpacity: false)
                    .labelsHidden()
                    .frame(width: 30, height: 30)
                }

                slider(S.padding, value: $backdrop.padding, range: 0...0.3)
                slider(S.corners, value: $backdrop.cornerRadius, range: 0...40)
                slider(S.shadow, value: $backdrop.shadow, range: 0...1)

                Picker(S.aspectRatio, selection: $backdrop.aspect) {
                    Text(S.aspectAuto).tag(AspectChoice.free.rawValue)
                    ForEach(AspectChoice.allCases.filter { $0 != .free }) { Text($0.rawValue).tag($0.rawValue) }
                }
            }
            .disabled(showsToggle && !backdrop.enabled)
            .opacity(showsToggle && !backdrop.enabled ? 0.45 : 1)
        }
    }

    private func variant(_ change: (inout Backdrop) -> Void) -> Backdrop {
        var b = backdrop
        change(&b)
        return b
    }

    private func slider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>) -> some View {
        HStack {
            Text(title).frame(width: 92, alignment: .leading)
            Slider(value: value, in: range)
        }
        .font(.system(size: 12))
    }
}
