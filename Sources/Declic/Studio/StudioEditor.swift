import AppKit
@preconcurrency import AVFoundation
import AVKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Document

/// State of the Studio editor: the project, its edits and the preview player.
@MainActor
final class StudioDocument: ObservableObject {
    let project: StudioProject
    let asset: AVURLAsset
    let cursor: CursorTrack?
    private let cursorImages: [Int: CGImage]

    @Published private(set) var duration: Double = 0
    @Published private(set) var sourceSize: CGSize = .zero
    @Published private(set) var hasAudio = false
    @Published var settings: StudioSettings {
        didSet {
            guard settings != oldValue else { return }
            project.save(settings: settings)
            scheduleRebuild()
        }
    }
    @Published var selection: UUID?
    /// Playhead, in seconds of the original recording.
    @Published var sourceTime: Double = 0
    @Published private(set) var isPlaying = false
    @Published private(set) var exportProgress: Double?
    @Published private(set) var captionProgress: Double?
    @Published var message: String?

    let player = AVPlayer()
    private(set) var map = TimeMap(duration: 0, settings: StudioSettings())
    private var rebuildTask: Task<Void, Never>?
    private var timeObserver: Any?
    private var loaded = false

    init(project: StudioProject) {
        self.project = project
        asset = AVURLAsset(url: project.videoURL)
        let track = project.loadCursor()
        cursor = track
        var images: [Int: CGImage] = [:]
        for (i, shape) in (track?.shapes ?? []).enumerated() {
            if let image = project.cursorImage(shape) { images[i] = image }
        }
        cursorImages = images
        let saved = project.loadSettings()
        settings = saved ?? StudioSettings()
        if settings.captionLocale.isEmpty { settings.captionLocale = CaptionTranscriber.defaultLanguage }

        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30), queue: .main) { [weak self] time in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.isPlaying = self.player.rate > 0
                guard self.isPlaying else { return }
                self.sourceTime = self.map.sourceTime(forOutput: time.seconds)
            }
        }

        Task {
            await load(fresh: saved == nil)
        }
    }

    private func load(fresh: Bool) async {
        do {
            duration = try await asset.load(.duration).seconds
            if let track = try await asset.loadTracks(withMediaType: .video).first {
                let size = try await track.load(.naturalSize)
                sourceSize = CGSize(width: abs(size.width), height: abs(size.height))
            }
            hasAudio = !(try await asset.loadTracks(withMediaType: .audio)).isEmpty
        } catch {
            message = error.localizedDescription
        }
        loaded = true
        if fresh, let cursor, settings.autoZoom {
            settings.segments = ZoomPlanner.autoZooms(clicks: cursor.clicks, duration: duration, scale: settings.zoomScale)
        }
        await rebuild()
    }

    func stop() {
        player.pause()
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
    }

    // MARK: Preview

    private func scheduleRebuild() {
        guard loaded else { return }
        rebuildTask?.cancel()
        rebuildTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 120_000_000)
            guard !Task.isCancelled else { return }
            await self?.rebuild()
        }
    }

    private func makeRenderer(shortSide: Int) -> StudioRenderer {
        StudioRenderer(settings: settings, sourceSize: sourceSize, duration: duration, cursor: cursor,
                       cursorImages: cursorImages, shortSide: shortSide)
    }

    private func rebuild() async {
        guard duration > 0, sourceSize.width > 0 else { return }
        let renderer = makeRenderer(shortSide: 720)
        do {
            let (composition, video) = try await StudioComposer.make(asset: asset, renderer: renderer, fps: 30)
            let item = AVPlayerItem(asset: composition)
            item.videoComposition = video
            item.audioTimePitchAlgorithm = .spectral
            let wasPlaying = player.rate > 0
            map = renderer.map
            let resume = map.outputTime(forSource: sourceTime) ?? 0
            player.replaceCurrentItem(with: item)
            await player.seek(to: CMTime(seconds: resume, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
            if wasPlaying { player.play() }
        } catch {
            message = error.localizedDescription
        }
    }

    func togglePlay() {
        if player.rate > 0 {
            player.pause()
        } else {
            if let item = player.currentItem, player.currentTime() >= item.duration - CMTime(value: 1, timescale: 10) {
                player.seek(to: .zero)
            }
            player.play()
        }
        isPlaying = player.rate > 0
    }

    /// Moves the playhead (seconds of the original recording).
    func seek(to t: Double) {
        let s = min(max(t, 0), duration)
        sourceTime = s
        let output = map.outputTime(forSource: s)
            ?? map.pieces.first(where: { $0.sourceStart >= s }).map(\.outputStart)
            ?? map.outputDuration
        player.seek(to: CMTime(seconds: output, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    var outputTime: Double { map.outputTime(forSource: sourceTime) ?? 0 }

    // MARK: Segments

    var selectedSegment: TimelineSegment? {
        settings.segments.first { $0.id == selection }
    }

    func addSegment(_ kind: TimelineSegment.Kind) {
        let length = kind == .zoom ? 3.0 : 2.0
        let start = min(sourceTime, max(0, duration - length))
        let segment = TimelineSegment(kind: kind, start: start, end: min(duration, start + length), scale: settings.zoomScale)
        settings.segments.append(segment)
        selection = segment.id
    }

    func update(_ segment: TimelineSegment) {
        guard let i = settings.segments.firstIndex(where: { $0.id == segment.id }) else { return }
        settings.segments[i] = segment
    }

    func deleteSelection() {
        guard let selection else { return }
        settings.segments.removeAll { $0.id == selection }
        settings.captions.removeAll { $0.id == selection }
        self.selection = nil
    }

    func regenerateZooms() {
        guard let cursor else { return }
        let others = settings.segments.filter { $0.kind != .zoom }
        settings.segments = others + ZoomPlanner.autoZooms(clicks: cursor.clicks, duration: duration, scale: settings.zoomScale)
    }

    /// Fixes the zoom's focus on the cursor's position at the playhead (or lets it follow the cursor again).
    func setFollowsCursor(_ follows: Bool, for segment: TimelineSegment) {
        var s = segment
        if follows {
            s.focusX = nil
            s.focusY = nil
        } else {
            let p = cursor.flatMap { track in track.position(at: max(segment.start, min(sourceTime, segment.end)), times: track.times) }
                ?? CGPoint(x: 0.5, y: 0.5)
            s.focusX = min(max(Double(p.x), 0), 1)
            s.focusY = min(max(Double(p.y), 0), 1)
        }
        update(s)
    }

    // MARK: Captions

    func generateCaptions() {
        guard captionProgress == nil else { return }
        captionProgress = 0
        let url = project.videoURL
        let language = settings.captionLocale
        Task {
            do {
                let captions = try await CaptionTranscriber.transcribe(url: url, language: language) { [weak self] p in
                    self?.captionProgress = p
                }
                self.settings.captions = captions
                self.settings.showCaptions = true
                if captions.isEmpty { self.message = S.speechNothingHeard }
            } catch {
                self.message = error.localizedDescription
            }
            self.captionProgress = nil
        }
    }

    func exportSRT(from window: NSWindow?) {
        let srt = SRTWriter.srt(settings.captions, map: map)
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "srt") ?? .plainText]
        panel.nameFieldStringValue = "\(project.name).srt"
        panel.directoryURL = Prefs.shared.saveFolder
        let handler: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            do { try srt.write(to: url, atomically: true, encoding: .utf8) } catch {
                self?.message = error.localizedDescription
            }
        }
        if let window { panel.beginSheetModal(for: window, completionHandler: handler) } else { handler(panel.runModal()) }
    }

    // MARK: Export

    func export() {
        guard exportProgress == nil, duration > 0 else { return }
        player.pause()
        exportProgress = 0
        let renderer = makeRenderer(shortSide: settings.exportHeight)
        let fps = settings.exportFPS
        let asGIF = settings.exportGIF
        let asset = self.asset
        Task {
            do {
                let (composition, video) = try await StudioComposer.make(asset: asset, renderer: renderer, fps: fps)
                let folder = FileUtil.newTempFolder()
                let mp4 = folder.appendingPathComponent("\(S.recordingPrefix) \(FileUtil.timestamp()).mp4")
                try await StudioComposer.export(composition: composition, video: video, to: mp4) { [weak self] p in
                    self?.exportProgress = asGIF ? p * 0.7 : p
                }
                var output = mp4
                if asGIF {
                    let prefs = Prefs.shared
                    let gif = mp4.deletingPathExtension().appendingPathExtension("gif")
                    try await GIFExporter.export(videoURL: mp4, to: gif, fps: prefs.gifFPS, maxWidth: prefs.gifWidth)
                    try? FileManager.default.removeItem(at: mp4)
                    output = gif
                }
                self.exportProgress = nil
                await RecordingController.shared.deliverVideo(output, isGIF: asGIF)
            } catch {
                self.exportProgress = nil
                self.message = error.localizedDescription
            }
        }
    }
}

// MARK: - Window

@MainActor
final class StudioWindowController: NSWindowController, NSWindowDelegate {
    private static var instances: [StudioWindowController] = []
    let document: StudioDocument

    static func open(_ project: StudioProject) {
        if let existing = instances.first(where: { $0.document.project.folder == project.folder }) {
            NSApp.activate(ignoringOtherApps: true)
            existing.window?.makeKeyAndOrderFront(nil)
            return
        }
        let controller = StudioWindowController(project: project)
        instances.append(controller)
        NSApp.activate(ignoringOtherApps: true)
        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
    }

    /// Lets the user reopen a project from the Studio folder.
    static func openProjectPanel() {
        let panel = NSOpenPanel()
        panel.directoryURL = StudioProject.root
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.treatsFilePackagesAsDirectories = false
        panel.message = S.openStudioProjectHelp
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let project = StudioProject(folder: url)
        guard FileManager.default.fileExists(atPath: project.videoURL.path) else {
            NSSound.beep()
            return
        }
        open(project)
    }

    private var keyMonitor: Any?

    init(project: StudioProject) {
        document = StudioDocument(project: project)
        let visible = NSScreen.underMouse.visibleFrame
        let size = CGSize(width: min(1360, visible.width * 0.94), height: min(860, visible.height * 0.92))
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.title = "\(S.studio) — \(project.name)"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = NSColor(calibratedWhite: 0.1, alpha: 1)
        window.isReleasedWhenClosed = false
        window.minSize = CGSize(width: 1000, height: 640)
        window.contentView = NSHostingView(rootView: StudioView(document: document))
        window.center()
        super.init(window: window)
        window.delegate = self
        // Space = play/pause, Delete = remove the selection; not while typing a caption.
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            MainActor.assumeIsolated {
                guard let self, let window = self.window, event.window === window,
                      !(window.firstResponder is NSText),
                      event.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return event }
                switch Int(event.keyCode) {
                case 49: self.document.togglePlay(); return nil
                case 51, 117: self.document.deleteSelection(); return nil
                default: return event
                }
            }
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not implemented") }

    func windowWillClose(_ notification: Notification) {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        document.stop()
        StudioWindowController.instances.removeAll { $0 === self }
    }
}

// MARK: - Views

struct StudioView: View {
    @ObservedObject var document: StudioDocument

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                header
                PlayerPreview(player: document.player)
                    .background(Color.black.opacity(0.35))
                    .overlay(alignment: .bottom) { messageView }
                StudioTimeline(document: document)
                    .frame(height: 168)
                    .background(Color(white: 0.13))
            }
            Rectangle().fill(Color.black.opacity(0.5)).frame(width: 1)
            StudioInspector(document: document)
                .frame(width: 320)
                .background(VisualEffectBackground(material: .sidebar))
        }
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
    }

    private var header: some View {
        HStack(spacing: 12) {
            Text(S.studio)
                .font(.system(size: 14, weight: .semibold))
            Text(document.project.name)
                .font(.system(size: 12))
                .foregroundColor(.secondary)
                .lineLimit(1)
            Spacer()
            if let p = document.exportProgress {
                ProgressView(value: p)
                    .frame(width: 140)
                Text("\(Int(p * 100)) %").font(.system(size: 11).monospacedDigit()).foregroundColor(.secondary)
            }
            Button {
                document.export()
            } label: {
                Label(S.export, systemImage: "square.and.arrow.up")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(document.exportProgress != nil)
            .keyboardShortcut("e", modifiers: .command)
        }
        .padding(.leading, 84)
        .padding(.trailing, 14)
        .frame(height: 52)
        .background(WindowDragArea())
        .background(VisualEffectBackground(material: .titlebar))
    }

    @ViewBuilder private var messageView: some View {
        if let message = document.message {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundColor(.yellow)
                Text(message).font(.system(size: 12))
                Button { document.message = nil } label: { Image(systemName: "xmark") }
                    .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .hudBackground(cornerRadius: 16)
            .padding(14)
        }
    }
}

