import AVFoundation
import Combine
import os

nonisolated enum AudioSession {
    static func activate() {
        let session = AVAudioSession.sharedInstance()

        do {
            try session.setCategory(.playback, mode: .moviePlayback)
        } catch {
            Log.playback.error("Audio session category failed: \(error.logCode, privacy: .public) \(error.localizedDescription, privacy: .public)")
        }

        do {
            try session.setActive(true)
        } catch {
            Log.playback.error("Audio session activation failed: \(error.logCode, privacy: .public) \(error.localizedDescription, privacy: .public)")
        }
    }

    static var resumeRequests: AnyPublisher<Void, Never> {
        events(named: AVAudioSession.interruptionNotification, where: endsWithResume)
    }

    static var outputLosses: AnyPublisher<Void, Never> {
        events(named: AVAudioSession.routeChangeNotification, where: losesOutput)
    }

    private static func events(
        named name: Notification.Name,
        where matches: @escaping (Notification) -> Bool
    ) -> AnyPublisher<Void, Never> {
        NotificationCenter.default.publisher(for: name)
            .filter(matches)
            .map { _ in }
            .receive(on: DispatchQueue.main)
            .eraseToAnyPublisher()
    }

    private static func endsWithResume(_ notification: Notification) -> Bool {
        let info = notification.userInfo
        guard let type = info?[AVAudioSessionInterruptionTypeKey] as? UInt,
            let options = info?[AVAudioSessionInterruptionOptionKey] as? UInt
        else { return false }

        return AVAudioSession.InterruptionType(rawValue: type) == .ended
            && AVAudioSession.InterruptionOptions(rawValue: options).contains(.shouldResume)
    }

    private static func losesOutput(_ notification: Notification) -> Bool {
        let reason = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt

        return reason.flatMap(AVAudioSession.RouteChangeReason.init) == .oldDeviceUnavailable
    }
}
