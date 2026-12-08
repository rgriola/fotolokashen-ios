import Testing
import UIKit
@testable import fotolokashen

@Suite("Photo picker total limit", .serialized)
@MainActor
struct PhotoPickerViewModelLimitTests {
    @Test("The default total photo limit is 25")
    func defaultLimit() {
        let model = PhotoPickerViewModel()

        #expect(model.maxPhotos == 25)
        #expect(model.canAddMore)
    }

    @Test("A partial add keeps existing photos and accepts only the remaining slots")
    func partialAdd() throws {
        let model = PhotoPickerViewModel(maxPhotos: 25)
        let existing = try makePhotos(23)
        let incoming = try makePhotos(4)
        defer { ErrorPresenter.shared.dismissBanner() }

        model.addPhotos(existing)
        #expect(model.canAddMore)
        model.addPhotos(incoming)

        #expect(model.photos.map(\.id) == (existing + Array(incoming.prefix(2))).map(\.id))
        #expect(model.photos.count == 25)
        #expect(!model.canAddMore)
    }

    @Test("A full selection rejects further additions, including when a photo is uploaded")
    func fullSelection() throws {
        let model = PhotoPickerViewModel(maxPhotos: 25)
        var existing = try makePhotos(25)
        existing[0].stage = .uploaded(remoteId: 123)
        let incoming = try makePhotos(1)
        defer { ErrorPresenter.shared.dismissBanner() }

        model.addPhotos(existing)
        #expect(!model.canAddMore)
        model.addPhotos(incoming)

        #expect(model.photos.map(\.id) == existing.map(\.id))
        #expect(model.photos.first?.stage == .uploaded(remoteId: 123))
        #expect(!model.canAddMore)
    }

    @Test("Removing a photo frees one slot for a replacement")
    func removeAndReadd() throws {
        let model = PhotoPickerViewModel(maxPhotos: 25)
        let existing = try makePhotos(25)
        let replacement = try makePhotos(1)
        model.addPhotos(existing)

        model.removePhoto(id: existing[10].id)
        #expect(model.photos.count == 24)
        #expect(model.canAddMore)

        model.addPhotos(replacement)
        let expected = Array(existing.prefix(10)) + Array(existing.dropFirst(11)) + replacement
        #expect(model.photos.map(\.id) == expected.map(\.id))
        #expect(model.photos.count == 25)
        #expect(!model.canAddMore)
    }

    private func makePhotos(_ count: Int) throws -> [PipelinePhoto] {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 1, height: 1)).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        let data = try #require(image.jpegData(compressionQuality: 0.8))
        return (0..<count).map { _ in
            var photo = PipelinePhoto(source: .library, image: image, stage: .compressed)
            // Precompress fixtures so the limit assertions do not depend on async compression.
            photo.compressedData = data
            return photo
        }
    }
}
