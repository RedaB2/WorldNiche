import AVFoundation

/// The replay's sound, made from its own timing. There are no recordings to
/// license, and a tap can move it to any moment.
nonisolated struct ReplaySound: Sendable {
    static let rate = 44_100.0
    let samples: [Float]

    @concurrent
    static func make(for story: ReplayStory) async -> ReplaySound { ReplaySound(story) }

    init(_ story: ReplayStory) {
        var track = [Float](repeating: 0, count: Int((story.duration + 0.4) * Self.rate))
        func add(_ start: Double, _ length: Double, _ sample: (Double, inout UInt64) -> Double) {
            var noise: UInt64 = 88172645463325252
            let first = max(0, Int(start * Self.rate)), count = Int(length * Self.rate)
            for index in 0..<count where first + index < track.count {
                track[first + index] += Float(sample(Double(index) / Self.rate, &noise))
            }
        }
        func hiss(_ state: inout UInt64) -> Double {
            state ^= state << 13; state ^= state >> 7; state ^= state << 17
            return Double(state % 20001) / 10000 - 1
        }
        for (index, stop) in story.stops.enumerated() {
            if index > 0 {
                // Air rushing by, loudest halfway.
                let length = stop.arrives - stop.departs
                var low = 0.0, band = 0.0
                add(stop.departs, length) { t, noise in
                    let progress = t / length, pitch = 260 + 700 * sin(.pi * progress)
                    let f = 2 * sin(.pi * pitch / Self.rate)
                    low += f * band
                    band += f * (hiss(&noise) - low - 0.9 * band)
                    return band * 0.09 * pow(sin(.pi * progress), 2)
                }
            }
            func slam(_ at: Double, _ level: Double) {
                var phase = 0.0, soft = 0.0
                add(at, 0.34) { t, noise in
                    phase += (42 + 108 * exp(-t * 14)) / Self.rate
                    soft += 0.2 * (hiss(&noise) - soft)
                    return (sin(2 * .pi * phase) * 0.6 * exp(-t * 15) + soft * 0.5 * exp(-t * 60)) * min(1, t * 400) * level
                }
            }
            slam(stop.arrives + ReplayPainter.hit, 1)
            if stop.visit > 1 { slam(stop.arrives + ReplayPainter.hit + 0.42, 0.55) }
        }
        for (index, pitch) in [261.63, 329.63, 392, 523.25].enumerated() {
            add(story.finale + 0.5 + Double(index) * 0.095, 2.2) { t, _ in
                (sin(2 * .pi * pitch * t) + 0.3 * sin(4 * .pi * pitch * t)) * 0.085 * min(1, t * 40) * exp(-t * 1.9)
            }
        }
        samples = track.map { max(-0.95, min(0.95, $0)) }
    }

    /// A plain WAV file in memory, for the player in the app.
    var wave: Data {
        var data = Data(capacity: samples.count * 2 + 44)
        func text(_ value: String) { data.append(contentsOf: value.utf8) }
        func number<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        text("RIFF"); number(UInt32(36 + samples.count * 2)); text("WAVEfmt "); number(UInt32(16)); number(UInt16(1)); number(UInt16(1))
        number(UInt32(Self.rate)); number(UInt32(Self.rate) * 2); number(UInt16(2)); number(UInt16(16)); text("data"); number(UInt32(samples.count * 2))
        for sample in samples { number(Int16(sample * 32767)) }
        return data
    }

    /// Interleaved 16 bit audio for the shared video, cut to its exact length.
    func buffer(seconds: Double) throws -> CMSampleBuffer {
        let count = min(samples.count, Int(seconds * Self.rate))
        var format = AudioStreamBasicDescription(mSampleRate: Self.rate, mFormatID: kAudioFormatLinearPCM,
                                                 mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
                                                 mBytesPerPacket: 2, mFramesPerPacket: 1, mBytesPerFrame: 2, mChannelsPerFrame: 1,
                                                 mBitsPerChannel: 16, mReserved: 0)
        var description: CMAudioFormatDescription?
        CMAudioFormatDescriptionCreate(allocator: nil, asbd: &format, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil,
                                       extensions: nil, formatDescriptionOut: &description)
        var block: CMBlockBuffer?
        CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: count * 2, blockAllocator: nil, customBlockSource: nil,
                                           offsetToData: 0, dataLength: count * 2, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block)
        guard let description, let block else { throw CocoaError(.fileWriteUnknown) }
        let values = samples.prefix(count).map { Int16($0 * 32767).littleEndian }
        try values.withUnsafeBytes { bytes in
            guard let base = bytes.baseAddress,
                  CMBlockBufferReplaceDataBytes(with: base, blockBuffer: block, offsetIntoDestination: 0, dataLength: count * 2) == noErr else {
                throw CocoaError(.fileWriteUnknown)
            }
        }
        var sample: CMSampleBuffer?
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: block, formatDescription: description, sampleCount: count,
                                                             presentationTimeStamp: .zero, packetDescriptions: nil, sampleBufferOut: &sample)
        guard let sample else { throw CocoaError(.fileWriteUnknown) }
        return sample
    }
}
