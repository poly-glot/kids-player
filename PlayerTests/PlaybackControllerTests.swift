import AVFoundation
import Testing
@testable import Player

struct PlaybackOrderTests {
    private let ids = ["a", "b", "c"]

    @Test func neighboursWrapAround() {
        #expect(PlaybackOrder.neighbour(of: "a", in: ids, step: 1) == 1)
        #expect(PlaybackOrder.neighbour(of: "c", in: ids, step: 1) == 0)
        #expect(PlaybackOrder.neighbour(of: "a", in: ids, step: -1) == 2)
    }

    @Test func unknownCurrentGivesFirstAndEmptyGivesNothing() {
        #expect(PlaybackOrder.neighbour(of: "z", in: ids, step: -1) == 0)
        #expect(PlaybackOrder.neighbour(of: nil, in: ids, step: 1) == 0)
        #expect(PlaybackOrder.neighbour(of: "a", in: [], step: 1) == nil)
    }

    @Test func endOfVideo() {
        #expect(PlaybackOrder.atEnd(of: "b", in: ids, repeatMode: .one) == .replay)
        #expect(PlaybackOrder.atEnd(of: "b", in: ids, repeatMode: .next) == .load(2))
        #expect(PlaybackOrder.atEnd(of: "a", in: ["a"], repeatMode: .next) == .load(0))
        #expect(PlaybackOrder.atEnd(of: "a", in: [], repeatMode: .next) == .stop)
        #expect(PlaybackOrder.atEnd(of: "a", in: [], repeatMode: .one) == .replay)
    }
}

@Suite(.serialized)
final class PlaybackControllerTests {
    private let fixture = LibraryFixture()
    private let library: LibraryStore
    private let playback: PlaybackController
    private let video: Video
    private let other: Video

    init() async throws {
        try FileManager.default.createDirectory(at: fixture.videosDirectory, withIntermediateDirectories: true)

        var videos: [Video] = []
        for (id, seconds) in [("clip", 2), ("other", 1), ("third", 1)] {
            let placeholder = Video(id: id, title: id, duration: 9, size: 0, url: "/\(id).mp4")
            let url = fixture.videosDirectory.appending(path: placeholder.localFilename)
            try await Self.writeClip(to: url, seconds: seconds)

            let size = try #require(url.resourceValues(forKeys: [.fileSizeKey]).fileSize)
            videos.append(Video(id: id, title: id, duration: 9, size: Int64(size), url: placeholder.url))
        }

        try fixture.write(videos: videos, profiles: [
            Profile(id: "kids", name: "Kids", videoIDs: ["clip", "other", "third"]),
            Profile(id: "me", name: "Me", videoIDs: ["other"]),
        ])

        library = LibraryStore(directory: fixture.directory)
        playback = PlaybackController(library: library)
        try #require(library.playable.count == 3)
        video = videos[0]
        other = videos[1]
    }

    deinit {
        fixture.remove()
    }

    @Test func loadTakesItsLengthFromTheFileAndStaysInsideIt() async throws {
        playback.load(video, position: 100, autoplay: false)
        try await wait { abs(playback.duration - 2) < 0.1 }

        #expect(playback.position <= playback.duration)
        #expect(!playback.isPlaying)
    }

    @Test func loadStartsFromTheBeginningWhenThePositionIsNotANumber() {
        playback.load(video, position: .nan, autoplay: false)

        #expect(playback.position == 0)
    }

    @Test func seeksArePreciseAndSkipsAccumulate() async throws {
        playback.load(video, autoplay: false)
        try await wait { abs(playback.duration - 2) < 0.1 }

        playback.skip(by: 0.4)
        playback.skip(by: 0.4)
        playback.skip(by: 0.4)
        #expect(abs(playback.position - 1.2) < 0.001)

        try await wait { abs(playback.player.currentTime().seconds - 1.2) < 0.05 }

        playback.skip(by: -50)
        #expect(playback.position == 0)
    }

