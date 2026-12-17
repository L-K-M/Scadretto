import AVFoundation
import ScadrettoViewport

/// Short synthesized sounds for knockouts. Nothing is loaded from disk: each sound is a few
/// milliseconds of sine, noise and decay rendered once into a buffer.
///
/// - Lift: one soft note per knockout on a rising pentatonic scale, spaced like the visual
///   ripple, so a four-hole loop is heard as four ascending notes in iteration order.
/// - Punch: a low thump with a short bright tick, for the moment the proven result arrives.
/// - Rejected: the thump alone, duller, when the edit produced no result.
/// - Seated: one quiet tock when dismissed knockouts land back in their holes.
///
/// Sounds play only when the View menu's Knockout Sounds is on and macOS plays user interface
/// sound effects.
///
/// Every engine call runs on `queue`, never on the main thread. The first sound starts CoreAudio,
/// which takes a moment and can wait on other system services: on one Mac it blocked for eleven
/// seconds, and on the main thread that froze the first lift. The engine, player, buffers and
/// counters are touched only on `queue`, which is why the class can be `@unchecked Sendable`.
final class KnockoutSounds: @unchecked Sendable {
    static let shared = KnockoutSounds()
    static let enabledKey = "knockoutSoundsEnabled"

    private static let sampleRate = 44_100.0
    /// Matches the viewport's lift ripple, so each note lands with its knockout.
    private static let noteSpacing = 0.035
    private static let maximumNotes = 8
    private static let scale: [Double] = [1, 9.0 / 8, 5.0 / 4, 3.0 / 2, 5.0 / 3, 2, 9.0 / 4, 5.0 / 2]
    /// A sound still waiting for the queue after this long is dropped: late is worse than silent.
    private static let staleAfter = DispatchTimeInterval.milliseconds(250)

    private let queue = DispatchQueue(label: "ch.lkmc.Scadretto.knockoutSounds", qos: .userInitiated)
    // Created on `queue` at the first sound, because creating its output starts CoreAudio.
    private lazy var engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let format = AVAudioFormat(standardFormatWithSampleRate: KnockoutSounds.sampleRate, channels: 1)!
    private var liftBuffers: [Int: AVAudioPCMBuffer] = [:]
    // The thump and the contact click peak together at the onset, so the sum is scaled to stay
    // below full scale, and the punch's volume makes up for it.
    private lazy var punchBuffer = render(seconds: 0.26) { t in (Self.thump(t, from: 150, to: 58, decay: 0.07) * 0.9
        + Self.tick(t, frequency: 2_350, decay: 0.028) * 0.22 + Self.noise(t, decay: 0.004) * 0.35) * 0.85 }
    private lazy var rejectedBuffer = render(seconds: 0.2) { t in Self.thump(t, from: 110, to: 70, decay: 0.05) * 0.55 }
    private lazy var seatedBuffer = render(seconds: 0.12) { t in
        Self.tick(t, frequency: 540, decay: 0.022) * 0.5 + Self.tick(t, frequency: 1_180, decay: 0.012) * 0.15 }
    private var isConnected = false
    /// Counts scheduled sounds, so only the last one to finish pauses the engine.
    private var scheduled = 0

    var isEnabled: Bool {
        get { UserDefaults.standard.object(forKey: Self.enabledKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: Self.enabledKey) }
    }

    /// macOS's "Play user interface sound effects" setting, on unless turned off.
    private var systemAllowsInterfaceSounds: Bool {
        UserDefaults(suiteName: "com.apple.systemsound")?.object(forKey: "com.apple.sound.uiaudio.enabled") as? Bool
            ?? true
    }

    /// Queues the sound for an event and returns at once.
    func play(_ event: ViewportKnockoutEvent) {
        guard isEnabled, systemAllowsInterfaceSounds else { return }
        let deadline = DispatchTime.now() + Self.staleAfter
        queue.async { [self] in schedule(event, before: deadline) }
    }

