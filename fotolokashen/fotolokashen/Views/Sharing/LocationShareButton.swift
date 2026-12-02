import SwiftUI
import UIKit

/// Share button for a location link.
///
/// Public locations use `ShareLink` directly. Private, People I Follow, and
/// unconfirmed locations first show a warning alert (`ShareVisibilityWarning`)
/// and only open the system share sheet after "Share Anyway".
struct LocationShareButton<Label: View>: View {
    let url: URL
    let name: String
    let address: String?
    let visibility: LocationVisibility?
    let isOwner: Bool
    @ViewBuilder let label: () -> Label

    @State private var pendingWarning: AppError?
    @State private var isPresentingShareSheet = false

    var body: some View {
        if let warning = ShareVisibilityWarning.warning(for: visibility, isOwner: isOwner) {
            Button {
                dlog("Share", "Share tapped; showing visibility warning")
                pendingWarning = warning
            } label: {
                label()
            }
            .accessibilityLabel("Share \(name)")
            .accessibilityHint("Warns that some people may not be able to open this link.")
            .alert(
                pendingWarning?.title ?? "",
                isPresented: Binding(
                    get: { pendingWarning != nil },
                    set: { if !$0 { pendingWarning = nil } }
                ),
                presenting: pendingWarning
            ) { _ in
                Button("Share Anyway") {
                    dlog("Share", "Share Anyway confirmed")
                    isPresentingShareSheet = true
                }
                Button("Cancel", role: .cancel) {
                    dlog("Share", "Share cancelled from visibility warning")
                }
            } message: { warning in
                Text(warning.message)
            }
            .sheet(isPresented: $isPresentingShareSheet) {
                ActivityShareSheet(url: url, subject: name, message: address) {
                    isPresentingShareSheet = false
                }
                .presentationDetents([.medium, .large])
                .ignoresSafeArea()
            }
        } else {
            ShareLink(item: url, subject: Text(name), message: Text(address ?? "")) {
                label()
            }
            .accessibilityLabel("Share \(name)")
        }
    }
}

/// System share sheet, used when sharing must follow a confirmation
/// (`ShareLink` can't be opened programmatically).
private struct ActivityShareSheet: UIViewControllerRepresentable {
    let url: URL
    let subject: String
    let message: String?
    let onFinish: () -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        var items: [Any] = [SubjectItemSource(url: url, subject: subject)]
        if let message, !message.isEmpty {
            items.insert(message, at: 0)
        }
        let controller = UIActivityViewController(activityItems: items, applicationActivities: nil)
        controller.completionWithItemsHandler = { _, _, _, _ in onFinish() }
        return controller
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

/// Supplies the URL plus an email subject, matching `ShareLink(subject:)`.
private final class SubjectItemSource: NSObject, UIActivityItemSource {
    let url: URL
    let subject: String

    init(url: URL, subject: String) {
        self.url = url
        self.subject = subject
    }

    func activityViewControllerPlaceholderItem(_ activityViewController: UIActivityViewController) -> Any {
        url
    }

    func activityViewController(
        _ activityViewController: UIActivityViewController,
        itemForActivityType activityType: UIActivity.ActivityType?
    ) -> Any? {
        url
    }

    func activityViewController(
        _ activityViewController: UIActivityViewController,
        subjectForActivityType activityType: UIActivity.ActivityType?
    ) -> String {
        subject
    }
}