/// AVPlayerView without controls (the timeline drives playback).
struct PlayerPreview: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.player = player
        view.controlsStyle = .none
        view.videoGravity = .resizeAspect
        return view
    }

    func updateNSView(_ nsView: AVPlayerView, context: Context) {
        if nsView.player !== player { nsView.player = player }
    }
}

// MARK: - Timeline

struct StudioTimeline: View {
    @ObservedObject var document: StudioDocument

    private let rowHeight: CGFloat = 26

    var body: some View {
        VStack(spacing: 8) {
            transport
            GeometryReader { geo in
                let width = geo.size.width
                ZStack(alignment: .topLeading) {
                    VStack(alignment: .leading, spacing: 6) {
                        clipRow(width: width)
                        segmentRow(.zoom, width: width)
                        segmentRow(.cut, width: width)
                        captionRow(width: width)
                    }
                    playhead(width: width, height: geo.size.height)
                }
                .coordinateSpace(name: "timeline")
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                    document.seek(to: time(at: value.location.x, width: width))
                })
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 10)
        }
    }

    private var transport: some View {
        HStack(spacing: 10) {
            Button { document.togglePlay() } label: {
                Image(systemName: document.isPlaying ? "pause.fill" : "play.fill")
                    .frame(width: 18)
            }
            .help("\(S.playPause) (Space)")

            Text("\(Self.clock(document.outputTime)) / \(Self.clock(document.map.outputDuration))")
                .font(.system(size: 12, weight: .medium).monospacedDigit())
                .foregroundColor(.secondary)

            Spacer()

            Button { document.addSegment(.zoom) } label: { Label(S.addZoom, systemImage: "plus.magnifyingglass") }
            Button { document.addSegment(.cut) } label: { Label(S.addCut, systemImage: "scissors") }
            Button { document.deleteSelection() } label: { Image(systemName: "trash") }
                .disabled(document.selection == nil)
                .help("\(S.delete) (⌫)")

            Picker("", selection: $document.settings.speed) {
                ForEach([0.5, 0.75, 1, 1.25, 1.5, 2], id: \.self) { v in
                    Text(v == 1 ? "1×" : String(format: "%g×", v)).tag(v)
                }
            }
            .labelsHidden()
            .frame(width: 76)
            .help(S.speed)
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .padding(.horizontal, 16)
        .padding(.top, 10)
    }

    static func clock(_ t: Double) -> String {
        let s = max(0, t)
        return String(format: "%d:%02d.%d", Int(s) / 60, Int(s) % 60, Int((s * 10).truncatingRemainder(dividingBy: 10)))
    }

    private func x(_ t: Double, width: CGFloat) -> CGFloat {
        guard document.duration > 0 else { return 0 }
        return CGFloat(t / document.duration) * width
    }

    private func time(at x: CGFloat, width: CGFloat) -> Double {
        guard width > 0 else { return 0 }
        return Double(min(max(x / width, 0), 1)) * document.duration
    }

    // Recording bar with trim handles.
    private func clipRow(width: CGFloat) -> some View {
        let start = document.settings.trimStart
        let end = document.settings.trimEnd ?? document.duration
        return ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 7).fill(Color.white.opacity(0.06))
            RoundedRectangle(cornerRadius: 7)
                .fill(LinearGradient(colors: [Color.accentColor.opacity(0.55), Color.accentColor.opacity(0.35)],
                                     startPoint: .top, endPoint: .bottom))
                .frame(width: max(0, x(end, width: width) - x(start, width: width)))
                .offset(x: x(start, width: width))
            trimHandle(isStart: true, width: width).offset(x: x(start, width: width) - 1)
            trimHandle(isStart: false, width: width).offset(x: x(end, width: width) - 11)
        }
        .frame(height: 38)
    }

    private func trimHandle(isStart: Bool, width: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 4)
            .fill(Color.white)
            .frame(width: 12, height: 38)
            .overlay(Capsule().fill(Color.black.opacity(0.4)).frame(width: 2, height: 14))
            .contentShape(Rectangle())
            .highPriorityGesture(DragGesture(coordinateSpace: .named("timeline")).onChanged { value in
                let t = time(at: value.location.x, width: width)
                var s = document.settings
                let end = s.trimEnd ?? document.duration
                if isStart {
                    s.trimStart = min(max(0, t), end - 0.3)
                } else {
                    let e = max(min(document.duration, t), s.trimStart + 0.3)
                    s.trimEnd = e >= document.duration - 0.01 ? nil : e
                }
                document.settings = s
                document.seek(to: isStart ? s.trimStart : (s.trimEnd ?? document.duration))
            })
            .help(S.trim)
    }

    private func segmentRow(_ kind: TimelineSegment.Kind, width: CGFloat) -> some View {
        ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.04))
            Text(kind == .zoom ? S.zooms : S.cuts)
                .font(.system(size: 10, weight: .medium))
                .foregroundColor(.white.opacity(0.3))
                .padding(.leading, 6)
                .allowsHitTesting(false)
            ForEach(document.settings.segments.filter { $0.kind == kind }) { segment in
                SegmentBlock(document: document, segment: segment, width: width)
            }
        }
        .frame(height: rowHeight)
    }

    private func captionRow(width: CGFloat) -> some View {
        ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.04))
            Text(S.captions)
                .font(.system(size: 10, weight: .medium))
                .foregroundColor(.white.opacity(0.3))
                .padding(.leading, 6)
                .allowsHitTesting(false)
            ForEach(document.settings.captions) { c in
                RoundedRectangle(cornerRadius: 3)
                    .fill(Color.yellow.opacity(document.selection == c.id ? 0.9 : 0.45))
                    .frame(width: max(3, x(c.end, width: width) - x(c.start, width: width)), height: 12)
                    .offset(x: x(c.start, width: width))
                    .help(c.text)
                    .onTapGesture {
                        document.selection = c.id
                        document.seek(to: c.start)
                    }
            }
        }
        .frame(height: 18)
    }

    private func playhead(width: CGFloat, height: CGFloat) -> some View {
        Rectangle()
            .fill(Color.white)
            .frame(width: 2, height: height)
            .shadow(color: .black.opacity(0.5), radius: 2)
            .offset(x: x(document.sourceTime, width: width) - 1)
            .allowsHitTesting(false)
    }
}

