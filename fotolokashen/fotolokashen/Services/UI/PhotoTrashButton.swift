import SwiftUI

/// White trash can on a red tile.
struct PhotoTrashButton: View {
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            Image(systemName: AppIcons.delete)
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .background(
                    Color.destructive.opacity(isEnabled ? 1 : 0.35),
                    in: RoundedRectangle(cornerRadius: 10)
                )
        }
        // Keeps a tap on the list row from triggering the button.
        .buttonStyle(.borderless)
    }
}
