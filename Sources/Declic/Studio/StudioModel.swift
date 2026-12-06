import Foundation
import CoreGraphics

// MARK: - Recorded cursor

/// Cursor recorded beside the video (Studio mode). Positions are normalized
/// to the recorded frame: (0, 0) top left, (1, 1) bottom right; they can leave 0…1.
struct CursorTrack: Codable, Equatable {
    struct Sample: Codable, Equatable {
        var t: Double
        var x: Double
        var y: Double
        /// Index into `shapes` (-1 = unknown).
        var shape: Int
    }

    struct Click: Codable, Equatable {
        var t: Double
        var x: Double
        var y: Double
    }

    struct Shape: Codable, Equatable {
        /// PNG file name in the project's cursors folder.
        var file: String
        /// Hot spot and size in points.
        var hotX: Double
        var hotY: Double
        var width: Double
        var height: Double
    }

    var samples: [Sample] = []
    var clicks: [Click] = []
    var shapes: [Shape] = []
    /// Width of the recorded frame in points (cursor images are scaled from it).
    var frameWidth: Double = 1

    var times: [Double] { samples.map(\.t) }

    /// Raw position at time t (linear interpolation). `times` = `self.times`, computed once by the caller.
    func position(at t: Double, times: [Double]) -> CGPoint? {
        guard let first = samples.first, let last = samples.last else { return nil }
        if t <= first.t { return CGPoint(x: first.x, y: first.y) }
        if t >= last.t { return CGPoint(x: last.x, y: last.y) }
        let i = Self.index(in: times, before: t)
        let a = samples[i], b = samples[min(i + 1, samples.count - 1)]
        let k = b.t > a.t ? (t - a.t) / (b.t - a.t) : 0
        return CGPoint(x: a.x + (b.x - a.x) * k, y: a.y + (b.y - a.y) * k)
    }

    func shape(at t: Double, times: [Double]) -> Int {
        guard !samples.isEmpty else { return -1 }
        return samples[Self.index(in: times, before: t)].shape
    }

    /// Last index whose time is ≤ t (binary search; 0 when before the start).
    static func index(in times: [Double], before t: Double) -> Int {
        var lo = 0, hi = times.count - 1
        guard hi > 0 else { return 0 }
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if times[mid] <= t { lo = mid } else { hi = mid - 1 }
        }
        return lo
    }
}

/// Cursor position smoothed with a critically damped spring, sampled at a fixed rate.
struct SmoothedCursor {
    let rate: Double
    let start: Double
    let points: [CGPoint]

    /// `smoothing` 0 (raw) … 1 (very smooth).
    init(track: CursorTrack, smoothing: Double, rate: Double = 120) {
        self.rate = rate
        guard let first = track.samples.first, let last = track.samples.last else {
            start = 0
            points = []
            return
        }
        start = first.t
        let count = max(1, Int(((last.t - first.t) * rate).rounded(.up)) + 1)
        var result: [CGPoint] = []
        result.reserveCapacity(count)
        var p = CGPoint(x: first.x, y: first.y)
        var v = CGVector(dx: 0, dy: 0)
        // Angular frequency: high = follows closely.
        let omega = 60.0 - 52.0 * max(0, min(1, smoothing))
        let dt = 1 / rate
        let samples = track.samples
        var j = 0
        for i in 0..<count {
            let t = first.t + Double(i) * dt
            // Samples are walked in order (linear time).
            while j + 1 < samples.count && samples[j + 1].t <= t { j += 1 }
            let a = samples[j], b = samples[min(j + 1, samples.count - 1)]
            let k = b.t > a.t ? max(0, min(1, (t - a.t) / (b.t - a.t))) : 0
            let target = CGPoint(x: a.x + (b.x - a.x) * k, y: a.y + (b.y - a.y) * k)
            if smoothing <= 0 {
                p = target
            } else {
                // Exact integration step of a critically damped spring.
                let x0 = CGVector(dx: p.x - target.x, dy: p.y - target.y)
                let e = exp(-omega * dt)
                let cx = v.dx + omega * x0.dx
                let cy = v.dy + omega * x0.dy
                let nx = (x0.dx + cx * dt) * e
                let ny = (x0.dy + cy * dt) * e
                v = CGVector(dx: (cx - omega * (x0.dx + cx * dt)) * e, dy: (cy - omega * (x0.dy + cy * dt)) * e)
                p = CGPoint(x: target.x + nx, y: target.y + ny)
            }
            result.append(p)
        }
        points = result
    }

