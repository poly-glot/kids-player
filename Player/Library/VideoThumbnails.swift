import AVFoundation
import UIKit
import os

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

        do {
            guard let image = try await firstFrame(of: video) else { return nil }

            save(image, to: saved)
            return image
        } catch {
            Log.library.error("Could not make a thumbnail: \(error.logCode, privacy: .public)")
            return nil
        }
    }

    @concurrent
    nonisolated private static func firstFrame(of video: URL) async throws -> UIImage? {
        let asset = AVURLAsset(url: video)
        let duration = try await asset.load(.duration).seconds
        guard duration.isFinite else { return nil }

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 480, height: 0)

        let time = CMTime(seconds: min(1, duration * 0.1), preferredTimescale: 600)

        return UIImage(cgImage: try await generator.image(at: time).image)
    }

    nonisolated private static func save(_ image: UIImage, to file: URL) {
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try image.jpegData(compressionQuality: 0.8)?.write(to: file, options: .atomic)
        } catch {
            Log.library.error("Could not save a thumbnail: \(error.logCode, privacy: .public)")
        }
    }
}
