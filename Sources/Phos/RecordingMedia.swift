import AppKit
@preconcurrency import AVFoundation

// MARK: - Devices

enum MediaDevices {
    static func microphones() -> [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone, .external],
                                         mediaType: .audio, position: .unspecified).devices
    }

    static func cameras() -> [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera],
                                         mediaType: .video, position: .unspecified).devices
    }

    /// Asks for access when needed; true when granted.
    static func requestAccess(for type: AVMediaType) async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: type) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: type)
        default: return false
        }
    }
}

// MARK: - Microphone

/// Captures a microphone and hands its buffers to the stream writer.
final class MicrophoneRecorder: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let session = AVCaptureSession()
    private let writer: StreamWriter

    init?(deviceID: String, writer: StreamWriter) {
        self.writer = writer
        super.init()
        guard let device = AVCaptureDevice(uniqueID: deviceID) ?? AVCaptureDevice.default(for: .audio),
              let input = try? AVCaptureDeviceInput(device: device) else { return nil }
        let output = AVCaptureAudioDataOutput()
        output.setSampleBufferDelegate(self, queue: writer.sampleQueue)
        session.beginConfiguration()
        guard session.canAddInput(input), session.canAddOutput(output) else {
            session.commitConfiguration()
            return nil
        }
        session.addInput(input)
        session.addOutput(output)
        session.commitConfiguration()
    }

    /// Blocking (a few hundred milliseconds): call off the main thread.
    func start() { session.startRunning() }
    func stop() { session.stopRunning() }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        writer.appendMicrophone(sampleBuffer)
    }
}

// MARK: - Mixdown

/// Mixes every audio track of a recording into one (video copied as is, not re-encoded).
enum AudioMixdown {
    static func mixTracks(of url: URL) async throws {
        let asset = AVURLAsset(url: url)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        guard let video = videoTracks.first, audioTracks.count > 1 else { return }

        let output = url.deletingLastPathComponent().appendingPathComponent("mix-\(UUID().uuidString).mp4")
        let reader = try AVAssetReader(asset: asset)
        let videoOut = AVAssetReaderTrackOutput(track: video, outputSettings: nil)
        var layout = AudioChannelLayout()
        layout.mChannelLayoutTag = kAudioChannelLayoutTag_Stereo
        let audioOut = AVAssetReaderAudioMixOutput(audioTracks: audioTracks, audioSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: 48_000,
            AVNumberOfChannelsKey: 2,
            AVChannelLayoutKey: Data(bytes: &layout, count: MemoryLayout<AudioChannelLayout>.size),
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ])
        guard reader.canAdd(videoOut), reader.canAdd(audioOut) else { throw CaptureError.writerSetup }
        reader.add(videoOut)
        reader.add(audioOut)

        let writer = try AVAssetWriter(outputURL: output, fileType: .mp4)
        let hint = try await video.load(.formatDescriptions).first
        let videoIn = AVAssetWriterInput(mediaType: .video, outputSettings: nil, sourceFormatHint: hint)
        videoIn.transform = try await video.load(.preferredTransform)
        let audioIn = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 48_000,
            AVNumberOfChannelsKey: 2,
            AVEncoderBitRateKey: 192_000,
        ])
        guard writer.canAdd(videoIn), writer.canAdd(audioIn) else { throw CaptureError.writerSetup }
        writer.add(videoIn)
        writer.add(audioIn)

        guard reader.startReading(), writer.startWriting() else {
            throw writer.error ?? reader.error ?? CaptureError.writerSetup
        }
        writer.startSession(atSourceTime: .zero)
        async let v: Void = pump(videoOut, into: videoIn, label: "video")
        async let a: Void = pump(audioOut, into: audioIn, label: "audio")
        _ = await (v, a)
        await writer.finishWriting()
        guard writer.status == .completed, reader.status == .completed else {
            try? FileManager.default.removeItem(at: output)
            throw writer.error ?? reader.error ?? CaptureError.writerSetup
        }
        _ = try FileManager.default.replaceItemAt(url, withItemAt: output)
    }

    private static func pump(_ output: AVAssetReaderOutput, into input: AVAssetWriterInput, label: String) async {
        let queue = DispatchQueue(label: "com.lightmaster.declic.mixdown.\(label)")
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            input.requestMediaDataWhenReady(on: queue) {
                while input.isReadyForMoreMediaData {
                    if let buffer = output.copyNextSampleBuffer() {
                        if !input.append(buffer) {
                            input.markAsFinished()
                            cont.resume()
                            return
                        }
                    } else {
                        input.markAsFinished()
                        cont.resume()
                        return
                    }
                }
            }
        }
    }
}

// MARK: - Camera bubble

/// Round camera preview, movable, visible on screen and therefore in the recording.
@MainActor
final class CameraBubble {
    static let shared = CameraBubble()

