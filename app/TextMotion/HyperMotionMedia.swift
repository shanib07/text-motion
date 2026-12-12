import AVFoundation
import Photos
import UIKit
import WebKit

@MainActor
enum HyperMotionMedia {
    enum ExportQuality: String, CaseIterable {
        case hd = "1080p"
        case uhd = "4K"

        var videoBitRate: Int { self == .uhd ? 40_000_000 : 12_000_000 }

        func dimensions(for ratio: HyperMotionFormat.AspectRatio) -> (width: Int, height: Int) {
            let multiplier = self == .uhd ? 2 : 1
            let (width, height) = ratio.dimensions
            return (width * multiplier, height * multiplier)
        }
    }

    struct Clip {
        let url: URL
        let start: Double
        let sourceStart: Double
        let duration: Double
        let volume: Double
        let track: HyperMotionAudio.Track?
        var rate = 1.0
    }

    private static let fps: Int32 = 30
    private static let mixSampleRate: UInt32 = 48_000
    private static let mixChannels: UInt16 = 2

    static func audioDuration(_ url: URL) async throws -> Double {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else {
            throw failure("Choose a file with a readable audio track.")
        }
        let length = try await track.load(.timeRange).duration.seconds
        guard length.isFinite, length > 0 else { throw failure("The audio file has no playable duration.") }
        return length
    }

    static func mix(_ clips: [Clip], duration: Double, duckMusic: Bool, to output: URL) async throws {
        let composition = AVMutableComposition()
        var parameters: [AVAudioMixInputParameters] = []
        var tracks: [AVAssetTrack] = []
        let attack = 0.12
        let release = 0.24
        var voiceWindows: [ClosedRange<Double>] = []
        if duckMusic {
            for voice in clips.filter({ $0.track == .voiceover && $0.volume > 0.001 }).sorted(by: { $0.start < $1.start }) {
                let end = min(duration, voice.start + voice.duration)
                guard voice.start < end else { continue }
                if let last = voiceWindows.last, voice.start - last.upperBound <= attack + release {
                    voiceWindows[voiceWindows.count - 1] = last.lowerBound...max(last.upperBound, end)
                } else {
                    voiceWindows.append(voice.start...end)
                }
            }
        }
        for clip in clips {
            try Task.checkCancellation()
            let asset = AVURLAsset(url: clip.url)
            guard let source = try await asset.loadTracks(withMediaType: .audio).first else {
                throw failure("The mix contains an unreadable audio file.")
            }
            let range = try await source.load(.timeRange)
            let length = min(clip.duration, duration - clip.start, (range.duration.seconds - clip.sourceStart) / clip.rate)
            guard length > 0.001 else { continue }
            guard let track = composition.addMutableTrack(withMediaType: .audio,
                                                           preferredTrackID: kCMPersistentTrackID_Invalid) else {
                throw failure("Could not create an audio track.")
            }
            let start = seconds(clip.start)
            let sourceDuration = seconds(length * clip.rate)
            try track.insertTimeRange(CMTimeRange(start: range.start + seconds(clip.sourceStart), duration: sourceDuration),
                                      of: source, at: start)

            let gain = Float(clip.volume)
            let input = AVMutableAudioMixInputParameters(track: track)
            if clip.rate != 1 {
                track.scaleTimeRange(CMTimeRange(start: start, duration: sourceDuration), toDuration: seconds(length))
                input.audioTimePitchAlgorithm = .timeDomain
            }
            let end = clip.start + length
            input.setVolume(gain, at: start)
            let fade = min(length / 2, clip.track == .voiceover ? 0.015 : 0.06)
            if clip.track == .music, !voiceWindows.isEmpty {
                let points = [clip.start, end - fade, end] + voiceWindows.flatMap { voice in
                    [voice.lowerBound - attack, voice.lowerBound, voice.upperBound, voice.upperBound + release]
                }
                let anchors = Set(points.map { min(end, max(clip.start, $0)) }).sorted()
                func level(_ t: Double) -> Float {
                    let depth = voiceWindows.map { voice in
                        max(0, min(1, (t - (voice.lowerBound - attack)) / attack, (voice.upperBound + release - t) / release))
                    }.max() ?? 0
                    return gain * Float((1 - depth * 0.60) * min(1, (end - t) / fade))
                }
                for (from, to) in zip(anchors, anchors.dropFirst()) {
                    input.setVolumeRamp(fromStartVolume: level(from), toEndVolume: level(to),
                                        timeRange: CMTimeRange(start: seconds(from), end: seconds(to)))
                }
            } else {
                input.setVolumeRamp(fromStartVolume: gain, toEndVolume: 0,
                                    timeRange: CMTimeRange(start: seconds(end - fade), end: seconds(end)))
            }
            parameters.append(input)
            tracks.append(track)
        }
        guard !parameters.isEmpty else { throw failure("No audio clips fall within this animation.") }
        let audioMix = AVMutableAudioMix()
        audioMix.inputParameters = parameters
        try writeMix(composition, tracks: tracks, audioMix: audioMix, duration: duration, to: output)
    }

