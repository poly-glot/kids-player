import AVFoundation
import UIKit

final class VideoThumbnails {
    private let cache = NSCache<NSString, UIImage>()

    func image(for video: Video, at file: URL) async -> UIImage? {
        let key = "\(video.localFilename)-\(video.size)"
        if let cached = cache.object(forKey: key as NSString) { return cached }

        let saved = URL.cachesDirectory.appending(path: "Thumbnails/\(key).jpg")
        guard let image = await Self.load(from: file, savedAt: saved) else { return nil }

        cache.setObject(image, forKey: key as NSString)
        return image
    }

    @concurrent
    nonisolated private static func load(from video: URL, savedAt saved: URL) async -> UIImage? {
        if let image = UIImage(contentsOfFile: saved.path) { return image }

        let asset = AVURLAsset(url: video)
        guard let duration = try? await asset.load(.duration).seconds, duration.isFinite else { return nil }

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 480, height: 0)

        let time = CMTime(seconds: min(1, duration * 0.1), preferredTimescale: 600)
        guard let frame = try? await generator.image(at: time).image else { return nil }

        let image = UIImage(cgImage: frame)

        try? FileManager.default.createDirectory(at: saved.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? image.jpegData(compressionQuality: 0.8)?.write(to: saved, options: .atomic)

        return image
    }
}
