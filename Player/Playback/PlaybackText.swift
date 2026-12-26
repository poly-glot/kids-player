import Foundation

enum PlaybackText {
    static let failure = String(localized: "This video could not be played.")
    static let notDownloaded = String(localized: "Not downloaded")

    private static let longestSeconds = 359_999.0

    static func clock(_ seconds: Double) -> String {
        let duration = wholeSeconds(seconds)
        let pattern: Duration.TimeFormatStyle.Pattern = duration >= .seconds(3600) ? .hourMinuteSecond : .minuteSecond

        return duration.formatted(.time(pattern: pattern))
    }

    static func spoken(_ seconds: Double) -> String {
        wholeSeconds(seconds)
            .formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide))
            .replacing(",", with: "")
    }

    static func spokenProgress(_ position: Double, of duration: Double) -> String {
        String(localized: "\(spoken(position)) of \(spoken(duration))")
    }

    static func playlistTitle(_ profile: Profile) -> String {
        String(localized: "\(profile.name) playlist")
    }

    static func endAction(_ mode: RepeatMode) -> String {
        switch mode {
        case .one: String(localized: "When this video ends: repeat it")
        case .next: String(localized: "When this video ends: play next")
        }
    }

    static func status(of video: Video, isCurrent: Bool, isDownloaded: Bool, progress: Double?) -> String {
        if isCurrent { return String(localized: "Playing now") }
        if isDownloaded { return String(localized: "Saved, \(video.size.formatted(.byteCount(style: .file)))") }

        guard let progress, progress.isFinite else { return notDownloaded }

        return String(localized: "Downloading \(Int(progress * 100))%")
    }

    private static func wholeSeconds(_ seconds: Double) -> Duration {
        guard seconds.isFinite else { return .zero }

        return .seconds(Int(min(max(seconds, 0), longestSeconds)))
    }
}
