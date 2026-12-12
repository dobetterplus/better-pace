import AVFoundation
import CoreAudio
import CoreMedia
import Speech

/// Streams audio (microphone, or a file for testing) into Apple's on-device SpeechAnalyzer
/// and reports the words heard so far. Nothing leaves the Mac, and it doesn't depend on the
/// system Dictation setting.
@MainActor
final class Listener {
    enum Source { case microphone, file(URL) }

    var onWords: (([String]) -> Void)?
    var onLevel: ((Float) -> Void)?
    var onStatus: ((String) -> Void)?
    var onFileFinished: (() -> Void)?
    /// The speech engine quit on its own while Pace was listening (not a Stop press).
    var onEnded: ((String) -> Void)?
    var contextualStrings: [String] = []

    private let engine = AVAudioEngine()
    private let feeder = Feeder()
    private var analyzer: SpeechAnalyzer?
    private var resultsTask: Task<Void, Never>?
    private var finalized: [String] = []
    private var volatile: [String] = []
    private var resetTime = CMTime.zero
    private var session = 0
    private(set) var running = false

    init() {
        feeder.onLevel = { [weak self] level in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.onLevel?(level) } }
        }
    }

    static func requestMicPermission(_ done: @escaping (String?) -> Void) {
        AVCaptureDevice.requestAccess(for: .audio) { ok in
            DispatchQueue.main.async {
                done(ok ? nil : "Better Pace isn't allowed to use the microphone. Turn it on in System Settings › Privacy & Security › Microphone.")
            }
        }
    }

    func start(_ source: Source) async throws {
        let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: "en-US"))
            ?? Locale(identifier: "en-US")
        let transcriber = SpeechTranscriber(locale: locale, transcriptionOptions: [],
                                            reportingOptions: [.volatileResults, .fastResults],
                                            attributeOptions: [.audioTimeRange])
        if await AssetInventory.status(forModules: [transcriber]) != .installed {
            onStatus?("Downloading Apple's English speech model (one time only)…")
            if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
                try await request.downloadAndInstall()
            }
        }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            throw NSError(domain: "Pace", code: 1, userInfo: [NSLocalizedDescriptionKey: "Speech recognition isn't available on this Mac."])
        }

        let analyzer = SpeechAnalyzer(modules: [transcriber])
        let context = AnalysisContext()
        context.contextualStrings[.general] = contextualStrings
        try? await analyzer.setContext(context)
        try await analyzer.prepareToAnalyze(in: format)

        // Keep only the newest few seconds of audio waiting for the recognizer. If it ever stops
        // reading, old audio is dropped instead of piling up in memory.
        let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream(bufferingPolicy: .bufferingNewest(100))
        feeder.configure(target: format, continuation: continuation)
        finalized = []
        volatile = []
        resetTime = .zero
        session += 1
        let thisSession = session

        resultsTask = Task { [weak self] in
            var reason = "the speech engine stopped"
            do {
                for try await result in transcriber.results {
                    self?.handle(result)
                }
            } catch {
                reason = error.localizedDescription
            }
            // Ended on its own while still on air: say so instead of sitting there "listening".
            guard let self, self.running, self.session == thisSession else { return }
            self.onEnded?(reason)
        }
        try await analyzer.start(inputSequence: stream)
        self.analyzer = analyzer
        running = true

        switch source {
        case .microphone:
            let input = engine.inputNode
            let inputFormat = input.outputFormat(forBus: 0)
            // Mid-unplug or waking from sleep the input can briefly have no format; tapping it then crashes.
            guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0 else {
                stop()
                throw NSError(domain: "Pace", code: 2, userInfo: [NSLocalizedDescriptionKey: "No microphone input right now. Check the mic is plugged in, then press GO."])
            }
            input.removeTap(onBus: 0)
            let feeder = self.feeder
            input.installTap(onBus: 0, bufferSize: 2048, format: inputFormat) { buffer, _ in
                feeder.feed(buffer)
            }
            engine.prepare()
            do { try engine.start() } catch { stop(); throw error }

        case .file(let url):
            let file = try AVAudioFile(forReading: url)
            let fileFormat = file.processingFormat
            let chunk = AVAudioFrameCount(fileFormat.sampleRate / 10)
            let feeder = self.feeder
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let began = Date()
                var sent = 0.0
                while feeder.isActive {
                    guard let buffer = AVAudioPCMBuffer(pcmFormat: fileFormat, frameCapacity: chunk) else { break }
                    do { try file.read(into: buffer) } catch { break }
                    if buffer.frameLength == 0 { break }
                    feeder.feed(buffer)
                    // Real time, so pauses in the recording are real pauses.
                    sent += Double(buffer.frameLength) / fileFormat.sampleRate
                    let wait = sent - Date().timeIntervalSince(began)
                    if wait > 0 { Thread.sleep(forTimeInterval: wait) }
                }
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.onFileFinished?() } }
            }
        }
    }

    func stop() {
        running = false
        session += 1
        if engine.isRunning { engine.stop() }
        engine.inputNode.removeTap(onBus: 0)
        engine.reset()
        feeder.stop()
        resultsTask?.cancel()
        resultsTask = nil
        if let analyzer {
            Task { await analyzer.cancelAndFinishNow() }
        }
        analyzer = nil
    }

    /// Forget what's been heard (after a manual jump) so old words can't drag the prompter.
    func resetTranscript() {
        finalized = []
        volatile = []
        resetTime = feeder.currentTime
    }

    private func handle(_ result: SpeechTranscriber.Result) {
        guard running else { return }
        var words: [String] = []
        if CMTimeCompare(result.range.start, resetTime) >= 0 {
            words = Listener.split(String(result.text.characters))
        } else {
            // This stretch of speech began before a manual jump (Chris kept talking through it).
            // Keep the words said after the jump instead of dropping the whole stretch.
            for run in result.text.runs {
                guard let time = run.audioTimeRange, CMTimeCompare(time.start, resetTime) >= 0 else { continue }
                words += Listener.split(String(result.text[run.range].characters))
            }
        }
        if result.isFinal {
            finalized.append(contentsOf: words)
            if finalized.count > 60 { finalized.removeFirst(finalized.count - 60) }
            volatile = []
        } else {
            volatile = words
        }
        onWords?(finalized + volatile)
    }

    private static func split(_ text: String) -> [String] {
        text.split(whereSeparator: { $0.isWhitespace }).map(String.init)
    }

    /// Name of the Mac's current default input (the mic Pace listens to).
    static func defaultInputName() -> String? {
        var device = AudioObjectID(0)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr,
              device != 0 else { return nil }
        var name: Unmanaged<CFString>?
        size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        address.mSelector = kAudioObjectPropertyName
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &name) == noErr,
              let value = name?.takeRetainedValue() else { return nil }
        return value as String
    }

    /// Calls `change` on the main queue whenever the default input or the set of audio devices changes.
    static func watchInputDevices(_ change: @escaping @Sendable () -> Void) {
        for selector in [kAudioHardwarePropertyDefaultInputDevice, kAudioHardwarePropertyDevices] {
            var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                                     mElement: kAudioObjectPropertyElementMain)
            AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main) { _, _ in change() }
        }
    }
}