/// A zoom or a cut: click to select, drag to move, drag an edge to resize.
struct SegmentBlock: View {
    @ObservedObject var document: StudioDocument
    let segment: TimelineSegment
    let width: CGFloat
    @State private var origin: TimelineSegment?

    private var selected: Bool { document.selection == segment.id }
    private var color: Color { segment.kind == .zoom ? Color(red: 0.36, green: 0.55, blue: 1) : Color(red: 1, green: 0.36, blue: 0.36) }

    var body: some View {
        let duration = max(document.duration, 0.001)
        let x0 = CGFloat(segment.start / duration) * width
        let w = max(10, CGFloat(segment.duration / duration) * width)
        return RoundedRectangle(cornerRadius: 6)
            .fill(color.opacity(selected ? 0.95 : 0.6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.white.opacity(selected ? 0.9 : 0), lineWidth: 1.5))
            .overlay(alignment: .leading) {
                HStack(spacing: 4) {
                    Image(systemName: segment.kind == .zoom ? "plus.magnifyingglass" : "scissors")
                    if segment.kind == .zoom { Text(String(format: "%.1f×", segment.scale)) }
                }
                .font(.system(size: 10, weight: .semibold))
                .foregroundColor(.white)
                .padding(.leading, 7)
                .lineLimit(1)
            }
            .overlay(alignment: .leading) { edge(isStart: true) }
            .overlay(alignment: .trailing) { edge(isStart: false) }
            .frame(width: w)
            .offset(x: x0)
            .highPriorityGesture(
                DragGesture(minimumDistance: 2)
                    .onChanged { value in
                        if origin == nil { origin = segment; document.selection = segment.id }
                        guard let o = origin else { return }
                        let dt = Double(value.translation.width / width) * duration
                        var s = o
                        let length = o.duration
                        s.start = min(max(0, o.start + dt), duration - length)
                        s.end = s.start + length
                        document.update(s)
                    }
                    .onEnded { _ in origin = nil }
            )
            .onTapGesture {
                document.selection = segment.id
                document.seek(to: segment.start)
            }
    }

