import SwiftUI

struct ProductionNotesEditor: View {
    @Binding var text: String
    @ScaledMetric(relativeTo: .body) private var height: CGFloat = 120

    var body: some View {
        TextEditor(text: $text)
            .frame(height: height)
            .scrollContentBackground(.hidden)
            .textInputAutocapitalization(.sentences)
            .overlay(alignment: .topLeading) {
                if text.isEmpty {
                    Text("Production Notes")
                        .foregroundStyle(.secondary)
                        .padding(.leading, 5)
                        .padding(.top, 8)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
    }
}
