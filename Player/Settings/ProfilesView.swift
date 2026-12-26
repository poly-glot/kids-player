import SwiftUI

struct ProfilesView: View {
    private enum Naming {
        case adding
        case renaming(String)

        var title: String {
            switch self {
            case .adding: String(localized: "Add profile")
            case .renaming: String(localized: "Rename profile")
            }
        }
    }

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

                PlaylistEditor()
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
        .alert(naming?.title ?? "", isPresented: $naming.isPresent(), presenting: naming) { purpose in
            TextField("Name", text: $name)
                .accessibilityLabel("Profile name")

            Button("Save") { save(purpose) }
            Button("Cancel", role: .cancel) {}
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
                        isPresented: $deleting.isPresent(),
                        titleVisibility: .visible,
                        presenting: deleting
                    ) { profile in
                        Button("Delete profile", role: .destructive) { app.library.deleteProfile(profile.id) }
                    } message: { _ in
                        Text("Its playlist is removed. The videos stay on this iPhone.")
                    }
            }
        } header: {
            Text("Profile")
        }
    }

    private func profileRow(_ profile: Profile, isActive: Bool) -> some View {
        Button {
            app.library.selectProfile(profile.id)
        } label: {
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

    private func ask(_ purpose: Naming, prefill: String) {
        name = prefill
        naming = purpose
    }

    private func save(_ purpose: Naming) {
        switch purpose {
        case .adding:
            guard let profile = app.library.addProfile(named: name) else { return }

            app.library.selectProfile(profile.id)
        case let .renaming(id):
            app.library.renameProfile(id, to: name)
        }
    }
}

#if DEBUG
#Preview("Two profiles") {
    PreviewApp(.downloaded) { _ in
        ProfilesView()
    }
}

#Preview("One profile") {
    PreviewApp(.downloaded, prepare: { $0.library.deleteProfile("me") }) { _ in
        ProfilesView()
    }
}

#Preview("Empty library") {
    PreviewApp(.empty) { _ in
        ProfilesView()
    }
}

#Preview("Changes not saved") {
    PreviewApp(.unreadable) { _ in
        ProfilesView()
    }
}
#endif
