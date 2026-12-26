import Foundation
import os

nonisolated struct VideoTransfer: Codable, Equatable, Sendable {
    let server: ServerAddress
    let video: Video

    init(server: ServerAddress, video: Video) {
        self.server = server
        self.video = video
    }

    init?(_ task: URLSessionTask) {
        guard let saved = task.taskDescription,
            let transfer = try? JSONDecoder().decode(Self.self, from: Data(saved.utf8))
        else { return nil }

        self = transfer
    }

    func describe(_ task: URLSessionTask) throws {
        task.taskDescription = String(decoding: try JSONEncoder().encode(self), as: UTF8.self)
    }
}

nonisolated struct StallWatch {
    let limit: Duration
    private var idle = Duration.zero
    private var received: Int64 = 0

    var interval: Duration { limit / 6 }

    init(limit: Duration) {
        self.limit = limit
    }

    mutating func isStalled(received: Int64, after elapsed: Duration) -> Bool {
        let wasSuspended = elapsed > interval * 2

        guard received == self.received, !wasSuspended else {
            self.received = received
            idle = .zero
            return false
        }

        idle += elapsed
        return idle >= limit
    }
}

final class VideoDownloader: NSObject {
    private struct Waiter {
        let continuation: CheckedContinuation<Void, any Error>
        let onProgress: (Double) -> Void
    }

    private(set) var session: URLSession!
    private let install: (URL, Video) throws -> Void
    private let stallLimit: Duration
    private var waiters: [Int: Waiter] = [:]
    private var failures: [Int: any Error] = [:]
    private var hasUnhandledEvents = false

    var waiterCount: Int { waiters.count }

    init(
        configuration: URLSessionConfiguration,
        stallLimit: Duration = .seconds(60),
        install: @escaping (URL, Video) throws -> Void
    ) {
        self.install = install
        self.stallLimit = stallLimit
        super.init()

        session = URLSession(configuration: configuration, delegate: self, delegateQueue: .main)
    }

    func download(_ transfer: VideoTransfer, with request: URLRequest, onProgress: @escaping (Double) -> Void) async throws {
        let unattended = await unattendedTask(for: transfer)
        try Task.checkCancellation()

        let task = try unattended ?? newTask(for: transfer, with: request)
        let watch = Task { await rejectWhenStalled(task) }
        defer { watch.cancel() }

        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                waiters[task.taskIdentifier] = Waiter(continuation: continuation, onProgress: onProgress)
                task.resume()
            }
        } onCancel: {
            task.cancel()
        }
    }

    func cancelUnattended(notFrom server: ServerAddress?) async {
        for task in await unattendedTasks() where VideoTransfer(task)?.server != server {
            task.cancel()
        }
    }

    func finishAndInvalidate() {
        session.finishTasksAndInvalidate()
    }

    func takeEventsDelivered() -> Bool {
        defer { hasUnhandledEvents = false }

        return hasUnhandledEvents
    }

    private func newTask(for transfer: VideoTransfer, with request: URLRequest) throws -> URLSessionDownloadTask {
        let task = session.downloadTask(with: request)
        task.countOfBytesClientExpectsToReceive = transfer.video.size
        try transfer.describe(task)

        return task
    }

    private func unattendedTask(for transfer: VideoTransfer) async -> URLSessionDownloadTask? {
        let sameVideo = await unattendedTasks().filter { VideoTransfer($0)?.video.id == transfer.video.id }
        let match = sameVideo.first { VideoTransfer($0) == transfer }

        for outdated in sameVideo where outdated != match {
            outdated.cancel()
        }

        return match
    }

    private func unattendedTasks() async -> [URLSessionDownloadTask] {
        let (_, _, downloads) = await session.tasks

        return downloads.filter { $0.state == .running && waiters[$0.taskIdentifier] == nil }
    }

    private func reportProgress(of task: URLSessionDownloadTask, received: Int64) {
        guard failures[task.taskIdentifier] == nil, let size = VideoTransfer(task)?.video.size else { return }
        if let response = task.response, !task.isOnOriginalServer(response.url) {
            return reject(task, URLError(.badServerResponse))
        }

        guard received <= size else { return reject(task, URLError(.dataLengthExceedsMaximum)) }

        waiters[task.taskIdentifier]?.onProgress(Double(received) / Double(size))
    }

    private func rejectWhenStalled(_ task: URLSessionTask) async {
        let clock = ContinuousClock()
        var watch = StallWatch(limit: stallLimit)
        var checked = clock.now

        while (try? await clock.sleep(for: watch.interval)) != nil, waiters[task.taskIdentifier] != nil {
            let now = clock.now

            if watch.isStalled(received: task.countOfBytesReceived, after: checked.duration(to: now)) {
                return reject(task, URLError(.timedOut))
            }

            checked = now
        }
    }

    private func reject(_ task: URLSessionTask, _ failure: any Error) {
        failures[task.taskIdentifier] = failure
        task.cancel()
    }

    private func receive(_ file: URL, from task: URLSessionDownloadTask) {
        do {
            guard let response = task.response, let video = VideoTransfer(task)?.video, task.isOnOriginalServer(response.url) else {
                throw URLError(.badServerResponse)
            }
            guard response.completes(video), file.fileSize == video.size else { throw response.failure }

            try install(file, video)
        } catch {
            failures[task.taskIdentifier] = failures[task.taskIdentifier] ?? error
        }
    }

    private func complete(_ task: URLSessionTask, error: (any Error)?) {
        let failure = failures.removeValue(forKey: task.taskIdentifier) ?? error
        let waiter = waiters.removeValue(forKey: task.taskIdentifier)

        guard let failure else {
            waiter?.continuation.resume()
            return
        }

        Log.library.error(
            """
            Download failed: \(failure.logCode, privacy: .public), \
            status \(task.response?.httpStatus ?? 0), \
            video \(VideoTransfer(task)?.video.title ?? "unknown", privacy: .private)
            """)
        waiter?.continuation.resume(throwing: failure)
    }
}

extension VideoDownloader: URLSessionDownloadDelegate {
    nonisolated func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        MainActor.assumeIsolated { reportProgress(of: downloadTask, received: totalBytesWritten) }
    }

    nonisolated func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        MainActor.assumeIsolated { receive(location, from: downloadTask) }
    }

    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        MainActor.assumeIsolated { complete(task, error: error) }
    }

    nonisolated func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(task.isOnOriginalServer(request.url) ? request : nil)
    }

    nonisolated func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        MainActor.assumeIsolated { hasUnhandledEvents = true }
    }
}

extension URLSessionConfiguration {
    static func videoDownloads(identifier: String) -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.background(withIdentifier: identifier)
        configuration.httpCookieStorage = nil
        configuration.timeoutIntervalForResource = 24 * 60 * 60
        configuration.urlCache = nil

        return configuration
    }
}

private extension URLResponse {
    func completes(_ video: Video) -> Bool {
        guard httpStatus == 206 else { return httpStatus == 200 }

        let range = (self as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Range")

        return range?.hasSuffix("-\(video.size - 1)/\(video.size)") ?? false
    }
}

private extension URLSessionTask {
    nonisolated func isOnOriginalServer(_ url: URL?) -> Bool {
        guard let url, let origin = originalRequest?.url else { return false }

        return TransferDelegate.isAllowed(url, origin: origin)
    }
}
