#if DEBUG
import AVFoundation

nonisolated enum PreviewClip {
    private static let width = 320
    private static let height = 180

    static func write(to url: URL, duration: Double, shade: UInt8) {
        guard let writer = try? AVAssetWriter(outputURL: url, fileType: .mp4), let frame = frame(shade: shade) else { return }

        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoHeightKey: height,
            AVVideoWidthKey: width
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input)
        writer.add(input)

        guard writer.startWriting() else { return }

        writer.startSession(atSourceTime: .zero)
        guard input.isReadyForMoreMediaData, adaptor.append(frame, withPresentationTime: .zero) else { return }

        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(seconds: duration, preferredTimescale: 600))

        let finished = DispatchSemaphore(value: 0)
        writer.finishWriting { finished.signal() }
        finished.wait()
    }

    private static func frame(shade: UInt8) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, nil, &buffer)
        guard let buffer else { return nil }

        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }

        guard let pixels = CVPixelBufferGetBaseAddress(buffer) else { return nil }

        memset(pixels, Int32(shade), CVPixelBufferGetBytesPerRow(buffer) * height)

        return buffer
    }
}
#endif
