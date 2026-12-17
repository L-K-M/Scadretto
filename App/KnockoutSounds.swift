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
@MainActor
final class KnockoutSounds {
    static let shared = KnockoutSounds()
    static let enabledKey = "knockoutSoundsEnabled"

    private static let sampleRate = 44_100.0
    /// Matches the viewport's lift ripple, so each note lands with its knockout.
    private static let noteSpacing = 0.035
    private static let maximumNotes = 8
    private static let scale: [Double] = [1, 9.0 / 8, 5.0 / 4, 3.0 / 2, 5.0 / 3, 2, 9.0 / 4, 5.0 / 2]

    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let format = AVAudioFormat(standardFormatWithSampleRate: KnockoutSounds.sampleRate, channels: 1)!
    private var liftBuffers: [Int: AVAudioPCMBuffer] = [:]
    private lazy var punchBuffer = render(seconds: 0.26) { t in Self.thump(t, from: 150, to: 58, decay: 0.07) * 0.9
        + Self.tick(t, frequency: 2_350, decay: 0.028) * 0.22 + Self.noise(t, decay: 0.004) * 0.35 }
    private lazy var rejectedBuffer = render(seconds: 0.2) { t in Self.thump(t, from: 110, to: 70, decay: 0.05) * 0.55 }
    private lazy var seatedBuffer = render(seconds: 0.12) { t in
        Self.tick(t, frequency: 540, decay: 0.022) * 0.5 + Self.tick(t, frequency: 1_180, decay: 0.012) * 0.15 }
    private var isConnected = false

    var isEnabled: Bool {
        get { UserDefaults.standard.object(forKey: Self.enabledKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: Self.enabledKey) }
    }

    /// macOS's "Play user interface sound effects" setting, on unless turned off.
    private var systemAllowsInterfaceSounds: Bool {
        UserDefaults(suiteName: "com.apple.systemsound")?.object(forKey: "com.apple.sound.uiaudio.enabled") as? Bool
            ?? true
    }

    func play(_ event: ViewportKnockoutEvent) {
        guard isEnabled, systemAllowsInterfaceSounds else { return }
        let buffer: AVAudioPCMBuffer
        let volume: Float
        switch event {
        case .lifted(let count):
            buffer = lift(notes: min(max(count, 1), Self.maximumNotes))
            volume = 0.16
        case .punched:
            buffer = punchBuffer
            volume = 0.42
        case .rejected:
            buffer = rejectedBuffer
            volume = 0.3
        case .seated:
            buffer = seatedBuffer
            volume = 0.14
        }
        guard start() else { return }
        player.volume = volume
        player.scheduleBuffer(buffer, at: nil, options: .interrupts)
        if !player.isPlaying { player.play() }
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
