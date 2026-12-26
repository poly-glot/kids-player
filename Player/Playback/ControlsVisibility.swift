struct ControlsVisibility: Equatable {
    var hasFailure: Bool
    var hasVideo: Bool
    var isAssistiveTechnologyRunning: Bool
    var isAwake: Bool
    var isPlaying: Bool
    var isScrubbing: Bool
    var isShelfOpen: Bool

    var neverFades: Bool {
        !isPlaying || !hasVideo || hasFailure || isScrubbing || isAssistiveTechnologyRunning
    }

    var isVisible: Bool {
        !isShelfOpen && (neverFades || isAwake)
    }
}
