import PhotosUI
import SwiftUI
import UIKit

/// Edit Profile — all form fields for the user's personal info, avatar, and banner.
/// Extracted from the old ProfileView so it's reachable via Profile → Edit Profile.
struct EditProfileView: View {
    @Environment(AuthService.self) private var authService
    private let userService = UserService.shared
    @Environment(\.dismiss) private var dismiss

    // Form fields
    @State private var fields = ProfileEditFields()
    @State private var sourceFields: ProfileEditFields?
    @State private var birthday = BirthdayDraft()
    @State private var showDatePicker = false

    // Image picker state
    @State private var showingAvatarPicker = false
    @State private var showingBannerPicker = false
    @State private var selectedAvatarImage: UIImage?
    @State private var selectedBannerImage: UIImage?
    @State private var selectedAvatarItem: PhotosPickerItem?
    @State private var selectedBannerItem: PhotosPickerItem?
    @State private var imageUploadStatus: String?

    // UI state
    @State private var hasChanges = false
    @State private var showingSaveSuccess = false
    @State private var showingError = false
    @State private var errorText = ""
    @State private var showingDeleteAvatarConfirm = false
    @State private var showingDeleteBannerConfirm = false

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                // Banner + Avatar header
                profileHeader

                VStack(spacing: 20) {
                    imageUploadStatusView
                    profileFieldsSection
                    locationSection
                    birthdaySection
                }
                .padding(.horizontal, 16)
                .padding(.vertical)
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("Edit Profile")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                if hasChanges {
                    Button("Save") {
                        Task { await saveProfile() }
                    }
                    .fontWeight(.semibold)
                    .disabled(userService.isLoading)
                }
            }
        }
        .onAppear { loadUserData() }
        .onChange(of: currentSourceFields) { _, source in
            hydrateUserData(from: source)
        }
        .modifier(
            ProfileImagePickerPresentation(
                showingAvatarPicker: $showingAvatarPicker,
                selectedAvatarItem: $selectedAvatarItem,
                showingBannerPicker: $showingBannerPicker,
                selectedBannerItem: $selectedBannerItem
            )
        )
        .onChange(of: selectedAvatarItem) { _, item in
            guard let item else { return }
            Task { await loadSelectedImage(from: item, isAvatar: true) }
        }

        .onChange(of: selectedBannerItem) { _, item in
            guard let item else { return }
            Task { await loadSelectedImage(from: item, isAvatar: false) }
        }
        .onChange(of: selectedAvatarImage) { _, newValue in
            if let image = newValue {
                let status = "Uploading profile photo…"
                imageUploadStatus = status
                announceImageStatus(status)
                Task { await uploadAvatar(image) }
            }
        }
        .onChange(of: selectedBannerImage) { _, newValue in
            if let image = newValue {
                let status = "Uploading profile banner…"
                imageUploadStatus = status
                announceImageStatus(status)
                Task { await uploadBanner(image) }
            }
        }
        .alert("Profile Updated", isPresented: $showingSaveSuccess) {
            Button("Done") { dismiss() }
        } message: {
            Text("Your profile has been saved.")
        }
        .alert("Error", isPresented: $showingError) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorText)
        }
        .alert("Remove Avatar?", isPresented: $showingDeleteAvatarConfirm) {
            Button("Cancel", role: .cancel) {}
            Button("Remove", role: .destructive) { Task { await deleteAvatar() } }
        }
        .alert("Remove Banner?", isPresented: $showingDeleteBannerConfirm) {
            Button("Cancel", role: .cancel) {}
            Button("Remove", role: .destructive) { Task { await deleteBanner() } }
        }
    }

    // MARK: - Profile Header

    private var profileHeader: some View {
        ZStack(alignment: .bottomLeading) {
            ProfileBannerView(
                bannerURL: authService.currentUser?.bannerURL,
                hasBannerImage: authService.currentUser?.bannerImage != nil,
                onEdit: nil,
                onDelete: { showingDeleteBannerConfirm = true }
            )

            HStack(alignment: .bottom) {
                ProfileAvatarView(
                    avatarURL: authService.currentUser?.avatarURL,
                    initials: authService.currentUser?.initials ?? "?",
                    onEdit: {
                        imageUploadStatus = nil
                        showingAvatarPicker = true
                    },
                    editMenuContent: {
                        Group {
                            if authService.currentUser?.avatar != nil {
                                Button(role: .destructive) {
                                    showingDeleteAvatarConfirm = true
                                } label: {
                                    Label("Remove Avatar", systemImage: AppIcons.delete)
                                }

                            }
                            Button {
                                imageUploadStatus = nil
                                showingAvatarPicker = true
                            } label: {
                                Label("Change Avatar", systemImage: AppIcons.camera)
                            }
                        }
                    }
                )
                .offset(y: 24)
                .padding(.leading, 16)

                Spacer()

                Button {
                    imageUploadStatus = nil
                    showingBannerPicker = true
                } label: {
                    Image(systemName: AppIcons.cameraFill)
                        .font(.caption)
                        .foregroundStyle(Color.white)
                        .padding(8)
                        .background(Color.brand)
                        .clipShape(Circle())
                        .shadow(radius: 2)
                }
                .frame(minWidth: 44, minHeight: 44)
                .accessibilityLabel("Change profile banner")
                .accessibilityHint("Opens the photo picker to choose a new profile banner.")
                .padding(.trailing, 16)
                .padding(.bottom, 8)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.bottom, 28)
    }

    @ViewBuilder
    private var imageUploadStatusView: some View {
        if userService.isUploading || imageUploadStatus != nil {
            VStack(alignment: .leading, spacing: 8) {
                Text(imageUploadStatus ?? "Uploading profile image…")
                    .font(.subheadline)
                if userService.isUploading {
                    ProgressView(value: userService.uploadProgress)
                        .accessibilityLabel("Profile image upload progress")
                        .accessibilityValue(imageUploadProgressValue)
                        .accessibilityAddTraits(.updatesFrequently)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
        }
    }

    // MARK: - Form Sections

    private var profileFieldsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "Personal Info", icon: AppIcons.personFill)
            FormField(label: "First Name", text: $fields.firstName, placeholder: "First name", maxLength: 50)
            FormField(label: "Last Name", text: $fields.lastName, placeholder: "Last name", maxLength: 50)
            FormField(label: "Bio", text: $fields.bio, placeholder: "Tell others about yourself...", isMultiline: true, maxLength: 500)
        }
        .onChange(of: fields.firstName) { _, _ in checkForChanges() }
        .onChange(of: fields.lastName) { _, _ in checkForChanges() }
        .onChange(of: fields.bio) { _, _ in checkForChanges() }
    }

    private var locationSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "Location", icon: AppIcons.mapPin)
            FormField(label: "City", text: $fields.city, placeholder: "City", maxLength: 100)
            FormField(label: "State / Province", text: $fields.state, placeholder: "State or Province", maxLength: 100)
            FormField(label: "Country", text: $fields.country, placeholder: "Country", maxLength: 100)
        }
        .onChange(of: fields.city) { _, _ in checkForChanges() }
        .onChange(of: fields.state) { _, _ in checkForChanges() }
        .onChange(of: fields.country) { _, _ in checkForChanges() }
    }

    private var birthdaySection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "Birthday", icon: AppIcons.calendar)

            Button {
                showDatePicker.toggle()
            } label: {
                HStack {
                    Text(birthday.date.map(ProfileDate.display) ?? "Not set")
                        .foregroundStyle(birthday.date == nil ? Color.secondary : Color.primary)
                    Spacer()
                    Image(systemName: AppIcons.chevronDown)
                        .foregroundStyle(Color.secondary)
                        .font(.caption)
                        .accessibilityHidden(true)
                }
                .padding(.vertical, 8)
                .padding(.horizontal, 12)
                .background(Color(.systemGray6))
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .accessibilityLabel("Birthday")
            .accessibilityValue(birthday.date.map { ProfileDate.spokenDate($0) } ?? "Not set")
            .accessibilityHint(showDatePicker ? "Hides the birthday date picker." : "Shows the date picker to set or change your birthday.")

            if showDatePicker {
                DatePicker(
                    "Birthday",
                    selection: Binding(
                        get: { birthday.date ?? ProfileDate.calendar.date(byAdding: .year, value: -25, to: Date())! },
                        set: { birthday.select($0); checkForChanges() }
                    ),
                    in: ...Date(),
                    displayedComponents: .date
                )
                .datePickerStyle(.graphical)
                .environment(\.calendar, ProfileDate.calendar)
                .environment(\.timeZone, ProfileDate.timeZone)
                .tint(.brand)
            }
        }
    }

    // MARK: - Actions

    private var currentSourceFields: ProfileEditFields? {
        authService.currentUser.map { ProfileEditFields(user: $0) }
    }

    private func loadUserData() {
        sourceFields = currentSourceFields
        fields = sourceFields ?? ProfileEditFields()
        birthday.reset(from: sourceFields?.dateOfBirth)
        checkForChanges()
    }

    private func hydrateUserData(from source: ProfileEditFields?) {
        fields.hydrate(from: source, previousSource: sourceFields)
        if let source, let previous = sourceFields, source.userID == previous.userID {
            birthday.hydrate(from: source.dateOfBirth)
        } else {
            birthday.reset(from: source?.dateOfBirth)
            showDatePicker = false
        }
        sourceFields = source
        checkForChanges()
    }

    private func checkForChanges() {
        guard let sourceFields else {
            hasChanges = false
            return
        }
        hasChanges = fields != sourceFields || birthday.hasChanges
    }

    private func saveProfile() async {
        // Sanitize: strip URLs from free-text fields (matches server-side sanitizeUserInput)
        let request = ProfileUpdateRequest(
            firstName: fields.firstName.isEmpty ? nil : stripURLs(fields.firstName),
            lastName: fields.lastName.isEmpty ? nil : stripURLs(fields.lastName),
            dateOfBirth: birthday.valueToSave,
            bio: fields.bio.isEmpty ? nil : stripURLs(fields.bio),
            city: fields.city.isEmpty ? nil : stripURLs(fields.city),
            state: fields.state.isEmpty ? nil : stripURLs(fields.state),
            country: fields.country.isEmpty ? nil : stripURLs(fields.country)
        )
        do {
            let updatedUser = try await userService.updateProfile(request)
            authService.currentUser = updatedUser
            // PATCH returns a partial user; refetch so birthday and joined date stay authoritative.
            await authService.fetchCurrentUser()
            loadUserData()
            hasChanges = false
            showingSaveSuccess = true
        } catch {
            errorText = error.localizedDescription
            showingError = true
        }
    }

    /// Strip URLs from user input to prevent link injection.
    /// Matches the server-side sanitizeUserInput() behavior.
    private func stripURLs(_ text: String) -> String {
        let pattern = #"https?://\S+"#
        return text.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func uploadAvatar(_ image: UIImage) async {
        do {
            _ = try await userService.uploadAvatar(image: image)
            await authService.fetchCurrentUser()
            selectedAvatarImage = nil
            let status = "Profile photo updated."
            imageUploadStatus = status
            announceImageStatus(status)
        } catch {
            imageUploadStatus = "Profile photo upload failed. Choose a photo to try again."
            errorText = error.localizedDescription
            showingError = true
        }
    }

    private func uploadBanner(_ image: UIImage) async {
        do {
            _ = try await userService.uploadBanner(image: image)
            await authService.fetchCurrentUser()
            selectedBannerImage = nil
            let status = "Profile banner updated."
            imageUploadStatus = status
            announceImageStatus(status)
        } catch {
            imageUploadStatus = "Profile banner upload failed. Choose an image to try again."
            errorText = error.localizedDescription
            showingError = true
        }
    }

    private func loadSelectedImage(from item: PhotosPickerItem, isAvatar: Bool) async {
        defer {
            if isAvatar {
                selectedAvatarItem = nil
            } else {
                selectedBannerItem = nil
            }
        }

        do {
            guard let data = try await item.loadTransferable(type: Data.self),
                  let image = UIImage(data: data) else {
                showPhotoSelectionError()
                return
            }

            if isAvatar {
                selectedAvatarImage = image
            } else {
                selectedBannerImage = image
            }
        } catch {
            showPhotoSelectionError()
        }
    }

    private func showPhotoSelectionError() {
        imageUploadStatus = "Selected photo could not be loaded."
        errorText = "The selected photo could not be loaded. Please choose another photo."
        showingError = true
    }

    private func announceImageStatus(_ message: String) {
        UIAccessibility.post(notification: .announcement, argument: message)
    }

    private var imageUploadProgressValue: String {
        "\(Int(userService.uploadProgress * 100)) percent"
    }

    private func deleteAvatar() async {
        do {
            try await userService.deleteAvatar()
            await authService.fetchCurrentUser()
        } catch {
            errorText = error.localizedDescription
            showingError = true
        }
    }

    private func deleteBanner() async {
        do {
            try await userService.deleteBanner()
            await authService.fetchCurrentUser()
        } catch {
            errorText = error.localizedDescription
            showingError = true
        }
    }

    private struct ProfileImagePickerPresentation: ViewModifier {
        @Binding var showingAvatarPicker: Bool
        @Binding var selectedAvatarItem: PhotosPickerItem?
        @Binding var showingBannerPicker: Bool
        @Binding var selectedBannerItem: PhotosPickerItem?

        func body(content: Content) -> some View {
            content
                .photosPicker(
                    isPresented: $showingAvatarPicker,
                    selection: $selectedAvatarItem,
                    matching: .images
                )
                .photosPicker(
                    isPresented: $showingBannerPicker,
                    selection: $selectedBannerItem,
                    matching: .images
                )
        }
    }
}

#Preview {
    NavigationStack {
        EditProfileView()
            .environment(AuthService())
    }
}
