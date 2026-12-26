import AVFoundation
import Combine
import Observation

@Observable
final class PlaybackController {
    @ObservationIgnored let player = AVPlayer()
    private(set) var currentVideo: Video?
    private(set) var position: Double = 0
    private(set) var duration: Double = 0
    private(set) var isPlaying = false
    private(set) var failureMessage: String?

    @ObservationIgnored private let library: LibraryStore
    @ObservationIgnored private var subscriptions: Set<AnyCancellable> = []
    @ObservationIgnored private var itemSubscriptions: Set<AnyCancellable> = []
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var pendingSeeks = 0
    @ObservationIgnored private var wantsPlayback = false

    var nextVideo: Video? { neighbour(step: 1) }
    var previousVideo: Video? { neighbour(step: -1) }

    init(library: LibraryStore) {
        self.library = library

        observePlayer()
        observeAudioSession()
        NowPlayingCenter.register { [weak self] control in self?.perform(control) }
    }

    func load(_ video: Video, position: Double = 0, autoplay: Bool = true) {
        pause()

        let item = AVPlayerItem(url: library.localURL(for: video))
        currentVideo = video
        failureMessage = nil
        duration = video.duration.isFinite ? max(video.duration, 0) : 0

        observe(item)
        player.replaceCurrentItem(with: item)
        seek(to: position)

        if autoplay { play() }
    }

    func play() {
        guard player.currentItem != nil, failureMessage == nil else { return }

        if duration > 0, position >= duration - 0.1 { seek(to: 0) }

        wantsPlayback = true
        activateAudioSession()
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
        guard let video = nextVideo else { return }

        load(video)
    }

    func previous() {
        guard let video = previousVideo else { return }

        load(video)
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
        currentVideo = nil
        failureMessage = nil
        position = 0
        duration = 0
        NowPlayingCenter.clear()
    }

    private func neighbour(step: Int) -> Video? {
        let playable = library.playable
        let index = PlaybackOrder.neighbour(of: currentVideo?.id, in: playable.map(\.id), step: step)

        return index.map { playable[$0] }
    }

    private func videoEnded() {
        let playable = library.playable
        let action = PlaybackOrder.atEnd(
            of: currentVideo?.id,
            in: playable.map(\.id),
            repeatMode: library.activeProfile.repeatMode
        )

        switch action {
        case .replay:
            seek(to: 0)
            play()
        case let .load(index):
            load(playable[index])
        case .stop:
            pause()
            position = duration
            publishNowPlaying()
        }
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
            fail()
        default:
            break
        }
    }

    private func fail() {
        failureMessage = "This video could not be played."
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
            .sink { [weak self] _ in self?.fail() }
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

    private func perform(_ control: RemoteControl) {
        switch control {
        case .play: play()
        case .pause: pause()
        case .toggle: toggle()
        case .next: next()
        case .previous: previous()
        case let .seek(position): seek(to: position)
        }
    }

    private func activateAudioSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .moviePlayback)
        try? session.setActive(true)
    }

    private func observeAudioSession() {
        NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.interrupted($0) }
            .store(in: &subscriptions)

        NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.routeChanged($0) }
            .store(in: &subscriptions)
    }

    private func interrupted(_ notification: Notification) {
        let info = notification.userInfo
        guard let type = info?[AVAudioSessionInterruptionTypeKey] as? UInt,
              AVAudioSession.InterruptionType(rawValue: type) == .ended,
              let options = info?[AVAudioSessionInterruptionOptionKey] as? UInt,
              AVAudioSession.InterruptionOptions(rawValue: options).contains(.shouldResume),
              wantsPlayback
        else { return }

        play()
    }

    private func routeChanged(_ notification: Notification) {
        guard let reason = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
              AVAudioSession.RouteChangeReason(rawValue: reason) == .oldDeviceUnavailable
        else { return }

        pause()
    }
}