    private func edge(isStart: Bool) -> some View {
        Rectangle()
            .fill(Color.white.opacity(0.001))
            .frame(width: 8)
            .onHover { inside in
                if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
            }
            .highPriorityGesture(
                DragGesture(minimumDistance: 1)
                    .onChanged { value in
                        if origin == nil { origin = segment; document.selection = segment.id }
                        guard let o = origin else { return }
                        let duration = max(document.duration, 0.001)
                        let dt = Double(value.translation.width / width) * duration
                        var s = o
                        if isStart {
                            s.start = min(max(0, o.start + dt), o.end - 0.3)
                        } else {
                            s.end = max(min(duration, o.end + dt), o.start + 0.3)
                        }
                        document.update(s)
                    }
                    .onEnded { _ in origin = nil }
            )
    }
}

// MARK: - Inspector

struct StudioInspector: View {
    @ObservedObject var document: StudioDocument

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let segment = document.selectedSegment {
                    section(segment.kind == .zoom ? S.zoom : S.cutSegment, symbol: segment.kind == .zoom ? "plus.magnifyingglass" : "scissors") {
                        segmentEditor(segment)
                    }
                }

                section(S.background, symbol: "photo.artframe") {
                    BackdropControls(backdrop: $document.settings.backdrop)
                }