    private static func writeMix(_ composition: AVMutableComposition, tracks: [AVAssetTrack],
                                 audioMix: AVAudioMix, duration: Double, to output: URL) throws {
        let reader = try AVAssetReader(asset: composition)
        let stream = AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: mixSampleRate,
            AVNumberOfChannelsKey: mixChannels,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ])
        stream.audioMix = audioMix
        stream.alwaysCopiesSampleData = false
        guard reader.canAdd(stream) else { throw failure("Could not open the audio mixer.") }
        reader.add(stream)
        guard reader.startReading() else { throw reader.error ?? failure("Could not start the audio mixer.") }
        defer { if reader.status == .reading { reader.cancelReading() } }

        // The preview and writer share the same zero-based PCM mix. Each buffer's
        // presentation time determines its position, including silence before a clip.
        let frameBytes = Int(mixChannels) * MemoryLayout<Int16>.size
        guard let frames = Int(exactly: (duration * Double(mixSampleRate)).rounded()) else {
            throw failure("The composition is too long to mix its audio.")
        }
        var pcm = Data(count: frames * frameBytes)
        while let sample = stream.copyNextSampleBuffer() {
            try Task.checkCancellation()
            let timestamp = sample.presentationTimeStamp.seconds
            guard timestamp.isFinite, let buffer = sample.dataBuffer else {
                throw failure("The audio mixer returned an invalid buffer.")
            }
            let frame = Int((timestamp * Double(mixSampleRate)).rounded())
            let sourceOffset = max(0, -frame) * frameBytes
            let destination = max(0, frame) * frameBytes
            let length = min(CMBlockBufferGetDataLength(buffer) - sourceOffset, pcm.count - destination)
            guard length > 0 else { continue }
            let status = pcm.withUnsafeMutableBytes { bytes in
                CMBlockBufferCopyDataBytes(buffer, atOffset: sourceOffset, dataLength: length,
                                           destination: bytes.baseAddress!.advanced(by: destination))
            }
            guard status == kCMBlockBufferNoErr else { throw failure("Could not read the audio mix.") }
        }
        guard reader.status == .completed else { throw reader.error ?? failure("Could not finish the audio mix.") }
        let wave = pcm.withUnsafeBytes { PCM16Wave.wrap($0, sampleRate: mixSampleRate, channels: mixChannels) }
        try wave.write(to: output, options: .atomic)
    }

    static func writeMovie(from view: WKWebView, timeline: HyperMotionAudio.Timeline,
                           aspectRatio: HyperMotionFormat.AspectRatio, quality: ExportQuality, audio: URL?, to output: URL,
                           progress: (Double) -> Void) async throws {
        let end = CMTime(seconds: timeline.duration, preferredTimescale: 60_000)
        guard end.isNumeric, end > .zero,
              let frameCount = Int(exactly: ceil(timeline.duration * Double(fps))) else {
            throw failure("The composition duration cannot be exported.")
        }
        defer { view.evaluateJavaScript("window.hyperMotionCapture?.end()") }
        let result = try await view.callAsyncJavaScript("return await window.hyperMotionCapture.begin();", contentWorld: .page)
        guard let rect = result as? [String: Double], let x = rect["x"], let y = rect["y"],
              let w = rect["width"], let h = rect["height"], w >= 1, h >= 1 else {
            throw failure("The HyperMotion preview is unavailable for export.")
        }
        let crop = CGRect(x: x, y: y, width: w, height: h)
        let (width, height) = quality.dimensions(for: aspectRatio)
        let canvas = CGRect(x: 0, y: 0, width: width, height: height)
        let sourceAspect = CGSize(width: timeline.width, height: timeline.height)
        let artwork = AVMakeRect(aspectRatio: sourceAspect, insideRect: canvas)
        let config = WKSnapshotConfiguration()
        config.rect = crop
        config.snapshotWidth = NSNumber(value: artwork.width / max(1, view.traitCollection.displayScale))
        config.afterScreenUpdates = true

        let writer = try AVAssetWriter(outputURL: output, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: quality.videoBitRate,
                AVVideoExpectedSourceFrameRateKey: fps,
            ],
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true,
        ])
        guard writer.canAdd(input) else { throw failure("Could not create the MP4 video track.") }
        writer.add(input)
        let soundtrack: MovieSound?
        if let audio {
            soundtrack = try await MovieSound(audio, writer: writer)
        } else {
            soundtrack = nil
        }
        guard writer.startWriting() else { throw writer.error ?? failure("Could not start recording the frames.") }
        defer { if writer.status == .writing { writer.cancelWriting() } }
        writer.startSession(atSourceTime: .zero)

        let encoding = MovieEncodingProgress()
        let audioTask: Task<Void, Error>?
        if let soundtrack {
            audioTask = Task { try await soundtrack.write(before: end, writer: writer, encoding: encoding) }
        } else {
            audioTask = nil
        }
        defer { audioTask?.cancel() }

        for frame in 0..<frameCount {
            try Task.checkCancellation()
            let time = CMTime(value: Int64(frame), timescale: fps)
            _ = try await view.callAsyncJavaScript("await window.hyperMotionCapture.frame(seconds); return true;",
                                                   arguments: ["seconds": time.seconds], contentWorld: .page)
            guard view.bounds.contains(crop) else {
                throw failure("The full canvas no longer fits in the player. Return to Preview and try exporting again.")
            }
            let image = try await view.takeSnapshot(configuration: config)
            try await encoding.waitForInput(input, writer: writer)
            try autoreleasepool {
                try append(image, artwork: artwork, at: time, to: adaptor)
            }
            encoding.didWrite()
            if frame.isMultiple(of: 3) || frame + 1 == frameCount {
                progress(Double(frame + 1) / Double(frameCount))
            }
        }
        input.markAsFinished()
        encoding.didWrite()
        try await audioTask?.value
        writer.endSession(atSourceTime: end)
        await writer.finishWriting()
        try Task.checkCancellation()
        guard writer.status == .completed else { throw writer.error ?? failure("The video encoder did not finish.") }
        let tracks = try await AVURLAsset(url: output).loadTracks(withMediaType: .video)
        guard let track = tracks.first, try await track.load(.naturalSize) == canvas.size else {
            throw failure("The exported video does not match the selected canvas dimensions.")
        }
    }

    static func saveToPhotos(_ movie: URL) async throws {
        let status = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        let authorization = status == .notDetermined ? await PHPhotoLibrary.requestAuthorization(for: .addOnly) : status
        try Task.checkCancellation()
        guard authorization == .authorized || authorization == .limited else {
            throw failure("Allow Text Motion to add to Photos in Settings, or use Share MP4 to save the exported video.")
        }
        do {
            try await PHPhotoLibrary.shared().performChanges { @Sendable in
                PHAssetCreationRequest.forAsset().addResource(with: .video, fileURL: movie, options: nil)
            }
        } catch {
            throw failure("Could not save the video to Photos. \(error.localizedDescription)")
        }
    }

    @MainActor
    private final class MovieEncodingProgress {
        private var lastWrite = ContinuousClock.now

        func didWrite() { lastWrite = .now }

        func waitForInput(_ input: AVAssetWriterInput, writer: AVAssetWriter) async throws {
            // A track may wait for its companion while snapshots are still being captured.
            while !input.isReadyForMoreMediaData, writer.status == .writing,
                  ContinuousClock.now - lastWrite < .seconds(8) {
                try await Task.sleep(for: .milliseconds(5))
            }
            guard input.isReadyForMoreMediaData else { throw writer.error ?? failure("The MP4 encoder stopped responding.") }
        }
    }

    @MainActor
    private final class MovieSound {
        let reader: AVAssetReader
        let output: AVAssetReaderTrackOutput
        let input: AVAssetWriterInput

        init(_ url: URL, writer: AVAssetWriter) async throws {
            let asset = AVURLAsset(url: url)
            guard let track = try await asset.loadTracks(withMediaType: .audio).first else {
                throw failure("The mix contains no playable audio.")
            }
            reader = try AVAssetReader(asset: asset)
            output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
            input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: mixSampleRate,
                AVNumberOfChannelsKey: mixChannels,
                AVEncoderBitRateKey: 192_000,
            ])
            guard reader.canAdd(output), writer.canAdd(input) else {
                throw failure("Could not create the MP4 audio track.")
            }
            reader.add(output)
            writer.add(input)
        }

        func write(before end: CMTime, writer: AVAssetWriter, encoding: MovieEncodingProgress) async throws {
            guard reader.startReading() else { throw reader.error ?? failure("Could not read the audio mix.") }
            defer { if reader.status == .reading { reader.cancelReading() } }
            while let sample = output.copyNextSampleBuffer(), sample.presentationTimeStamp < end {
                try Task.checkCancellation()
                try await encoding.waitForInput(input, writer: writer)
                guard input.append(sample) else { throw writer.error ?? failure("Could not encode the audio mix.") }
                encoding.didWrite()
            }
            guard reader.status != .failed else { throw reader.error ?? failure("Could not read the audio mix.") }
            input.markAsFinished()
            encoding.didWrite()
        }
    }

    private static func append(_ image: UIImage, artwork: CGRect, at time: CMTime,
                               to adaptor: AVAssetWriterInputPixelBufferAdaptor) throws {
        var pixelBuffer: CVPixelBuffer?
        guard let pool = adaptor.pixelBufferPool,
              CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &pixelBuffer) == kCVReturnSuccess,
              let pixelBuffer, let cgImage = image.cgImage else { throw failure("Could not capture an animation frame.") }
        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        CVPixelBufferLockBaseAddress(pixelBuffer, [])
        let context = CGContext(data: CVPixelBufferGetBaseAddress(pixelBuffer), width: width, height: height,
                                bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(pixelBuffer),
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue |
                                    CGImageAlphaInfo.noneSkipFirst.rawValue)
        if let context {
            context.interpolationQuality = .high
            let canvas = CGRect(x: 0, y: 0, width: width, height: height)
            extendArtworkEdges(cgImage, artwork: artwork, canvas: canvas, in: context)
            context.draw(cgImage, in: artwork)
        }
        CVPixelBufferUnlockBaseAddress(pixelBuffer, [])
        guard context != nil, adaptor.append(pixelBuffer, withPresentationTime: time) else {
            throw failure("Could not encode an animation frame.")
        }
    }

    private static func extendArtworkEdges(_ image: CGImage, artwork: CGRect, canvas: CGRect, in context: CGContext) {
        // Continue the artwork into the padding when the returned aspect ratio differs from the request.
        // Sample inside the edge so WebKit's antialiased border pixel cannot darken the padding.
        let insetX = min(8, image.width / 8)
        let insetY = min(8, image.height / 8)
        if artwork.minX > 0.01,
           let left = image.cropping(to: CGRect(x: insetX, y: 0, width: 1, height: image.height)),
           let right = image.cropping(to: CGRect(x: image.width - 1 - insetX, y: 0, width: 1, height: image.height)) {
            context.draw(left, in: CGRect(x: 0, y: 0, width: artwork.minX + 1, height: canvas.height))
            context.draw(right, in: CGRect(x: artwork.maxX - 1, y: 0,
                                           width: canvas.width - artwork.maxX + 1, height: canvas.height))
        } else if artwork.minY > 0.01,
                  let top = image.cropping(to: CGRect(x: 0, y: insetY, width: image.width, height: 1)),
                  let bottom = image.cropping(to: CGRect(x: 0, y: image.height - 1 - insetY, width: image.width, height: 1)) {
            context.draw(bottom, in: CGRect(x: 0, y: 0, width: canvas.width, height: artwork.minY + 1))
            context.draw(top, in: CGRect(x: 0, y: artwork.maxY - 1,
                                         width: canvas.width, height: canvas.height - artwork.maxY + 1))
        }
    }

    private static func seconds(_ value: Double) -> CMTime { CMTime(seconds: value, preferredTimescale: 48_000) }

    private static func failure(_ message: String) -> HyperMotionPage.Failure { .init(message: message) }
}
