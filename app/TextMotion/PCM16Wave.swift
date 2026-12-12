import Foundation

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
