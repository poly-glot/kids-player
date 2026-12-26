struct ControlsVisibility: Equatable {
    var hasFailure = false
    var hasVideo = true
    var isAssistiveTechnologyRunning = false
    var isAwake = false
    var isPlaying = true
    var isScrubbing = false
    var isShelfOpen = false

    var neverFades: Bool {
        !isPlaying || !hasVideo || hasFailure || isScrubbing || isAssistiveTechnologyRunning
    }

    var isVisible: Bool {
        !isShelfOpen && (neverFades || isAwake)
    }
}