    func position(at t: Double) -> CGPoint? {
        guard !points.isEmpty else { return nil }
        let f = (t - start) * rate
        if f <= 0 { return points[0] }
        let i = Int(f)
        if i >= points.count - 1 { return points[points.count - 1] }
        let k = f - Double(i)
        let a = points[i], b = points[i + 1]
        return CGPoint(x: a.x + (b.x - a.x) * k, y: a.y + (b.y - a.y) * k)
    }
}

// MARK: - Timeline

/// A zoom or a cut on the timeline, in seconds of the original recording.
struct TimelineSegment: Codable, Equatable, Identifiable {
    enum Kind: String, Codable { case zoom, cut }

    var id = UUID()
    var kind: Kind
    var start: Double
    var end: Double
    /// Zoom only: magnification (1…4).
    var scale: Double = 2
    /// Zoom only: fixed focus (normalized), nil = follows the cursor.
    var focusX: Double?
    var focusY: Double?

    var duration: Double { end - start }
}

/// One caption line, in seconds of the original recording.
struct CaptionSegment: Codable, Equatable, Identifiable {
    var id = UUID()
    var start: Double
    var end: Double
    var text: String
}

enum CaptionPosition: String, Codable, CaseIterable {
    case bottom, top
}

/// Every edit of a Studio project (saved next to the video).
struct StudioSettings: Codable, Equatable {
    var trimStart: Double = 0
    /// nil = until the end.
    var trimEnd: Double?
    var speed: Double = 1
    var segments: [TimelineSegment] = []
    var autoZoom = true
    var zoomScale: Double = 2

    var backdrop: Backdrop = {
        var b = Backdrop()
        b.enabled = true
        b.kind = .gradient
        b.gradient = 1
        b.padding = 0.07
        b.cornerRadius = 14
        b.shadow = 0.7
        return b
    }()

    var showCursor = true
    var cursorSize: Double = 1.4
    var cursorSmoothing: Double = 0.6
    var clickEffect = true
    var hideIdleCursor = false

    var captions: [CaptionSegment] = []
    var showCaptions = true
    var captionPosition: CaptionPosition = .bottom
    var captionSize: Double = 1
    var captionLocale = ""

    var exportHeight = 1080
    var exportFPS = 60
    var exportGIF = false
}

/// Maps the edited timeline (after trim, cuts and speed) to the original recording.
struct TimeMap: Equatable {
    struct Piece: Equatable {
        var sourceStart: Double
        var sourceEnd: Double
        /// Start in the output timeline (seconds).
        var outputStart: Double
    }

    let pieces: [Piece]
    let speed: Double

    init(duration: Double, settings: StudioSettings) {
        speed = max(0.25, min(4, settings.speed))
        let end = min(settings.trimEnd ?? duration, duration)
        let start = max(0, min(settings.trimStart, end))
        // Kept ranges: [start, end] minus the cuts.
        var kept: [(Double, Double)] = [(start, end)]
        let cuts = settings.segments.filter { $0.kind == .cut }.sorted { $0.start < $1.start }
        for cut in cuts {
            kept = kept.flatMap { range -> [(Double, Double)] in
                let (a, b) = range
                guard cut.end > a, cut.start < b else { return [range] }
                var parts: [(Double, Double)] = []
                if cut.start > a { parts.append((a, cut.start)) }
                if cut.end < b { parts.append((cut.end, b)) }
                return parts
            }
        }
        var out: [Piece] = []
        var t = 0.0
        for (a, b) in kept where b - a > 0.01 {
            out.append(Piece(sourceStart: a, sourceEnd: b, outputStart: t))
            t += (b - a) / speed
        }
        pieces = out
    }

    var outputDuration: Double {
        guard let last = pieces.last else { return 0 }
        return last.outputStart + (last.sourceEnd - last.sourceStart) / speed
    }

    func sourceTime(forOutput t: Double) -> Double {
        guard let first = pieces.first else { return 0 }
        var piece = first
        for p in pieces where p.outputStart <= t { piece = p }
        let s = piece.sourceStart + (t - piece.outputStart) * speed
        return min(max(s, piece.sourceStart), piece.sourceEnd)
    }

    /// Output time of a source time (nil when it was removed).
    func outputTime(forSource s: Double) -> Double? {
        for p in pieces where s >= p.sourceStart && s <= p.sourceEnd {
            return p.outputStart + (s - p.sourceStart) / speed
        }
        return nil
    }
}

// MARK: - Zoom

