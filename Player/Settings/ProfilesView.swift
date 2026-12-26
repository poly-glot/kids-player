import SwiftUI

struct ProfilesView: View {
    private enum Naming {
        case adding
        case renaming(String)

        var title: String {
            switch self {
            case .adding: "Add profile"
            case .renaming: "Rename profile"
            }
        }
    }

    private static let nameLimit = 20

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    @State private var naming: Naming?
    @State private var name = ""
    @State private var deleting: Profile?

    var body: some View {
        NavigationStack {
            Form {
                if app.library.hasSaveFailed {
                    Text("Your changes could not be saved. Free some space on this iPhone and try again.")
                        .foregroundStyle(.red)
                }

                profilesSection

                if app.library.videos.isEmpty {
                    emptyLibrarySection
                } else {
                    playlistSection
                    otherVideosSection
                }
            }
            .navigationTitle("Profiles")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    EditButton()
                        .disabled(app.library.playlist.isEmpty)
                }

                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .alert(naming?.title ?? "", isPresented: isNaming, presenting: naming) { purpose in
            TextField("Name", text: $name)
                .accessibilityLabel("Profile name")

            Button("Save") { save(purpose) }
            Button("Cancel", role: .cancel) {}
        }
    }

    private var isNaming: Binding<Bool> {
        Binding {
            naming != nil
        } set: { isPresented in
            if !isPresented { naming = nil }
        }
    }

    private var isDeleting: Binding<Bool> {
        Binding {
            deleting != nil
        } set: { isPresented in
            if !isPresented { deleting = nil }
        }
    }

    private var profilesSection: some View {
        let active = app.library.activeProfile

        return Section {
            ForEach(app.library.profiles) { profile in
                profileRow(profile, isActive: profile.id == active.id)
            }

            Button("Add profile") { ask(.adding, prefill: "") }

            Button("Rename \(active.name)") { ask(.renaming(active.id), prefill: active.name) }

            if app.library.profiles.count > 1 {
                Button("Delete \(active.name)", role: .destructive) { deleting = active }
                    .confirmationDialog(
                        "Delete \(deleting?.name ?? "")?",
                        isPresented: isDeleting,
                        titleVisibility: .visible,
                        presenting: deleting
                    ) { profile in
                        Button("Delete profile", role: .destructive) { app.deleteProfile(profile.id) }
                    } message: { _ in
                        Text("Its playlist is removed. The videos stay on this iPhone.")
                    }
            }
        } header: {
            Text("Profile")
        }
    }

    private func profileRow(_ profile: Profile, isActive: Bool) -> some View {
        Button { app.selectProfile(profile.id) } label: {
            HStack {
                Text(profile.name)
                    .foregroundStyle(.primary)

                Spacer()

                if isActive {
                    Image(systemName: "checkmark")
                        .accessibilityHidden(true)
                }
            }
        }
        .accessibilityLabel(profile.name)
        .accessibilityValue(isActive ? "Active profile" : "")
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }

    private var emptyLibrarySection: some View {
        Section {
            Text("No videos yet. Open the server screen and sync the video list.")
        } header: {
            Text("Playlist")
        }
    }

    private var playlistSection: some View {
        let playlist = app.library.playlist

        return Section {
            if playlist.isEmpty {
                Text("No videos in this playlist yet. Add one below.")
            }

            ForEach(Array(playlist.enumerated()), id: \.element.id) { index, video in
                VideoRow(video: video, isDownloaded: app.library.isDownloaded(video.id))
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(video.title)
                    .accessibilityValue(spokenDetail(video, position: "\(index + 1) of \(playlist.count)"))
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
            Text("\(app.library.activeProfile.name) playlist")
        }
    }

    @ViewBuilder
    private var otherVideosSection: some View {
        let included = Set(app.library.activeProfile.videoIDs)
        let others = app.library.videos.filter { !included.contains($0.id) }

        if !others.isEmpty {
            Section {
                ForEach(others) { video in
                    Button { app.library.setVideo(video.id, included: true) } label: {
                        HStack {
                            VideoRow(video: video, isDownloaded: app.library.isDownloaded(video.id))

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
        let length = video.length.formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide))
        let download = app.library.isDownloaded(video.id) ? nil : "Not downloaded"

        return [length, download, position].compactMap(\.self).joined(separator: ", ")
    }

    private func move(_ index: Int, to destination: Int) {
        app.library.moveVideos(from: [index], to: destination)
    }

    private func ask(_ purpose: Naming, prefill: String) {
        name = prefill
        naming = purpose
    }

    private func save(_ purpose: Naming) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleaned = String(trimmed.prefix(Self.nameLimit))
        guard !cleaned.isEmpty else { return }

        switch purpose {
        case .adding:
            app.selectProfile(app.library.addProfile(named: cleaned).id)
        case let .renaming(id):
            app.library.renameProfile(id, to: cleaned)
        }
    }
}

private struct VideoRow: View {
    let video: Video
    let isDownloaded: Bool

    var body: some View {
        VStack(alignment: .leading) {
            Text(video.title)
                .foregroundStyle(Color.primary)

            Text(detail)
                .font(.footnote)
                .foregroundStyle(Color.secondary)
        }
    }

    private var detail: String {
        let pattern: Duration.TimeFormatStyle.Pattern = video.length < .seconds(3600) ? .minuteSecond : .hourMinuteSecond
        let time = video.length.formatted(.time(pattern: pattern))

        return isDownloaded ? time : "\(time), Not downloaded"
    }
}

private extension Video {
    var length: Duration {
        .seconds(min(max(duration, 0), 359_999))
    }
}
