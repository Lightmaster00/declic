import AVFoundation
import Speech

/// Automatic captions: on-device speech recognition (Speech framework), nothing leaves the Mac.
enum CaptionTranscriber {
    enum Failure: LocalizedError {
        case notAuthorized, unsupportedLanguage, noAudio

        var errorDescription: String? {
            switch self {
            case .notAuthorized: return S.speechNotAuthorized
            case .unsupportedLanguage: return S.speechUnsupported
            case .noAudio: return S.speechNoAudio
            }
        }
    }

    /// Languages that can be recognized on this Mac (identifier, display name).
    static func languages() -> [(id: String, name: String)] {
        let current = Locale.current
        return SFSpeechRecognizer.supportedLocales()
            .map { ($0.identifier, current.localizedString(forIdentifier: $0.identifier) ?? $0.identifier) }
            .sorted { $0.1.localizedCaseInsensitiveCompare($1.1) == .orderedAscending }
    }

    /// Default language: the system's, when supported.
    static var defaultLanguage: String {
        let supported = Set(SFSpeechRecognizer.supportedLocales().map(\.identifier))
        for id in Locale.preferredLanguages.map({ $0.replacingOccurrences(of: "-", with: "_") }) where supported.contains(id) {
            return id
        }
        let lang = Locale.current.language.languageCode?.identifier ?? "en"
        return supported.first(where: { $0.hasPrefix(lang + "_") }) ?? "en_US"
    }

    static func authorize() async -> Bool {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: return true
        case .notDetermined:
            return await withCheckedContinuation { cont in
                SFSpeechRecognizer.requestAuthorization { cont.resume(returning: $0 == .authorized) }
            }
        default: return false
        }
    }

    /// Captions for the sound of `url`, in seconds of that file.
    static func transcribe(url: URL, language: String,
                           progress: @escaping @MainActor (Double) -> Void) async throws -> [CaptionSegment] {
        guard await authorize() else { throw Failure.notAuthorized }
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: language)),
              recognizer.supportsOnDeviceRecognition else { throw Failure.unsupportedLanguage }

        let samples = try await readMono16k(url: url)
        guard !samples.isEmpty else { throw Failure.noAudio }
        let rate = 16_000.0
        let chunk = Int(rate * 50)
        var words: [(text: String, start: Double, end: Double)] = []
        var offset = 0
        while offset < samples.count {
            let end = min(samples.count, offset + chunk)
            let start = Double(offset) / rate
            let piece = try await recognize(Array(samples[offset..<end]), rate: rate, recognizer: recognizer)
            words += piece.map { ($0.text, $0.start + start, $0.end + start) }
            offset = end
            await progress(Double(offset) / Double(samples.count))
        }
        return CaptionBuilder.lines(words: words)
    }

    /// Sound as 16 kHz mono floats.
    private static func readMono16k(url: URL) async throws -> [Float] {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else { throw Failure.noAudio }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: 16_000,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ])
        guard reader.canAdd(output) else { throw Failure.noAudio }
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? Failure.noAudio }
        var samples: [Float] = []
        while let buffer = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            let length = CMBlockBufferGetDataLength(block)
            let count = length / MemoryLayout<Float>.size
            var chunk = [Float](repeating: 0, count: count)
            chunk.withUnsafeMutableBytes { raw in
                _ = CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: raw.baseAddress!)
            }
            samples += chunk
        }
        if reader.status == .failed { throw reader.error ?? Failure.noAudio }
        return samples
    }

    private static func recognize(_ samples: [Float], rate: Double,
                                  recognizer: SFSpeechRecognizer) async throws -> [(text: String, start: Double, end: Double)] {
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)) else { return [] }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { src in
            buffer.floatChannelData?[0].update(from: src.baseAddress!, count: samples.count)
        }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = false
        request.addsPunctuation = true
        request.append(buffer)
        request.endAudio()

        return try await withCheckedThrowingContinuation { cont in
            let state = ResumeOnce()
            _ = recognizer.recognitionTask(with: request) { result, error in
                if let result, result.isFinal {
                    let words = result.bestTranscription.segments.map {
                        (text: $0.substring, start: $0.timestamp, end: $0.timestamp + $0.duration)
                    }
                    if state.claim() { cont.resume(returning: words) }
                } else if let error {
                    // "No speech detected" is not a failure: this piece is silent.
                    let ns = error as NSError
                    if state.claim() {
                        if ns.domain == "kAFAssistantErrorDomain" && (ns.code == 1110 || ns.code == 1101) {
                            cont.resume(returning: [])
                        } else {
                            cont.resume(throwing: error)
                        }
                    }
                }
            }
        }
    }
}

/// Guards a continuation against a second resume.
private final class ResumeOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false

    func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if done { return false }
        done = true
        return true
    }
}
