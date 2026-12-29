import AVFoundation
import CoreAudio
import Observation
import PsstCore

/// How loud the voice is, 0...1. Kept apart from the model so that only the light and the bars change with it.
@MainActor @Observable
final class VoiceMeter { fileprivate(set) var level: Float = 0 }

/// Turns speech into text. The voice service chosen in bb reads the sound while it is still being spoken.
///
/// The microphone is open during a dictation and at no other time. The sound is not kept.
@MainActor @Observable
final class Voice {
    enum Problem: Equatable, Sendable { case microphoneDenied, noMicrophone(String), noService, unread(String) }

    /// Reads an M4A file.
    @ObservationIgnored var read: ((Data) async throws -> String)?
    /// All words of the dictation so far, and when the last of them was said.
    @ObservationIgnored var onWords: ((String, _ said: TimeInterval) -> Void)?
    @ObservationIgnored var onProblem: ((Problem?) -> Void)?
    let meter = VoiceMeter()
    /// All that was said is in the text.
    private(set) var settled = true

    @ObservationIgnored private let microphone = Microphone()
    @ObservationIgnored private var gate = LoudnessGate()
    @ObservationIgnored private var recording: Recording?
    /// Tells the answers for this dictation from those for an earlier one.
    @ObservationIgnored private var dictation = 0
    @ObservationIgnored private var listening = false
    @ObservationIgnored private var lastVoice = 0.0
    /// When the words last changed.
    @ObservationIgnored private var lastNews = 0.0
    /// Up to when the sound has been read.
    @ObservationIgnored private var readUntil = 0.0
    @ObservationIgnored private var saidLast = 0.0
    @ObservationIgnored private var failures = 0
    @ObservationIgnored private var retryAt = 0.0
    /// So many failures in a row are worth a word to the user.
    private static let patience = 3

    nonisolated static var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
    static var microphoneDenied: Bool {
        [.denied, .restricted].contains(AVCaptureDevice.authorizationStatus(for: .audio))
    }

    /// Seconds since a voice was last heard. A noise can sound like one for ever, but it brings no words.
    var quiet: TimeInterval {
        let wordless = readUntil - lastNews
        return max(Self.now - lastVoice, wordless > 3 ? wordless : 0)
    }

    init() {
        microphone.onSound = { [weak self] sound, level in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.hear(sound, level) } }
        }
        microphone.onProblem = { [weak self] problem in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.onProblem?(problem) } }
        }
    }

    func start(_ pace: Recording.Pace) {
        dictation += 1
        recording = Recording(pace)
        settled = true
        failures = 0
        retryAt = 0
        gate = LoudnessGate()
        lastVoice = Self.now
        (lastNews, readUntil) = (lastVoice, lastVoice)
        listening = true
        microphone.start()
    }

    /// Lets go of the microphone. The last words may still be on their way.
    func stop() {
        guard listening else { return }
        listening = false
        meter.level = 0
        microphone.stop()
        recording?.finish()
        readMore()
    }

    /// Whatever the last dictation still has to say comes too late.
    func forget() {
        recording = nil
        settled = true
        stop()
    }

    func retry() {
        failures = 0
        retryAt = 0
        readMore()
    }

    private func hear(_ sound: Data, _ level: Float) {
        guard listening else { return }
        let loudness = gate.feed(level)
        if loudness == .voice { lastVoice = Self.now }
        meter.level = meter.level * 0.45 + gate.share(of: level).squareRoot() * 0.55
        recording?.hear(sound, loudness)
        readMore()
    }

    private func readMore() {
        if Self.now >= retryAt { while let request = recording?.next() { ask(request) } }
        let all = recording?.settled ?? true
        if settled != all { settled = all }
    }

    private func ask(_ request: Recording.Request) {
        let mine = dictation, asked = Self.now, said = request.guess ? asked : lastVoice
        Task {
            var text: String?, reason = ""
            do { text = try await read?(Self.m4a(request.sound)) } catch { reason = error.localizedDescription }
            guard mine == dictation, let before = recording?.text else { return }
            recording?.answer(request, text)
            guard text != nil else { return failed(reason) }
            if failures >= Self.patience { onProblem?(nil) }
            failures = 0
            readMore()
            let words = recording?.text ?? ""
            readUntil = max(readUntil, asked)
            if Self.letters(words) != Self.letters(before) {
                lastNews = max(lastNews, asked)
                // Someone who speaks too softly to be heard as a voice is still speaking when new words come.
                if request.guess { lastVoice = max(lastVoice, asked) }
            }
            saidLast = max(saidLast, said)
            onWords?(words, saidLast)
        }
    }

    /// Read again, the same words may come back with other commas.
    private static func letters(_ text: String) -> String { text.lowercased().filter(\.isLetter) }

    /// AAC is a tenth of the samples, so a slow connection does not hold up the words. Every file is whole: the format
    /// cannot be continued. The encoder writes only to files; this one lives for as long as it is read.
    @concurrent private static func m4a(_ samples: Data) async throws -> Data {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".m4a")
        defer { try? FileManager.default.removeItem(at: url) }
        let format = Microphone.format, frames = AVAudioFrameCount(samples.count / 2)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { throw CocoaError(.fileWriteUnknown) }
        buffer.frameLength = frames
        samples.withUnsafeBytes { buffer.int16ChannelData![0].update(from: $0.bindMemory(to: Int16.self).baseAddress!, count: Int(frames)) }
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: format.sampleRate, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 32_000]
        let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: format.commonFormat, interleaved: true)
        try file.write(from: buffer)
        file.close()
        return try Data(contentsOf: url)
    }

    /// The sound is kept and read again, ever more patiently. Without the microphone this ends at some point.
    private func failed(_ reason: String) {
        failures += 1
        if failures >= Self.patience { onProblem?(.unread(reason)) }
        guard listening || failures < Self.patience else { return }
        let wait = min(0.4 * pow(2, Double(failures - 1)), 3), mine = dictation
        retryAt = Self.now + wait
        Task {
            try? await Task.sleep(for: .seconds(wait))
            if mine == dictation { readMore() }
        }
    }
}

