import SwiftUI

/// Presents a location detail screen in a native sheet navigation stack.
struct LocationDetailSheet: View {
    @Environment(\.dismiss) private var dismiss

    let locationDetailView: LocationDetailView

    var body: some View {
        NavigationStack {
            locationDetailView
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Close", systemImage: AppIcons.close) {
                            dismiss()
                            }
                            .labelStyle(.iconOnly)
                            .frame(minWidth: 44, minHeight: 44)
                        }
                    }
        }
    }
}
