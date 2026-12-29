import SwiftUI
import UIKit

/// Presents a server-created share URL through the platform activity sheet.
struct ActivityShareSheet: UIViewControllerRepresentable {
    let url: URL
    let onFinish: () -> Void

    var activityItems: [Any] { [url] }

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: activityItems, applicationActivities: nil)
        controller.completionWithItemsHandler = { _, _, _, _ in onFinish() }
        return controller
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
