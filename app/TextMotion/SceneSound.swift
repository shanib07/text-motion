import Foundation

enum SceneSound {
    struct Event: Decodable, Sendable {
        let t: Double
        let name: String
        let sound: String?
    }

    struct Timeline: Decodable, Sendable {
        let duration: Double?
        let events: [Event]
    }

    enum GenerationError: LocalizedError {
        case missingDuration, missingEvents

        var errorDescription: String? {
            switch self {
            case .missingDuration: "The HTML needs a duration of 1–20 seconds in window.TOTAL."
            case .missingEvents: "The HTML needs timed cues in window.EVENTS to generate audio."
            }
        }
    }

    private static let sampleRate = 48_000

    static func write(timeline: Timeline, fallback: [Event]) throws -> URL {
        guard let duration = timeline.duration, (1...20).contains(duration) else { throw GenerationError.missingDuration }
        let events = timeline.events.filter { $0.t >= 0 && $0.t < duration }
        let cues = (events.isEmpty ? fallback.filter { $0.t >= 0 && $0.t < duration } : events)
            .sorted { $0.t < $1.t }
        guard !cues.isEmpty else { throw GenerationError.missingEvents }

        var mix = Mix(frameCount: Int((duration * Double(sampleRate)).rounded()))
        mix.noise(at: 0, length: duration, from: 2_800, to: 3_500, level: 0.009) { progress in
            min(1, progress * 12, (1 - progress) * 12)
        }
        mix.tone(at: 0, length: duration, from: 110, to: 110, level: 0.005, attack: 0.4)

        for (index, cue) in cues.enumerated() {
            let pitch = [1.0, 1.09, 0.94, 1.17][index % 4]
            let level = [1.0, 0.86, 0.93][index % 3]
            switch effect(for: cue, final: index > 0 && index == cues.count - 1) {
            case "whoosh":
                mix.noise(at: cue.t - 0.12, length: 0.34, from: 550, to: 3_400, level: 0.065 * level) { progress in
                    let envelope = min(progress / 0.35, (1 - progress) / 0.65)
                    return envelope * envelope
                }
            case "pop":
                mix.tone(at: cue.t - 0.004, length: 0.18, from: 470 * pitch, to: 190 * pitch, level: 0.23 * level)
            case "hit":
                mix.tone(at: cue.t - 0.004, length: 0.32, from: 115 * pitch, to: 52 * pitch, level: 0.26 * level)
            case "reveal":
                let lead = min(0.55, cue.t)
                if lead > 0 {
                    mix.noise(at: cue.t - lead, length: lead, from: 450, to: 4_000, level: 0.11) { progress in
                        progress * progress * min(1, (1 - progress) * 20)
                    }
                }
                mix.tone(at: cue.t - 0.004, length: 0.48, from: 110, to: 48, level: 0.27)
                mix.tone(at: cue.t - 0.004, length: 0.36, from: 220, to: 165, level: 0.12)
            default:
                mix.tone(at: cue.t - 0.004, length: 0.09, from: 760 * pitch, to: 540 * pitch, level: 0.18 * level)
                mix.noise(at: cue.t - 0.003, length: 0.035, from: 4_000, to: 2_300, level: 0.14 * level) { progress in
                    min(1, progress * 12) * (1 - progress) * (1 - progress)
                }
            }
        }

        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let output = folder.appending(path: "Text Motion SFX.wav")
        try mix.wav().write(to: output, options: .atomic)
        return output
    }

    private static func effect(for event: Event, final: Bool) -> String {
        if let sound = event.sound, ["tick", "pop", "hit", "whoosh", "reveal"].contains(sound) { return sound }
        let tag = event.name.lowercased().split { !$0.isLetter }.first.map(String.init) ?? ""
        switch tag {
        case "spin", "slide", "sweep", "whoosh", "fan", "converge", "camera", "orbit": return "whoosh"
        case "snap", "morph", "pop", "cut", "open": return "pop"
        case "hit", "land", "pulse", "ignite": return "hit"
        case "end", "reveal", "final", "logo": return "reveal"
        default: return final ? "reveal" : "tick"
        }
    }

    private struct Mix {
        var samples: [Float]
        private var seed: UInt32 = 2_049

        init(frameCount: Int) { samples = Array(repeating: 0, count: frameCount) }

        mutating func tone(at start: Double, length: Double, from: Double, to: Double, level: Double, attack: Double = 0.004) {
            let rate = Double(sampleRate)
            let firstFrame = Int((start * rate).rounded())
            let count = min(Int(length * rate), samples.count - firstFrame)
            for offset in max(0, -firstFrame)..<count {
                let time = Double(offset) / rate
                let tail = 1 - time / length
                let envelope = min(1, time / attack) * tail * tail * tail
                let phase = 2 * Double.pi * time * (from + (to - from) * time / (2 * length))
                samples[firstFrame + offset] += Float(sin(phase) * envelope * level)
            }
        }

        mutating func noise(at start: Double, length: Double, from: Double, to: Double, level: Double,
                            envelope: (Double) -> Double) {
            let rate = Double(sampleRate)
            let firstFrame = Int((start * rate).rounded())
            let frames = length * rate
            let count = min(Int(frames), samples.count - firstFrame)
            var low = 0.0
            var high = 0.0
            for offset in max(0, -firstFrame)..<count {
                let progress = Double(offset) / frames
                let center = from + (to - from) * progress
                seed = seed &* 1_664_525 &+ 1_013_904_223
                let white = Double(seed) / Double(UInt32.max) * 2 - 1
                low += (white - low) * center / (center + 14_000)
                high += (white - high) * center / (center + 3_800)
                samples[firstFrame + offset] += Float((high - low) * envelope(progress) * level)
            }
        }

        func wav() -> Data {
            let peak = samples.reduce(Float.zero) { max($0, abs($1)) }
            let gain = min(2, 0.79 / max(peak, 0.001))
            let fadeFrames = sampleRate / 100
            let pcm = samples.enumerated().map { index, sample in
                let endFade = min(1, Float(samples.count - index - 1) / Float(fadeFrames))
                return Int16((sample * gain * endFade * Float(Int16.max)).rounded()).littleEndian
            }
            return pcm.withUnsafeBytes { PCM16Wave.wrap($0, sampleRate: UInt32(sampleRate), channels: 1) }
        }
    }
}

enum PCM16Wave {
    static func wrap(_ samples: UnsafeRawBufferPointer, sampleRate: UInt32, channels: UInt16) -> Data {
        let bytes = UInt32(samples.count)
        let frameBytes = channels * 2
        var data = Data(capacity: 44 + samples.count)
        data.append(contentsOf: "RIFF".utf8)
        data.appendLittleEndian(bytes + 36)
        data.append(contentsOf: "WAVEfmt ".utf8)
        data.appendLittleEndian(UInt32(16)) // PCM format chunk size
        data.appendLittleEndian(UInt16(1))  // PCM format
        data.appendLittleEndian(channels)
        data.appendLittleEndian(sampleRate)
        data.appendLittleEndian(sampleRate * UInt32(frameBytes))
        data.appendLittleEndian(frameBytes)
        data.appendLittleEndian(UInt16(16)) // bits per sample
        data.append(contentsOf: "data".utf8)
        data.appendLittleEndian(bytes)
        data.append(contentsOf: samples)
        return data
    }
}

private extension Data {
    mutating func appendLittleEndian<T: FixedWidthInteger>(_ value: T) {
        var littleEndian = value.littleEndian
        Swift.withUnsafeBytes(of: &littleEndian) { append(contentsOf: $0) }
    }
}