    @Test func playsStopsAtEndAndRestarts() async throws {
        library.selectProfile(try #require(library.addProfile(named: "Empty")).id)
        playback.load(video, position: 1.6)
        #expect(playback.isPlaying)

        try await wait { !playback.isPlaying }
        #expect(abs(playback.position - 2) < 0.1)

        playback.play()
        #expect(playback.position == 0)
        #expect(playback.isPlaying)

        playback.toggle()
        #expect(!playback.isPlaying)
    }

    @Test func brokenFileReportsFailureAndNextLoadClearsIt() async throws {
        let broken = Video(id: "broken", title: "Broken", duration: 3, size: 0, url: "/broken.mp4")
        try Data("nonsense".utf8).write(to: library.localURL(for: broken))

        playback.load(broken)
        try await wait { playback.hasFailed }
        #expect(!playback.isPlaying)
        #expect(playback.currentVideo == broken)

        playback.load(video, autoplay: false)
        #expect(!playback.hasFailed)
    }

    @Test func secondLoadWins() async throws {
        playback.load(video, autoplay: false)
        playback.load(other, autoplay: false)

        try await wait { abs(playback.duration - 1) < 0.1 }
        #expect(playback.currentVideo == other)
    }

    @Test func nextAndPreviousLoadNeighboursAndPlay() {
        playback.load(video, autoplay: false)
        #expect(playback.nextVideo == other)
        #expect(playback.previousVideo?.id == "third")

        playback.next()
        #expect(playback.currentVideo == other)
        #expect(playback.isPlaying)

        playback.previous()
        #expect(playback.currentVideo == video)

        playback.previous()
        #expect(playback.currentVideo?.id == "third")
    }

    @Test func endOfVideoFollowsRepeatMode() async throws {
        library.setRepeatMode(.one)
        playback.load(video, position: 1.7)
        try await wait { playback.position < 1 }
        #expect(playback.currentVideo == video)
        #expect(playback.isPlaying)

        library.setRepeatMode(.next)
        playback.seek(to: 1.7)
        try await wait { playback.currentVideo == other }
        #expect(playback.isPlaying)
    }

    @Test func profileChangeKeepsAVideoThatIsInBothPlaylists() {
        playback.load(other, autoplay: false)
        library.selectProfile("me")
        playback.profileChanged()

        #expect(playback.currentVideo == other)
    }

    @Test func profileChangeCuesTheNewPlaylistWithoutStartingIt() {
        playback.load(video, autoplay: false)
        library.selectProfile("me")
        playback.profileChanged()

        #expect(playback.currentVideo == other)
        #expect(!playback.isPlaying)
    }

    @Test func profileChangeKeepsPlayingWhenAVideoWasPlaying() {
        playback.load(video)
        library.selectProfile("me")
        playback.profileChanged()

        #expect(playback.currentVideo == other)
        #expect(playback.isPlaying)
    }

    @Test func emptyPlaylistClearsThePlayer() {
        playback.load(other, autoplay: false)
        library.selectProfile("me")
        library.setVideo(other.id, included: false)
        playback.profileChanged()

        #expect(playback.content == .empty)
        #expect(playback.duration == 0)
    }

    private func wait(until condition: () -> Bool) async throws {
        for _ in 0..<250 where !condition() {
            try await Task.sleep(for: .milliseconds(20))
        }
        try #require(condition())
    }

    private static func writeClip(to url: URL, seconds: Int) async throws {
        try? FileManager.default.removeItem(at: url)

        let writer = try AVAssetWriter(url: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: 64,
            AVVideoHeightKey: 64,
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        writer.add(input)
        try #require(writer.startWriting())
        writer.startSession(atSourceTime: .zero)

        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, 64, 64, kCVPixelFormatType_32BGRA, nil, &buffer)
        let frame = try #require(buffer)

        for index in 0..<(seconds * 10) {
            while !input.isReadyForMoreMediaData {
                try await Task.sleep(for: .milliseconds(5))
            }
            try #require(adaptor.append(frame, withPresentationTime: CMTime(value: CMTimeValue(index), timescale: 10)))
        }

        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: CMTimeValue(seconds), timescale: 1))
        await writer.finishWriting()
    }
}