/// The microphone, on a queue of its own: starting or stopping the engine can take a tenth of a second, and the
/// window must not wait for it.
private final class Microphone: @unchecked Sendable {
    var onSound: @Sendable (Data, _ level: Float) -> Void = { _, _ in }
    var onProblem: @Sendable (Voice.Problem?) -> Void = { _ in }

    static let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: Double(Recording.rate), channels: 1, interleaved: true)!
    private let queue = DispatchQueue(label: "app.psst.microphone", qos: .userInitiated)
    // Everything below belongs to the queue.
    private let engine = AVAudioEngine()
    private var wanted = false, running = false
    private var changes = 0
    private var observer: NSObjectProtocol?

    init() {
        // Headphones came or went.
        observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) {
            [weak self] _ in self?.restartSoon()
        }
    }

    func start() {
        queue.async { [self] in wanted = true }
        Task { [self] in
            let allowed = await AVCaptureDevice.requestAccess(for: .audio)
            queue.async { [self] in if allowed { open() } else { onProblem(.microphoneDenied) } }
        }
    }
    func stop() { queue.async { [self] in wanted = false; close() } }

    private func restartSoon() {
        queue.async { [self] in
            changes += 1
            let mine = changes
            queue.asyncAfter(deadline: .now() + 0.3) { [self] in if mine == changes { close(); open() } }
        }
    }

    private func open() {
        guard wanted, !running else { return }
        do {
            try installTap()
            running = true
            onProblem(nil)
        } catch { onProblem(.noMicrophone(error.localizedDescription)) }
    }

    private func close() {
        guard running else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        running = false
    }

    private func installTap() throws {
        let input = engine.inputNode
        // Opening a Bluetooth microphone drops the headphones to call quality, so use the Mac's own one.
        if let builtIn = AudioDevice.builtInInsteadOfBluetooth(), let unit = input.audioUnit {
            var device = builtIn
            AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                                 &device, UInt32(MemoryLayout<AudioDeviceID>.size))
        }
        let source = input.outputFormat(forBus: 0)
        guard source.sampleRate > 0, source.channelCount > 0, let converter = AVAudioConverter(from: source, to: Self.format) else {
            throw BBError(message: "No microphone found")
        }
        let tell = onSound
        input.installTap(onBus: 0, bufferSize: AVAudioFrameCount(source.sampleRate / 20), format: source) { @Sendable buffer, _ in
            let level = Self.loudness(of: buffer)
            guard let sound = Self.convert(buffer, with: converter, to: Self.format), let samples = sound.int16ChannelData?[0] else { return }
            tell(Data(bytes: samples, count: Int(sound.frameLength) * 2), level)
        }
        engine.prepare()
        do { try engine.start() } catch {
            input.removeTap(onBus: 0)
            throw error
        }
    }

    private static func loudness(of buffer: AVAudioPCMBuffer) -> Float {
        guard let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return 0 }
        var sum: Float = 0
        for index in 0..<Int(buffer.frameLength) { sum += samples[index] * samples[index] }
        return (sum / Float(buffer.frameLength)).squareRoot()
    }

    private static func convert(_ buffer: AVAudioPCMBuffer, with converter: AVAudioConverter, to format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * format.sampleRate / buffer.format.sampleRate) + 32
        guard let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return nil }
        var supplied = false
        var failure: NSError?
        converter.convert(to: output, error: &failure) { _, status in
            status.pointee = supplied ? .noDataNow : .haveData
            defer { supplied = true }
            return supplied ? nil : buffer
        }
        return failure == nil && output.frameLength > 0 ? output : nil
    }
}

private enum AudioDevice {
    static func builtInInsteadOfBluetooth() -> AudioDeviceID? {
        guard let current: AudioDeviceID = read(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultInputDevice),
              let transport: UInt32 = read(current, kAudioDevicePropertyTransportType),
              transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE else { return nil }
        return devices().first { device in
            read(device, kAudioDevicePropertyTransportType) == kAudioDeviceTransportTypeBuiltIn && hasInput(device)
        }
    }

    private static func address(_ selector: AudioObjectPropertySelector,
                                _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }
    private static func read(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> UInt32? {
        var address = address(selector), value: UInt32 = 0, size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr ? value : nil
    }
    private static func hasInput(_ device: AudioDeviceID) -> Bool {
        var address = address(kAudioDevicePropertyStreams, kAudioObjectPropertyScopeInput), size: UInt32 = 0
        return AudioObjectGetPropertyDataSize(device, &address, 0, nil, &size) == noErr && size > 0
    }
    private static func devices() -> [AudioDeviceID] {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var address = address(kAudioHardwarePropertyDevices), size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr else { return [] }
        var devices = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        return AudioObjectGetPropertyData(system, &address, 0, nil, &size, &devices) == noErr ? devices : []
    }
}
