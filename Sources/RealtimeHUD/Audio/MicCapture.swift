import AVFoundation
import CoreAudio

/// Mic input through AVAudioEngine. macOS stops the engine whenever the input device changes
/// (headset, USB mic or a monitor with a mic plugged in or out), so the engine is rebuilt on every
/// configuration change and capture continues on the new default device. A running engine keeps using the
/// device it started on, so changes to the system default input (System Settings > Sound) are followed too.
final class MicCapture {
    private var engine = AVAudioEngine()
    private let resampler = Resampler()
    private var onBuffer: ((AVAudioPCMBuffer) -> Void)?
    private var echoCancellation = false
    private var observer: NSObjectProtocol?
    private var running = false
    private var defaultInputListener: AudioObjectPropertyListenerBlock?
    private var deviceCheck: Timer?
    private var currentInput = AudioDeviceID(0)
    var onRestart: ((String) -> Void)?

    func start(echoCancellation: Bool, onBuffer: @escaping (AVAudioPCMBuffer) -> Void) throws {
        self.onBuffer = onBuffer
        self.echoCancellation = echoCancellation
        running = true
        try startEngine()
        followDefaultInput()
    }

    func stop() {
        running = false
        stopFollowingDefaultInput()
        removeObserver()
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
    }

    private func startEngine() throws {
        let input = engine.inputNode
        if echoCancellation {
            try input.setVoiceProcessingEnabled(true)
            input.voiceProcessingOtherAudioDuckingConfiguration = .init(enableAdvancedDucking: false, duckingLevel: .min)
        }
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw MicError.noInputDevice }
        input.installTap(onBus: 0, bufferSize: 4096, format: format) { [resampler, weak self] buffer, _ in
            guard let converted = resampler.convert(buffer) else { return }
            self?.onBuffer?(converted)
        }
        engine.prepare()
        try engine.start()
        observeConfigurationChanges()
    }

    private func observeConfigurationChanges() {
        removeObserver()
        observer = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { [weak self] _ in self?.restart(attempt: 1) }
    }

    private static var defaultInputAddress = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDefaultInputDevice,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
    )

    /// The listener covers most changes; the 2 s check is a fallback for changes the listener misses.
    private func followDefaultInput() {
        currentInput = Self.defaultInputDevice()
        let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            self?.restartIfDefaultInputChanged(source: "listener")
        }
        defaultInputListener = listener
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &Self.defaultInputAddress, .main, listener)
        deviceCheck = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            self?.restartIfDefaultInputChanged(source: "check")
        }
    }

    private func restartIfDefaultInputChanged(source: String) {
        let device = Self.defaultInputDevice()
        guard device != currentInput else { return }
        DebugLog.write("default input changed (\(source)): \(currentInput) -> \(device)")
        currentInput = device
        restart(attempt: 1)
    }

    private static func defaultInputDevice() -> AudioDeviceID {
        var device = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &defaultInputAddress, 0, nil, &size, &device)
        return device
    }

    private func stopFollowingDefaultInput() {
        deviceCheck?.invalidate()
        deviceCheck = nil
        guard let listener = defaultInputListener else { return }
        AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &Self.defaultInputAddress, .main, listener)
        defaultInputListener = nil
    }

    private func removeObserver() {
        guard let observer else { return }
        NotificationCenter.default.removeObserver(observer)
        self.observer = nil
    }

    /// A fresh engine picks up the new default input. Retries for a few seconds because the new device
    /// is sometimes not ready the instant the change is announced.
    private func restart(attempt: Int) {
        guard running else { return }
        removeObserver()
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        engine = AVAudioEngine()
        do {
            try startEngine()
            let name = AVCaptureDevice.default(for: .audio)?.localizedName ?? "default input"
            DebugLog.write("mic restarted on \(name) (attempt \(attempt))")
            onRestart?("Mic switched to \(name)")
        } catch {
            DebugLog.write("mic restart attempt \(attempt) failed: \(error.localizedDescription)")
            guard attempt < 10 else {
                onRestart?("Mic lost: \(error.localizedDescription)")
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.restart(attempt: attempt + 1) }
        }
    }

    static func requestPermission() async -> Bool {
        await AVCaptureDevice.requestAccess(for: .audio)
    }

    enum MicError: LocalizedError {
        case noInputDevice
        var errorDescription: String? { "No microphone input available" }
    }
}
