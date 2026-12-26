import AVFoundation
import Combine
import Observation
import os

@Observable
final class PlaybackController {
    enum Content: Equatable {
        case empty
        case ready(Video)
        case failed(Video)
    }

    @ObservationIgnored let player = AVPlayer()
    private(set) var content = Content.empty
    private(set) var position: Double = 0
    private(set) var duration: Double = 0
    private(set) var isPlaying = false

    @ObservationIgnored private let library: LibraryStore
    @ObservationIgnored private var subscriptions: Set<AnyCancellable> = []
    @ObservationIgnored private var itemSubscriptions: Set<AnyCancellable> = []
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var pendingSeeks = 0
    @ObservationIgnored private var wantsPlayback = false

    var currentVideo: Video? {
        switch content {
        case .empty: nil
        case let .ready(video), let .failed(video): video
        }
    }

    var hasFailed: Bool {
        if case .failed = content { true } else { false }
    }

    var nextVideo: Video? { neighbour(step: 1) }
    var previousVideo: Video? { neighbour(step: -1) }

    init(library: LibraryStore) {
        self.library = library

        observePlayer()
        observeAudioSession()
    }

    func load(_ video: Video, position: Double = 0, autoplay: Bool = true) {
        pause()
        Log.playback.info("Loading video \(video.id, privacy: .private(mask: .hash))")

        let item = AVPlayerItem(url: library.localURL(for: video))
        content = .ready(video)
        duration = video.duration.isFinite ? max(video.duration, 0) : 0

        observe(item)
        player.replaceCurrentItem(with: item)
        seek(to: position)

        if autoplay { play() }
    }

    func play() {
        guard player.currentItem != nil, !hasFailed else { return }

        if duration > 0, position >= duration - 0.1 { seek(to: 0) }

        wantsPlayback = true
        AudioSession.activate()
        player.play()
        playingChanged()
    }

    func pause() {
        wantsPlayback = false
        player.pause()
        playingChanged()
    }

    func toggle() {
        isPlaying ? pause() : play()
    }

    func seek(to position: Double) {
        guard player.currentItem != nil else { return }

        let requested = position.isFinite ? max(position, 0) : 0
        let target = min(requested, duration > 0 ? duration : 86_400)
        self.position = target
        pendingSeeks += 1

        let time = CMTime(seconds: target, preferredTimescale: 600)
        player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in self?.pendingSeeks -= 1 }
        }
        publishNowPlaying()
    }

    func skip(by seconds: Double) {
        seek(to: position + seconds)
    }

    func next() {
        loadIfPresent(nextVideo)
    }

    func previous() {
        loadIfPresent(previousVideo)
    }

    func profileChanged() {
        let playable = library.playable
        if playable.contains(where: { $0.id == currentVideo?.id }) { return }

        guard let first = playable.first else { return clear() }

        load(first, autoplay: isPlaying)
    }

    private func clear() {
        guard currentVideo != nil else { return }

        pause()
        itemSubscriptions = []
        player.replaceCurrentItem(with: nil)
        content = .empty
        position = 0
        duration = 0
        NowPlayingCenter.clear()
    }

    private func neighbour(step: Int) -> Video? {
        let playable = library.playable
        let index = PlaybackOrder.neighbour(of: currentVideo?.id, in: playable.map(\.id), step: step)

        return index.map { playable[$0] }
    }

    private func loadIfPresent(_ video: Video?) {
        guard let video else { return }

        load(video)
    }

    private func videoEnded() {
        guard library.activeProfile.repeatMode == .one else { return next() }

        seek(to: 0)
        play()
    }

    private func itemStatusChanged(_ item: AVPlayerItem) {
        switch item.status {
        case .readyToPlay:
            let seconds = item.duration.seconds
            guard seconds.isFinite, seconds > 0 else { return }

            duration = seconds
            position = min(position, seconds)
            publishNowPlaying()
        case .failed:
            fail(item.error)
        default:
            break
        }
    }

    private func fail(_ error: (any Error)?) {
        guard let currentVideo else { return }

        Log.playback.error(
            "Playback failed for video \(currentVideo.id, privacy: .private(mask: .hash)): \(error?.logCode ?? "no error", privacy: .public) \(error?.localizedDescription ?? "", privacy: .public)"
        )

        content = .failed(currentVideo)
        pause()
    }

    private func observe(_ item: AVPlayerItem) {
        itemSubscriptions = []

        item.publisher(for: \.status)
            .receive(on: DispatchQueue.main)
            .sink { [weak self, weak item] _ in
                guard let item else { return }

                self?.itemStatusChanged(item)
            }
            .store(in: &itemSubscriptions)

        NotificationCenter.default.publisher(for: AVPlayerItem.didPlayToEndTimeNotification, object: item)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.videoEnded() }
            .store(in: &itemSubscriptions)

        NotificationCenter.default.publisher(for: AVPlayerItem.failedToPlayToEndTimeNotification, object: item)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] notification in
                self?.fail(notification.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? any Error)
            }
            .store(in: &itemSubscriptions)
    }

    private func observePlayer() {
        player.publisher(for: \.timeControlStatus)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.playingChanged() }
            .store(in: &subscriptions)

        let interval = CMTime(value: 1, timescale: 4)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            MainActor.assumeIsolated { self?.tick(time.seconds) }
        }
    }

    private func tick(_ seconds: Double) {
        guard pendingSeeks == 0, seconds.isFinite, player.currentItem?.status == .readyToPlay else { return }

        position = duration > 0 ? min(max(seconds, 0), duration) : max(seconds, 0)
    }

    private func playingChanged() {
        isPlaying = player.timeControlStatus != .paused
        publishNowPlaying()
    }

    private func publishNowPlaying() {
        guard let currentVideo else { return }

        NowPlayingCenter.publish(
            title: currentVideo.title,
            duration: duration,
            elapsed: position,
            rate: player.timeControlStatus == .playing ? 1 : 0
        )
    }

    func perform(_ control: RemoteControl) {
        switch control {
        case .play: play()
        case .pause: pause()
        case .toggle: toggle()
        case .next: next()
        case .previous: previous()
        case let .seek(position): seek(to: position)
        }
    }

    private func observeAudioSession() {
        AudioSession.resumeRequests
            .sink { [weak self] in self?.resumeAfterInterruption() }
            .store(in: &subscriptions)

        AudioSession.outputLosses
            .sink { [weak self] in
                Log.playback.info("Pausing after losing the audio output")
                self?.pause()
            }
            .store(in: &subscriptions)
    }

    private func resumeAfterInterruption() {
        guard wantsPlayback else { return }

        Log.playback.info("Resuming after an interruption")
        play()
    }
}
