@testable import fotolokashen
import Observation
import SwiftUI
import UIKit
import XCTest

@MainActor
@Observable
private final class DatePresentationState {
    var hasDate = false
    var date = ProductionDate.today()
    var showingPicker = false
    var formRevision = 0
}

private struct DatePresentationHarness: View {
    @Bindable var state: DatePresentationState
    @State private var showingOtherSheet = false

    var body: some View {
        Color.clear.sheet(isPresented: .constant(true)) {
            NavigationStack {
                Form {
                    Section("Form") {
                        Text("Revision \(state.formRevision)")
                    }
                    ProductionDateSection(
                        hasDate: $state.hasDate,
                        date: $state.date,
                        showingPicker: $state.showingPicker,
                        canEdit: true
                    )
                }
            }
            .sheet(isPresented: $showingOtherSheet) {
                Text("Other sheet")
            }
            .sheet(isPresented: $state.showingPicker) {
                ProductionDatePicker(
                    hasDate: $state.hasDate,
                    date: $state.date,
                    showingPicker: $state.showingPicker,
                    canEdit: true
                )
            }
        }
    }
}

final class ProductionDatePresentationTests: XCTestCase {
    @MainActor
    func testCalendarRemainsPresentedWhileFormUpdates() async throws {
        let state = DatePresentationState()
        let initialDate = state.date
        let host = UIHostingController(rootView: DatePresentationHarness(state: state))
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previousKeyWindow = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            previousKeyWindow?.makeKey()
        }

        for _ in 0..<30 where host.presentedViewController == nil {
            try await Task.sleep(for: .milliseconds(100))
        }
        let formHost = try XCTUnwrap(host.presentedViewController)
        state.showingPicker = true
        for _ in 0..<30 where formHost.presentedViewController == nil {
            try await Task.sleep(for: .milliseconds(100))
        }
        let picker = try XCTUnwrap(formHost.presentedViewController)
        for revision in 1...3 {
            state.formRevision = revision
            try await Task.sleep(for: .milliseconds(400))
            XCTAssertTrue(formHost.presentedViewController === picker)
            XCTAssertFalse(picker.isBeingDismissed)
        }
        XCTAssertTrue(state.showingPicker)
        XCTAssertFalse(state.hasDate)
        XCTAssertEqual(state.date, initialDate)
    }
}