/// Audio-thread side: converts incoming audio to the recognizer's format and hands it over.
final class Feeder: @unchecked Sendable {
    private let lock = NSLock()
    private var converter: AVAudioConverter?
    private var target: AVAudioFormat?
    private var continuation: AsyncStream<AnalyzerInput>.Continuation?
    private var frames: Int64 = 0
    private var lastLevel = Date.distantPast
    var onLevel: ((Float) -> Void)?

    // Which of the two physical inputs is the mic (audio thread only).
    private var lockedChannel = 0
    private var channelPower: [Float] = [0, 0]
    private var channelSettled = false
    private var challengerFrames = 0

    var isActive: Bool { lock.withLock { continuation != nil } }

    var currentTime: CMTime {
        lock.withLock { CMTime(value: frames, timescale: CMTimeScale(target?.sampleRate ?? 16000)) }
    }

    func configure(target: AVAudioFormat, continuation: AsyncStream<AnalyzerInput>.Continuation) {
        lock.withLock {
            self.target = target
            self.continuation = continuation
            self.converter = nil
            self.frames = 0
        }
        lockedChannel = 0
        channelPower = [0, 0]
        channelSettled = false
        challengerFrames = 0
    }

    func stop() {
        lock.withLock {
            continuation?.finish()
            continuation = nil
        }
    }

