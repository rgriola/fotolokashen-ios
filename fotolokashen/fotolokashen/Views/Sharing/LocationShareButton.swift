import SwiftUI
import UIKit

/// Presents a server-created share URL through the platform activity sheet.
struct ActivityShareSheet: UIViewControllerRepresentable {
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
