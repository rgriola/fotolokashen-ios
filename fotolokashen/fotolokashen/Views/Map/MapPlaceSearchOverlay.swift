import MapKit
import SwiftUI

/// Floating search bar + suggestions list for searching Apple's map data (places,
/// addresses, POIs) on the Map tab — separate from LocationListView's saved-locations search.
struct MapPlaceSearchOverlay: View {
    @Bindable var searchService: MapPlaceSearchService
    var isSearchFieldFocused: FocusState<Bool>.Binding
    let onSelect: (MKLocalSearchCompletion) -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                HStack {
                    Image(systemName: AppIcons.search)
                        .foregroundStyle(Color.secondary)
                    TextField("Search Google Maps", text: $searchService.queryFragment)
                        .focused(isSearchFieldFocused)
                        .submitLabel(.search)
                        .accessibilityLabel("Search Google Maps")
                    if !searchService.queryFragment.isEmpty {
                        Button {
                            searchService.clear()
                        } label: {
                            Image(systemName: AppIcons.closeCircle)
                                .foregroundStyle(Color.secondary)
                        }
                        // Borderless keeps a Form row tap from triggering every button in it.
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Clear search")
                    }
                }
                .padding(10)
                .background(.regularMaterial, in: Capsule())

                if isSearchFieldFocused.wrappedValue {
                    Button("Cancel") {
                        searchService.clear()
                        isSearchFieldFocused.wrappedValue = false
                    }
                    .buttonStyle(.borderless)
                    .padding(10)
                    .background(.regularMaterial, in: Capsule())
                    .accessibilityLabel("Cancel search")
                }
            }
            .padding(.horizontal)

            if searchService.isSearching {
                ProgressView("Searching…")
                    .font(.caption)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
                    .padding(.horizontal)
                    .padding(.top, 4)
            }

            if let error = searchService.errorMessage {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(Color.red)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
                    .padding(.horizontal)
                    .padding(.top, 4)
            }

            if !searchService.suggestions.isEmpty {
                List(searchService.suggestions, id: \.self) { suggestion in
                    Button {
                        onSelect(suggestion)
                        isSearchFieldFocused.wrappedValue = false
                    } label: {
                        VStack(alignment: .leading) {
                            Text(suggestion.title)
                                .font(.body)
                                .foregroundStyle(Color.primary)
                            if !suggestion.subtitle.isEmpty {
                                Text(suggestion.subtitle)
                                    .font(.caption)
                                    .foregroundStyle(Color.secondary)
                            }
                        }
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("\(suggestion.title), \(suggestion.subtitle)")
                    .accessibilityHint("Double tap to show on map")
                }
                .listStyle(.plain)
                .frame(maxHeight: 260)
                .background(.regularMaterial)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .padding(.horizontal)
                .padding(.top, 4)
                .accessibilityAddTraits(.updatesFrequently)
            }
        }
    }
}
