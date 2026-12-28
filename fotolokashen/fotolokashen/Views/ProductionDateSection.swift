import SwiftUI

struct ProductionDateSection: View {
    @Binding var hasDate: Bool
    @Binding var date: Date
    @Binding var showingPicker: Bool
    let canEdit: Bool

    var body: some View {
        Section {
            Button {
                showingPicker = true
            } label: {
                HStack {
                    Text("Date")
                    Spacer()
                    Text(hasDate ? ProfileDate.display(date) : "Set date")
                        .foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!canEdit)
            .accessibilityLabel("Production Date")
            .accessibilityValue(hasDate ? ProfileDate.spokenDate(date) : "Not set")
            .accessibilityHint("Opens the date picker.")
        } header: {
            Label("Production Date", systemImage: AppIcons.calendar)
        }
    }
}

struct ProductionDatePicker: View {
    @Binding var hasDate: Bool
    @Binding var date: Date
    @Binding var showingPicker: Bool
    let canEdit: Bool

    @State private var draftDate = ProductionDate.today()

    var body: some View {
        NavigationStack {
            ScrollView {
                DatePicker("Production Date", selection: $draftDate, displayedComponents: .date)
                    .datePickerStyle(.graphical)
                    .environment(\.calendar, ProfileDate.calendar)
                    .environment(\.timeZone, ProfileDate.timeZone)

                if hasDate {
                    Button("Clear Date", role: .destructive) {
                        hasDate = false
                        showingPicker = false
                    }
                    .disabled(!canEdit)
                }
            }
            .padding()
            .navigationTitle("Production Date")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { showingPicker = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        date = draftDate
                        hasDate = true
                        showingPicker = false
                    }
                    .disabled(!canEdit)
                }
            }
        }
        .onAppear {
            draftDate = hasDate ? date : ProductionDate.today()
        }
    }
}
