import MediaPlayer
import os

nonisolated enum RemoteControl: Sendable {
    case play
    case pause
    case toggle
    case next
    case previous
    case seek(Double)
}

enum NowPlayingCenter {
    static func register(_ handle: @escaping @MainActor @Sendable (RemoteControl) -> Void) {
        let commands = MPRemoteCommandCenter.shared()
        let buttons: [(MPRemoteCommand, RemoteControl)] = [
            (commands.playCommand, .play),
            (commands.pauseCommand, .pause),
            (commands.togglePlayPauseCommand, .toggle),
            (commands.nextTrackCommand, .next),
            (commands.previousTrackCommand, .previous)
        ]

        for (command, control) in buttons {
            add(to: command, handle: handle) { _ in control }
        }

        add(to: commands.changePlaybackPositionCommand, handle: handle) { event in
            (event as? MPChangePlaybackPositionCommandEvent).map { .seek($0.positionTime) }
        }
    }

    static func publish(title: String, duration: Double, elapsed: Double, rate: Double) {
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: title,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: elapsed,
            MPNowPlayingInfoPropertyPlaybackRate: rate
        ]
    }

    static func clear() {
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    private static func add(
        to command: MPRemoteCommand,
        handle: @escaping @MainActor @Sendable (RemoteControl) -> Void,
        control: @escaping @Sendable (MPRemoteCommandEvent) -> RemoteControl?
    ) {
        command.removeTarget(nil)
        command.addTarget { @Sendable event in
            guard let control = control(event) else {
                Log.playback.error("Remote control event could not be read")
                return .commandFailed
            }

            Task { @MainActor in handle(control) }
            return .success
        }
    }
}
