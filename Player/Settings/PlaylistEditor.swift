import SwiftUI

struct PlaylistEditor: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        if app.library.videos.isEmpty {
            Section {
                Text("No videos yet. Open the server screen and sync the video list.")
            } header: {
                Text("Playlist")
            }
        } else {
            playlistSection
            otherVideosSection
        }
    }

    private var playlistSection: some View {
        let playlist = app.library.playlist

        return Section {
            if playlist.isEmpty {
                Text("No videos in this playlist yet. Add one below.")
            }

            ForEach(Array(playlist.enumerated()), id: \.element.id) { index, video in
                DetailRow(title: video.title, detail: detail(video))
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(video.title)
                    .accessibilityValue(spokenDetail(video, position: String(localized: "\(index + 1) of \(playlist.count)")))
                    .accessibilityActions {
                        if index > 0 {
                            Button("Move up") { move(index, to: index - 1) }
                        }

                        if index < playlist.count - 1 {
                            Button("Move down") { move(index, to: index + 2) }
                        }

                        Button("Remove from playlist") { app.library.setVideo(video.id, included: false) }
                    }
            }
            .onMove { app.library.moveVideos(from: $0, to: $1) }
            .onDelete { offsets in
                for video in offsets.map({ playlist[$0] }) {
                    app.library.setVideo(video.id, included: false)
                }
            }
        } header: {
            Text(PlaybackText.playlistTitle(app.library.activeProfile))
        }
    }

    @ViewBuilder
    private var otherVideosSection: some View {
        let included = Set(app.library.activeProfile.videoIDs)
        let others = app.library.videos.filter { !included.contains($0.id) }

        if !others.isEmpty {
            Section {
                ForEach(others) { video in
                    Button {
                        app.library.setVideo(video.id, included: true)
                    } label: {
                        HStack {
                            DetailRow(title: video.title, detail: detail(video))

                            Spacer()

                            Image(systemName: "plus.circle")
                        }
                    }
                    .accessibilityLabel("Add \(video.title)")
                    .accessibilityValue(spokenDetail(video))
                }
            } header: {
                Text("Not in this playlist")
            }
        }
    }

    private func spokenDetail(_ video: Video, position: String? = nil) -> String {
        let download = app.library.isDownloaded(video.id) ? nil : PlaybackText.notDownloaded

        return [PlaybackText.spoken(video.duration), download, position].compactMap(\.self).joined(separator: ", ")
    }

    private func detail(_ video: Video) -> String {
        let time = PlaybackText.clock(video.duration)

        return app.library.isDownloaded(video.id) ? time : String(localized: "\(time), \(PlaybackText.notDownloaded)")
    }

    private func move(_ index: Int, to destination: Int) {
        app.library.moveVideos(from: [index], to: destination)
    }
}

#if DEBUG
#Preview("Playlist with videos") {
    PreviewApp(.downloaded) { _ in
        Form {
            PlaylistEditor()
        }
    }
}

#Preview("Empty playlist") {
    PreviewApp(.emptyPlaylist) { _ in
        Form {
            PlaylistEditor()
        }
    }
}

#Preview("No videos yet") {
    PreviewApp(.empty) { _ in
        Form {
            PlaylistEditor()
        }
    }
}
#endif
