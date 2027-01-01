import CoreLocation
import GoogleMaps
import SwiftUI

/// Google map for choosing a spot: shows one pin and reports taps.
struct LocationPickerMap: UIViewRepresentable {
    let coordinate: CLLocationCoordinate2D?
    let onTap: (CLLocationCoordinate2D) -> Void

    private static let selectionZoom: Float = 15

    func makeUIView(context: Context) -> GMSMapView {
        let mapView = GMSMapView()
        mapView.camera = GMSCameraPosition(target: ClusteredMapView.timezoneDefaultCoordinate(), zoom: 10)
        mapView.delegate = context.coordinator
        return mapView
    }

    func updateUIView(_ mapView: GMSMapView, context: Context) {
        context.coordinator.onTap = onTap
        context.coordinator.show(coordinate, on: mapView)
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(onTap: onTap)
    }

    final class Coordinator: NSObject, @MainActor GMSMapViewDelegate {
        var onTap: (CLLocationCoordinate2D) -> Void
        private var marker: GMSMarker?

        init(onTap: @escaping (CLLocationCoordinate2D) -> Void) {
            self.onTap = onTap
        }

        func show(_ coordinate: CLLocationCoordinate2D?, on mapView: GMSMapView) {
            guard let coordinate else {
                marker?.map = nil
                marker = nil
                return
            }
            // Unrelated form updates must not undo the user's panning.
            if let marker, marker.position.latitude == coordinate.latitude,
               marker.position.longitude == coordinate.longitude {
                return
            }
            let zoom = marker == nil ? LocationPickerMap.selectionZoom
                : max(mapView.camera.zoom, LocationPickerMap.selectionZoom)
            marker?.map = nil
            let newMarker = GMSMarker(position: coordinate)
            newMarker.title = "Selected location"
            newMarker.map = mapView
            marker = newMarker
            mapView.camera = GMSCameraPosition(target: coordinate, zoom: zoom)
        }

        func mapView(_ mapView: GMSMapView, didTapAt coordinate: CLLocationCoordinate2D) {
            onTap(coordinate)
        }

        // Taps on Google's place icons don't reach didTapAt.
        func mapView(
            _ mapView: GMSMapView,
            didTapPOIWithPlaceID placeID: String,
            name: String,
            location: CLLocationCoordinate2D
        ) {
            onTap(location)
        }
    }
}
