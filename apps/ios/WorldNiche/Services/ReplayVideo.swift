import AVFoundation
import CoreGraphics

/// Render a replay to a 9:16 video on this device. The length comes from the
/// story, so 4 trips and 400 trips both give a file a social app will accept.
nonisolated enum ReplayVideo {
    static let size = CGSize(width: 1080, height: 1920)
    static let frames = 30.0

    /// Pixel buffers are only ever owned by one frame at a time.
    private struct Frame: @unchecked Sendable {
        let index: Int
        let pixels: CVPixelBuffer
    }

    @concurrent
    static func render(_ painter: ReplayPainter, to url: URL, size: CGSize = size, sound: Bool = true, progress: @escaping @Sendable (Double) -> Void) async throws {
        // Its own file until it is complete. A cancelled export can still be
        // winding down while the next one starts.
        let draft = url.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".mp4")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let writer = try AVAssetWriter(outputURL: draft, fileType: .mp4)
        writer.shouldOptimizeForNetworkUse = true
        let video = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: Int(size.width), AVVideoHeightKey: Int(size.height),
            AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                                        AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                                        AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2],
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 10_000_000, AVVideoExpectedSourceFrameRateKey: Int(frames),
                                              AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel]
        ])
        let audio = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: ReplaySound.rate, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 96_000
        ])
        video.expectsMediaDataInRealTime = false
        audio.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: Int(size.width), kCVPixelBufferHeightKey as String: Int(size.height),
            kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any]
        ])
        writer.add(video)
        if sound { writer.add(audio) }
        guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        writer.startSession(atSourceTime: .zero)
        do {
            let total = Int((painter.story.duration * frames).rounded())
            func wait(_ input: AVAssetWriterInput) async throws {
                while !input.isReadyForMoreMediaData {
                    guard writer.status == .writing else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
                    try await Task.sleep(for: .milliseconds(4))
                }
            }
            if sound {
                try await wait(audio)
                guard audio.append(try ReplaySound(painter.story).buffer(seconds: Double(total) / frames)) else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
                audio.markAsFinished()
            }

            // Draw a few frames at a time and write them in order. Leave a core
            // for the interface, and never hold more than one small batch.
            let batch = max(2, min(6, ProcessInfo.processInfo.activeProcessorCount - 2))
            var next = 0
            while next < total {
                try Task.checkCancellation()
                let range = next..<min(total, next + batch)
                let drawn = try await withThrowingTaskGroup(of: Frame.self) { group in
                    for index in range {
                        guard let pool = adaptor.pixelBufferPool else { throw CocoaError(.fileWriteUnknown) }
                        var pixels: CVPixelBuffer?
                        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pixels)
                        guard let pixels else { throw CocoaError(.fileWriteOutOfSpace) }
                        let frame = Frame(index: index, pixels: pixels)
                        group.addTask { try autoreleasepool { try draw(painter, frame, size) }; return frame }
                    }
                    var frames = [Frame]()
                    for try await frame in group { frames.append(frame) }
                    return frames.sorted { $0.index < $1.index }
                }
                for frame in drawn {
                    try await wait(video)
                    guard adaptor.append(frame.pixels, withPresentationTime: CMTime(value: CMTimeValue(frame.index), timescale: CMTimeScale(frames))) else {
                        throw writer.error ?? CocoaError(.fileWriteUnknown)
                    }
                }
                next = range.upperBound
                progress(Double(next) / Double(total))
            }
            video.markAsFinished()
            writer.endSession(atSourceTime: CMTime(value: CMTimeValue(total), timescale: CMTimeScale(frames)))
            await writer.finishWriting()
            guard writer.status == .completed else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
            try Task.checkCancellation()
            try? FileManager.default.removeItem(at: url)
            try FileManager.default.moveItem(at: draft, to: url)
        } catch {
            if writer.status == .writing { writer.cancelWriting() }
            try? FileManager.default.removeItem(at: draft)
            throw error
        }
    }

    private static func draw(_ painter: ReplayPainter, _ frame: Frame, _ size: CGSize) throws {
        CVPixelBufferLockBaseAddress(frame.pixels, [])
        defer { CVPixelBufferUnlockBaseAddress(frame.pixels, []) }
        guard let context = CGContext(data: CVPixelBufferGetBaseAddress(frame.pixels), width: Int(size.width), height: Int(size.height),
                                      bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(frame.pixels),
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else {
            throw CocoaError(.fileWriteUnknown)
        }
        context.translateBy(x: 0, y: size.height)
        context.scaleBy(x: 1, y: -1)
        let time = Double(frame.index) / frames
        painter.draw(time, spin: painter.drift(time), twinkle: time, in: context, size: size)
    }
}