                if document.cursor != nil {
                    section(S.cursor, symbol: "cursorarrow") {
                        Toggle(S.showCursor, isOn: $document.settings.showCursor)
                        slider(S.cursorSize, value: $document.settings.cursorSize, range: 0.6...3)
                        slider(S.smoothing, value: $document.settings.cursorSmoothing, range: 0...1)
                        Toggle(S.clickEffect, isOn: $document.settings.clickEffect)
                    }

                    section(S.zooms, symbol: "plus.magnifyingglass") {
                        slider(S.zoomLevel, value: $document.settings.zoomScale, range: 1.2...4)
                        Button(S.zoomOnClicks) { document.regenerateZooms() }
                            .help(S.zoomOnClicksHelp)
                    }
                }

                section(S.captions, symbol: "captions.bubble") { captionsSection }

                section(S.export, symbol: "square.and.arrow.up") {
                    Picker(S.resolution, selection: $document.settings.exportHeight) {
                        Text("720p").tag(720)
                        Text("1080p").tag(1080)
                        Text("1440p").tag(1440)
                        Text("4K").tag(2160)
                    }
                    Picker(S.frameRate, selection: $document.settings.exportFPS) {
                        Text("30 fps").tag(30)
                        Text("60 fps").tag(60)
                    }
                    Picker(S.format, selection: $document.settings.exportGIF) {
                        Text("MP4").tag(false)
                        Text("GIF").tag(true)
                    }
                    .pickerStyle(.segmented)
                }
            }
            .padding(16)
            .padding(.top, 40)
        }
        .font(.system(size: 12))
    }

    @ViewBuilder private func segmentEditor(_ segment: TimelineSegment) -> some View {
        Text("\(StudioTimeline.clock(segment.start)) → \(StudioTimeline.clock(segment.end))")
            .font(.system(size: 11).monospacedDigit())
            .foregroundColor(.secondary)
        if segment.kind == .zoom {
            slider(S.zoomLevel, value: Binding(get: { segment.scale }, set: { v in
                var s = segment
                s.scale = v
                document.update(s)
            }), range: 1.2...4)
            if document.cursor != nil {
                Toggle(S.followCursor, isOn: Binding(get: { segment.focusX == nil }, set: {
                    document.setFollowsCursor($0, for: segment)
                }))
            }
        }
        Button(role: .destructive) { document.deleteSelection() } label: { Label(S.delete, systemImage: "trash") }
    }

    @ViewBuilder private var captionsSection: some View {
        if !document.hasAudio {
            Text(S.speechNoAudio).foregroundColor(.secondary)
        } else {
            Picker(S.language, selection: $document.settings.captionLocale) {
                ForEach(CaptionTranscriber.languages(), id: \.id) { Text($0.name).tag($0.id) }
            }
            HStack {
                Button(document.settings.captions.isEmpty ? S.generateCaptions : S.regenerateCaptions) {
                    document.generateCaptions()
                }
                .disabled(document.captionProgress != nil)
                if let p = document.captionProgress {
                    ProgressView(value: p).frame(width: 80)
                }
            }
            Text(S.captionsOnDevice).font(.system(size: 10.5)).foregroundColor(.secondary)
        }
        if !document.settings.captions.isEmpty {
            Toggle(S.showCaptions, isOn: $document.settings.showCaptions)
            Picker(S.position, selection: $document.settings.captionPosition) {
                Text(S.bottom).tag(CaptionPosition.bottom)
                Text(S.top).tag(CaptionPosition.top)
            }
            .pickerStyle(.segmented)
            slider(S.textSize, value: $document.settings.captionSize, range: 0.6...1.8)
            Button(S.exportSRT) { document.exportSRT(from: NSApp.keyWindow) }

            VStack(alignment: .leading, spacing: 6) {
                ForEach($document.settings.captions) { $caption in
                    HStack(alignment: .top, spacing: 6) {
                        Button(StudioTimeline.clock(caption.start)) { document.seek(to: caption.start) }
                            .buttonStyle(.plain)
                            .font(.system(size: 10).monospacedDigit())
                            .foregroundColor(.accentColor)
                            .frame(width: 44, alignment: .leading)
                        TextField("", text: $caption.text, axis: .vertical)
                            .textFieldStyle(.plain)
                            .font(.system(size: 11.5))
                    }
                    .padding(6)
                    .background(RoundedRectangle(cornerRadius: 6)
                        .fill(Color.white.opacity(document.selection == caption.id ? 0.12 : 0.05)))
                }
            }
        }
    }

    private func section<Content: View>(_ title: String, symbol: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: symbol)
                .font(.system(size: 12.5, weight: .semibold))
            content()
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.05)))
    }

    private func slider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>) -> some View {
        HStack {
            Text(title).frame(width: 92, alignment: .leading)
            Slider(value: value, in: range)
        }
    }
}