    private func schedule(_ event: ViewportKnockoutEvent, before deadline: DispatchTime) {
        dispatchPrecondition(condition: .onQueue(queue))
        guard DispatchTime.now() <= deadline else { return }
        let buffer: AVAudioPCMBuffer
        let volume: Float
        switch event {
        case .lifted(let count):
            buffer = lift(notes: min(max(count, 1), Self.maximumNotes))
            volume = 0.16
        case .punched:
            buffer = punchBuffer
            volume = 0.49
        case .rejected:
            buffer = rejectedBuffer
            volume = 0.3
        case .seated:
            buffer = seatedBuffer
            volume = 0.14
        }
        guard start() else { return }
        // Starting the engine can itself take long enough to make the sound late.
        guard DispatchTime.now() <= deadline else {
            if !player.isPlaying { engine.pause() }
            return
        }
        scheduled &+= 1
        let sound = scheduled
        player.volume = volume
        // The shared instance lives as long as the app, so the callback can hold it.
        player.scheduleBuffer(buffer, at: nil, options: .interrupts, completionCallbackType: .dataPlayedBack) {
            [self] _ in queue.async { self.pause(after: sound) }
        }
        if !player.isPlaying { player.play() }
    }

    /// A running engine keeps the output device rendering silence, so it pauses once the latest
    /// sound has played. A sound interrupted by a newer one finishes early and leaves it running.
    private func pause(after sound: Int) {
        dispatchPrecondition(condition: .onQueue(queue))
        guard sound == scheduled, engine.isRunning else { return }
        player.stop()
        engine.pause()
    }

    private func start() -> Bool {
        if !isConnected {
            engine.attach(player)
            engine.connect(player, to: engine.mainMixerNode, format: format)
            isConnected = true
        }
        guard !engine.isRunning else { return true }
        do {
            try engine.start()
            return true
        } catch {
            return false
        }
    }

    private func lift(notes: Int) -> AVAudioPCMBuffer {
        if let cached = liftBuffers[notes] { return cached }
        let buffer = render(seconds: Self.noteSpacing * Double(notes) + 0.16) { t in
            var sample = 0.0
            for note in 0..<notes {
                let local = t - Double(note) * Self.noteSpacing
                guard local >= 0 else { break }
                let frequency = 740 * Self.scale[note % Self.scale.count]
                sample += Self.tick(local, frequency: frequency, decay: 0.045)
                    + Self.tick(local, frequency: frequency * 2, decay: 0.02) * 0.18
            }
            return sample * 0.5
        }
        liftBuffers[notes] = buffer
        return buffer
    }

    private func render(seconds: Double, _ signal: (Double) -> Double) -> AVAudioPCMBuffer {
        let frames = AVAudioFrameCount(seconds * Self.sampleRate)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
        buffer.frameLength = frames
        let samples = buffer.floatChannelData![0]
        let fadeOut = Int(0.01 * Self.sampleRate)
        for index in 0..<Int(frames) {
            let t = Double(index) / Self.sampleRate
            // A short tail fade keeps the buffer end free of clicks.
            let tail = min(1, Double(Int(frames) - index) / Double(fadeOut))
            samples[index] = Float(max(-1, min(1, signal(t) * tail)))
        }
        return buffer
    }

    /// A sine with a 2 ms attack and exponential decay.
    private static func tick(_ t: Double, frequency: Double, decay: Double) -> Double {
        guard t >= 0 else { return 0 }
        return sin(2 * .pi * frequency * t) * min(1, t / 0.002) * exp(-t / decay)
    }

    /// A falling sine: the body of a punch.
    private static func thump(_ t: Double, from start: Double, to end: Double, decay: Double) -> Double {
        guard t >= 0 else { return 0 }
        let sweep = 0.06
        // Phase of an exponential frequency glide from start toward end.
        let k = log(end / start) / sweep
        let phase = t < sweep ? start * (exp(k * t) - 1) / k
            : start * (exp(k * sweep) - 1) / k + end * (t - sweep)
        return sin(2 * .pi * phase) * min(1, t / 0.003) * exp(-t / decay)
    }

    /// Deterministic noise with a fast decay: the contact click.
    private static func noise(_ t: Double, decay: Double) -> Double {
        let index = UInt64(t * sampleRate)
        var x = index &* 0x9E37_79B9_7F4A_7C15
        x ^= x >> 29
        x = x &* 0xBF58_476D_1CE4_E5B9
        x ^= x >> 32
        let value = Double(x & 0xFFFF) / 32_768 - 1
        return value * exp(-t / decay)
    }
}