    func feed(_ incoming: AVAudioPCMBuffer) {
        let buffer = monoMicChannel(incoming)
        reportLevel(buffer)
        lock.lock(); defer { lock.unlock() }
        guard let target, let continuation, buffer.frameLength > 0 else { return }

        var output = buffer
        if buffer.format != target {
            if converter == nil || converter!.inputFormat != buffer.format {
                converter = AVAudioConverter(from: buffer.format, to: target)
            }
            guard let converter else { return }
            let capacity = AVAudioFrameCount(Double(buffer.frameLength) * target.sampleRate / buffer.format.sampleRate) + 256
            guard let converted = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return }
            var consumed = false
            var error: NSError?
            converter.convert(to: converted, error: &error) { _, status in
                if consumed { status.pointee = .noDataNow; return nil }
                consumed = true
                status.pointee = .haveData
                return buffer
            }
            guard error == nil, converted.frameLength > 0 else { return }
            output = converted
        }
        let start = CMTime(value: frames, timescale: CMTimeScale(target.sampleRate))
        continuation.yield(AnalyzerInput(buffer: output, bufferStartTime: start))
        frames += Int64(output.frameLength)
    }

    /// Audio interfaces (e.g. the Scarlett 2i2) send several channels, and the extra ones can be a
    /// copy of the computer's own playback. Use only the first two (the physical inputs) as a mono
    /// signal, and stick with the one the mic is on: switch only when the other has been clearly
    /// louder with a voice-level signal for a third of a second, so pauses and breaths don't hop between inputs.
    private func monoMicChannel(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer {
        let channels = Int(buffer.format.channelCount)
        guard channels > 1, let data = buffer.floatChannelData,
              let mono = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: buffer.format.sampleRate,
                                       channels: 1, interleaved: false),
              let out = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: buffer.frameLength) else { return buffer }
        let n = Int(buffer.frameLength)
        for c in 0..<2 {
            var e: Float = 0
            for i in 0..<n { e += data[c][i] * data[c][i] }
            channelPower[c] = channelPower[c] * 0.7 + (e / Float(max(n, 1))) * 0.3
        }
        // Only voice-level sound can win an input; the hum on an unused input during a pause never does.
        let voice: Float = 1e-5   // about -50 dBFS
        let other = 1 - lockedChannel
        let otherWins = channelPower[other] > voice && channelPower[other] > channelPower[lockedChannel] * 4
        if !channelSettled {
            // Until one input has clearly carried a voice, follow whichever is louder.
            if channelPower[other] > voice && channelPower[other] > channelPower[lockedChannel] { lockedChannel = other }
            let (mine, theirs) = (channelPower[lockedChannel], channelPower[1 - lockedChannel])
            if mine > voice && mine > theirs * 4 { channelSettled = true }
        } else if otherWins {
            challengerFrames += n
            if Double(challengerFrames) >= buffer.format.sampleRate * 0.3 { lockedChannel = other; challengerFrames = 0 }
        } else {
            challengerFrames = 0
        }
        out.frameLength = buffer.frameLength
        out.floatChannelData![0].update(from: data[lockedChannel], count: n)
        return out
    }

    private func reportLevel(_ buffer: AVAudioPCMBuffer) {
        guard let data = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return }
        let now = Date()
        guard now.timeIntervalSince(lastLevel) > 0.05 else { return }
        lastLevel = now
        var sum: Float = 0
        for i in 0..<Int(buffer.frameLength) { sum += data[i] * data[i] }
        let rms = sqrt(sum / Float(buffer.frameLength))
        onLevel?(max(0, min(1, (20 * log10(max(rms, 1e-7)) + 55) / 50)))
    }
}