enum ZoomPlanner {
    /// Zooms on bursts of clicks: clicks closer than `gap` seconds share one zoom.
    static func autoZooms(clicks: [CursorTrack.Click], duration: Double, scale: Double,
                          gap: Double = 2.5, lead: Double = 0.5, hold: Double = 1.6) -> [TimelineSegment] {
        let times = clicks.map(\.t).filter { $0 >= 0 && $0 <= duration }.sorted()
        var groups: [[Double]] = []
        for t in times {
            if let last = groups.last?.last, t - last <= gap {
                groups[groups.count - 1].append(t)
            } else {
                groups.append([t])
            }
        }
        var segments: [TimelineSegment] = []
        for g in groups {
            let start = max(0, g.first! - lead)
            let end = min(duration, g.last! + hold)
            if let last = segments.last, start <= last.end {
                segments[segments.count - 1].end = max(last.end, end)
            } else if end - start > 0.3 {
                segments.append(TimelineSegment(kind: .zoom, start: start, end: end, scale: scale))
            }
        }
        return segments
    }

    /// Transition duration in and out of a zoom.
    static let ramp = 0.55

    /// Zoom amount (1 = none) and the active segment at source time t.
    static func zoom(at t: Double, segments: [TimelineSegment]) -> (scale: Double, segment: TimelineSegment?) {
        var best: (Double, TimelineSegment?) = (1, nil)
        for s in segments where s.kind == .zoom && t > s.start - 0.001 && t < s.end + 0.001 {
            let d = max(0.05, min(ramp, s.duration / 2))
            let k = min(1, (t - s.start) / d, (s.end - t) / d)
            let eased = easeInOut(max(0, k))
            let value = 1 + (s.scale - 1) * eased
            if value > best.0 { best = (value, s) }
        }
        return best
    }

    static func easeInOut(_ x: Double) -> Double {
        x < 0.5 ? 4 * x * x * x : 1 - pow(-2 * x + 2, 3) / 2
    }

    /// Visible part of the frame (normalized, top-left origin) for a zoom on `focus`.
    static func viewport(scale: Double, focus: CGPoint) -> CGRect {
        let s = max(1, scale)
        let w = 1 / s, h = 1 / s
        var x = Double(focus.x) - w / 2
        var y = Double(focus.y) - h / 2
        x = min(max(x, 0), 1 - w)
        y = min(max(y, 0), 1 - h)
        return CGRect(x: x, y: y, width: w, height: h)
    }
}

// MARK: - Captions

enum SRTWriter {
    static func timestamp(_ t: Double) -> String {
        let ms = Int((max(0, t) * 1000).rounded())
        return String(format: "%02d:%02d:%02d,%03d", ms / 3_600_000, (ms / 60_000) % 60, (ms / 1000) % 60, ms % 1000)
    }

    /// Captions in the output timeline (removed parts dropped, speed applied).
    static func srt(_ captions: [CaptionSegment], map: TimeMap) -> String {
        var blocks: [String] = []
        for c in captions.sorted(by: { $0.start < $1.start }) {
            let text = c.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, let a = map.outputTime(forSource: c.start) ?? firstOutput(after: c.start, map: map),
                  let b = map.outputTime(forSource: c.end) ?? lastOutput(before: c.end, map: map), b > a else { continue }
            blocks.append("\(blocks.count + 1)\n\(timestamp(a)) --> \(timestamp(b))\n\(text)\n")
        }
        return blocks.joined(separator: "\n")
    }

    private static func firstOutput(after s: Double, map: TimeMap) -> Double? {
        map.pieces.first(where: { $0.sourceStart >= s }).map(\.outputStart)
    }

    private static func lastOutput(before s: Double, map: TimeMap) -> Double? {
        map.pieces.last(where: { $0.sourceEnd <= s }).map { $0.outputStart + ($0.sourceEnd - $0.sourceStart) / map.speed }
    }
}

enum CaptionBuilder {
    /// Groups timed words into readable lines (≤ `maxChars`, ≤ `maxDuration` s, split on pauses).
    static func lines(words: [(text: String, start: Double, end: Double)],
                      maxChars: Int = 42, maxDuration: Double = 4, pause: Double = 0.8) -> [CaptionSegment] {
        var result: [CaptionSegment] = []
        var current: [(text: String, start: Double, end: Double)] = []

        func flush() {
            guard let first = current.first, let last = current.last else { return }
            let text = current.map(\.text).joined(separator: " ")
            result.append(CaptionSegment(start: first.start, end: max(last.end, first.start + 0.4), text: text))
            current.removeAll()
        }

        for w in words {
            let word = w.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !word.isEmpty else { continue }
            if let first = current.first, let last = current.last {
                let length = current.map(\.text).joined(separator: " ").count + 1 + word.count
                if length > maxChars || w.end - first.start > maxDuration || w.start - last.end > pause {
                    flush()
                }
            }
            current.append((word, w.start, w.end))
            if word.hasSuffix(".") || word.hasSuffix("?") || word.hasSuffix("!") { flush() }
        }
        flush()
        return result
    }
}
