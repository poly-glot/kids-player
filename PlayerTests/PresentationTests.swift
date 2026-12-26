import SwiftUI
import Testing
@testable import Player

struct PresentationTests {
    @Test func controlsFadeOnlyWhilePlayingAndIdle() {
        #expect(!ControlsVisibility().isVisible)
        #expect(ControlsVisibility(isAwake: true).isVisible)
        #expect(!ControlsVisibility(isAwake: true).neverFades)
    }

    @Test(arguments: [
        ControlsVisibility(hasFailure: true),
        ControlsVisibility(hasVideo: false),
        ControlsVisibility(isAssistiveTechnologyRunning: true),
        ControlsVisibility(isPlaying: false),
        ControlsVisibility(isScrubbing: true)
    ])
    func controlsStayUpWhenTheyAreNeeded(visibility: ControlsVisibility) {
        #expect(visibility.neverFades)
        #expect(visibility.isVisible)
    }

    @Test func openShelfAlwaysHidesControls() {
        #expect(!ControlsVisibility(isAwake: true, isPlaying: false, isShelfOpen: true).isVisible)
    }

    @Test func portraitKeepsTheVideoInItsStage() {
        let layout = PlayerLayout(safeSize: CGSize(width: 390, height: 750), insets: EdgeInsets(top: 60, leading: 0, bottom: 34, trailing: 0))
        let stage = CGRect(x: 0, y: 228, width: 390, height: 219)

        #expect(layout.isPortrait)
        #expect(layout.size == CGSize(width: 390, height: 844))
        #expect(layout.videoFrame(stage: stage) == stage)
        #expect(layout.margin == 18)
    }

    @Test func landscapeFillsTheScreenAndClearsTheNotch() {
        let layout = PlayerLayout(safeSize: CGSize(width: 726, height: 369), insets: EdgeInsets(top: 0, leading: 59, bottom: 21, trailing: 59))

        #expect(!layout.isPortrait)
        #expect(layout.videoFrame(stage: .zero) == CGRect(x: 0, y: 0, width: 844, height: 390))
        #expect(layout.margin == 59)
    }

    @Test func shelfFollowsTheFingerWithinItsHeight() {
        #expect(ShelfPosition.offset(isOpen: false, dragged: -100, height: 400) == 300)
        #expect(ShelfPosition.offset(isOpen: false, dragged: 50, height: 400) == 400)
        #expect(ShelfPosition.offset(isOpen: false, dragged: -900, height: 400) == 0)
        #expect(ShelfPosition.offset(isOpen: true, dragged: 120, height: 400) == 120)
    }

    @Test func shelfSnapsToTheNearestIntent() {
        #expect(ShelfPosition.settlesOpen(isOpen: false, predicted: -90, height: 400))
        #expect(!ShelfPosition.settlesOpen(isOpen: false, predicted: -40, height: 400))
        #expect(!ShelfPosition.settlesOpen(isOpen: false, predicted: 200, height: 400))
        #expect(ShelfPosition.settlesOpen(isOpen: true, predicted: 60, height: 400))
        #expect(!ShelfPosition.settlesOpen(isOpen: true, predicted: 150, height: 400))
    }

    @Test(arguments: [(74.9, "1:14"), (0, "0:00"), (3_725, "1:02:05"), (-4, "0:00"), (.nan, "0:00"), (.infinity, "0:00")])
    func clockIsShort(seconds: Double, expected: String) {
        #expect(PlaybackText.clock(seconds) == expected)
    }

    @Test func progressIsSpokenInFull() {
        #expect(PlaybackText.spokenProgress(74, of: 312) == "1 minute 14 seconds of 5 minutes 12 seconds")
        #expect(PlaybackText.spokenProgress(0, of: 60) == "0 seconds of 1 minute")
    }

    @Test func statusSaysWhatTheVideoIsDoing() {
        let video = Video(id: "reef", title: "Reef at noon", duration: 185, size: 92_000_000, url: "/reef.mp4")

        #expect(PlaybackText.status(of: video, isCurrent: true, isDownloaded: true, progress: nil) == "Playing now")
        #expect(PlaybackText.status(of: video, isCurrent: false, isDownloaded: true, progress: nil) == "Saved, 92 MB")
        #expect(PlaybackText.status(of: video, isCurrent: false, isDownloaded: false, progress: 0.4) == "Downloading 40%")
        #expect(PlaybackText.status(of: video, isCurrent: false, isDownloaded: false, progress: nil) == "Not downloaded")
    }
}