    private var panel: NSPanel?
    private var session: AVCaptureSession?
    private var deviceID = ""
    /// The user moved the bubble: it is no longer placed automatically.
    private var movedByUser = false

    var isVisible: Bool { panel != nil }
    var windowIDs: Set<CGWindowID> { panel.map { [CGWindowID($0.windowNumber)] } ?? [] }

    /// Shows (or updates) the bubble for the camera chosen in the recording options.
    func update(on screen: NSScreen) {
        let id = Prefs.shared.recCamera
        guard !id.isEmpty else { hide(); return }
        Task {
            guard await MediaDevices.requestAccess(for: .video) else { return }
            self.show(deviceID: id, on: screen)
        }
    }

    private func show(deviceID id: String, on screen: NSScreen) {
        let size = Prefs.shared.recCameraSize
        if let panel, id == deviceID {
            // Same camera: only the size may have changed.
            let f = panel.frame
            panel.setFrame(CGRect(x: f.maxX - size, y: f.minY, width: size, height: size), display: true)
            return
        }
        hide()
        guard let device = AVCaptureDevice(uniqueID: id) ?? AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device) else { return }
        let session = AVCaptureSession()
        session.sessionPreset = .high
        guard session.canAddInput(input) else { return }
        session.addInput(input)

        let view = CameraBubbleView(frame: CGRect(x: 0, y: 0, width: size, height: size), session: session)
        let panel = NSPanel(contentRect: view.frame, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.contentView = view
        view.onMoved = { [weak self] in self?.movedByUser = true }
        let vf = screen.visibleFrame
        panel.setFrameOrigin(CGPoint(x: vf.maxX - size - 32, y: vf.minY + 32))
        panel.orderFrontRegardless()

        self.panel = panel
        self.session = session
        self.deviceID = id
        movedByUser = false
        let running = session
        DispatchQueue.global(qos: .userInitiated).async { running.startRunning() }
    }

    /// Before recording an area: the bubble goes into its bottom-right corner,
    /// unless the user placed it inside the area already.
    func place(inside rect: CGRect) {
        guard let panel else { return }
        if movedByUser, rect.contains(panel.frame) { return }
        let size = panel.frame.size
        let inset: CGFloat = min(32, rect.width * 0.04)
        let origin = CGPoint(x: rect.maxX - size.width - inset, y: rect.minY + inset)
        panel.setFrameOrigin(origin)
    }

    func hide() {
        panel?.orderOut(nil)
        panel = nil
        if let session {
            DispatchQueue.global(qos: .userInitiated).async { session.stopRunning() }
        }
        session = nil
        deviceID = ""
    }
}

/// Circular preview with a soft shadow and a thin border; dragging moves the window.
final class CameraBubbleView: NSView {
    var onMoved: (() -> Void)?
    private var dragStart: CGPoint?
    private var windowStart: CGPoint?

    init(frame: CGRect, session: AVCaptureSession) {
        super.init(frame: frame)
        wantsLayer = true
        let inset: CGFloat = 6
        let circle = bounds.insetBy(dx: inset, dy: inset)

        let shadow = CALayer()
        shadow.frame = circle
        shadow.cornerRadius = circle.width / 2
        shadow.backgroundColor = NSColor.black.cgColor
        shadow.shadowColor = NSColor.black.cgColor
        shadow.shadowOpacity = 0.35
        shadow.shadowRadius = 5
        shadow.shadowOffset = CGSize(width: 0, height: -2)
        shadow.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        layer?.addSublayer(shadow)

        let preview = AVCaptureVideoPreviewLayer(session: session)
        preview.videoGravity = .resizeAspectFill
        preview.frame = circle
        preview.cornerRadius = circle.width / 2
        preview.masksToBounds = true
        preview.borderColor = NSColor.white.withAlphaComponent(0.9).cgColor
        preview.borderWidth = 3
        preview.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        if let connection = preview.connection, connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = true
        }
        layer?.addSublayer(preview)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not implemented") }

    override func layout() {
        super.layout()
        let circle = bounds.insetBy(dx: 6, dy: 6)
        for sub in layer?.sublayers ?? [] {
            sub.frame = circle
            sub.cornerRadius = circle.width / 2
        }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }

    override func mouseDown(with event: NSEvent) {
        dragStart = NSEvent.mouseLocation
        windowStart = window?.frame.origin
        NSCursor.closedHand.set()
    }

    override func mouseDragged(with event: NSEvent) {
        guard let dragStart, let windowStart, let window else { return }
        let m = NSEvent.mouseLocation
        window.setFrameOrigin(CGPoint(x: windowStart.x + m.x - dragStart.x, y: windowStart.y + m.y - dragStart.y))
        onMoved?()
    }

    override func mouseUp(with event: NSEvent) {
        dragStart = nil
        windowStart = nil
        NSCursor.openHand.set()
    }
}
