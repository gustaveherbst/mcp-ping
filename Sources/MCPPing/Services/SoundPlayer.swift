import AppKit
import AudioToolbox
import AVFoundation

@MainActor
public final class SoundPlayer {
    public static let shared = SoundPlayer()

    private var audioPlayer: AVAudioPlayer?
    private let synthesizedWAVData: Data?

    private init() {
        self.synthesizedWAVData = Self.makeTwoToneChimeWAV()
    }

    public func playAlertChime() {
        // Prefer our pleasant custom crystalline two-tone chime so it always plays reliably
        // regardless of macOS alert sound volume / missing system sound names.
        if let wavData = synthesizedWAVData,
           let player = try? AVAudioPlayer(data: wavData) {
            player.volume = 0.75
            player.prepareToPlay()
            player.play()
            self.audioPlayer = player
            return
        }

        // Fallback to classic macOS system glass sound
        if let glass = NSSound(named: NSSound.Name("Glass")) {
            glass.stop()
            glass.play()
        } else {
            NSSound.beep()
        }
    }

    /// Synthesizes a clean, warm modern two-note harmonic chime (A5 -> E6) in 16-bit 44.1kHz mono PCM WAV.
    private static func makeTwoToneChimeWAV() -> Data? {
        let sampleRate: Double = 44_100
        let duration: Double = 0.52
        let totalSamples = Int(sampleRate * duration)

        var pcm = [Int16](repeating: 0, count: totalSamples)
        let note1Freq = 880.0       // A5
        let note2Freq = 1318.51     // E6
        let note2Start = 0.11       // seconds

        for i in 0..<totalSamples {
            let t = Double(i) / sampleRate
            var sample = 0.0

            // Note 1 with warm fundamental + soft octave harmonic
            let env1 = min(t / 0.008, 1.0) * exp(-t * 8.5)
            sample += env1 * (0.62 * sin(2.0 * .pi * note1Freq * t) + 0.18 * sin(2.0 * .pi * note1Freq * 2.0 * t))

            // Note 2 entering slightly after for an uplifting "ping" interval
            if t >= note2Start {
                let t2 = t - note2Start
                let env2 = min(t2 / 0.008, 1.0) * exp(-t2 * 7.2)
                sample += env2 * (0.68 * sin(2.0 * .pi * note2Freq * t2) + 0.16 * sin(2.0 * .pi * note2Freq * 2.0 * t2))
            }

            let clamped = max(-1.0, min(1.0, sample * 0.65))
            pcm[i] = Int16(clamped * Double(Int16.max))
        }

        let dataSize = UInt32(totalSamples * MemoryLayout<Int16>.size)
        let fileSize = 36 + dataSize

        var wav = Data()
        wav.reserveCapacity(Int(44 + dataSize))
        wav.append(contentsOf: "RIFF".utf8)
        wav.appendLittleEndian(fileSize)
        wav.append(contentsOf: "WAVE".utf8)
        wav.append(contentsOf: "fmt ".utf8)
        wav.appendLittleEndian(UInt32(16))           // PCM chunk size
        wav.appendLittleEndian(UInt16(1))            // AudioFormat = 1 (PCM)
        wav.appendLittleEndian(UInt16(1))            // NumChannels = 1
        wav.appendLittleEndian(UInt32(44_100))       // SampleRate
        wav.appendLittleEndian(UInt32(44_100 * 2))   // ByteRate
        wav.appendLittleEndian(UInt16(2))            // BlockAlign
        wav.appendLittleEndian(UInt16(16))           // BitsPerSample
        wav.append(contentsOf: "data".utf8)
        wav.appendLittleEndian(dataSize)

        pcm.withUnsafeBytes { rawBuffer in
            if let base = rawBuffer.baseAddress {
                wav.append(base.assumingMemoryBound(to: UInt8.self), count: rawBuffer.count)
            }
        }
        return wav
    }
}

private extension Data {
    mutating func appendLittleEndian<T: FixedWidthInteger>(_ value: T) {
        var le = value.littleEndian
        Swift.withUnsafeBytes(of: &le) { buf in
            append(contentsOf: buf)
        }
    }
}
