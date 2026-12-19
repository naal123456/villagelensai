import CoreLocation
import MapKit
import SwiftUI

@MainActor
final class NearbyPlaces: NSObject, ObservableObject, @preconcurrency CLLocationManagerDelegate {
    struct Place: Identifiable {
        let id = UUID()
        let item: MKMapItem
        let distance: CLLocationDistance?
    }

    @Published private(set) var area: String?
    @Published private(set) var places: [Place] = []
    @Published private(set) var loading = false
    @Published private(set) var notice: String?

    private let language: ReaderLanguage
    private let cityOnly: Bool
    private let manager = CLLocationManager()
    private var lookup: Task<Void, Never>?
    private var search: MKLocalSearch?
    private var requestingLocation = false

    init(language: ReaderLanguage, cityOnly: Bool = false) {
        self.language = language
        self.cityOnly = cityOnly
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = cityOnly ? kCLLocationAccuracyKilometer : kCLLocationAccuracyHundredMeters
    }

    func refresh() {
        guard !loading else { return }
        notice = nil
        if cityOnly { area = nil }
        loading = true
        requestLocation()
    }

    func cancel() {
        loading = false
        requestingLocation = false
        manager.stopUpdatingLocation()
        lookup?.cancel()
        search?.cancel()
    }

    func clearArea() {
        cancel()
        area = nil
        notice = nil
    }

    private func requestLocation() {
        switch manager.authorizationStatus {
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        case .authorizedAlways, .authorizedWhenInUse:
            guard !requestingLocation else { return }
            requestingLocation = true
            manager.requestLocation()
        default:
            fail(
                language.label(
                    "Allow location in Settings to use your current area.",
                    "ಈಗಿನ ಪ್ರದೇಶವನ್ನು ಬಳಸಲು ಸೆಟ್ಟಿಂಗ್‌ಗಳಲ್ಲಿ ಸ್ಥಳದ ಅನುಮತಿ ನೀಡಿ."))
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        if loading, !requestingLocation, manager.authorizationStatus != .notDetermined { requestLocation() }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard requestingLocation else { return }
        requestingLocation = false
        guard let location = locations.last, location.horizontalAccuracy >= 0 else {
            locationUnavailable()
            return
        }
        lookup = Task {
            if cityOnly {
                let city = await Self.areaName(at: location, cityOnly: true)
                guard !Task.isCancelled else { return }
                guard let city, LiveGuideArea(city: city) != nil else {
                    fail(
                        language.label(
                            "Couldn’t determine your city. You can say its name when you ask.",
                            "ನಿಮ್ಮ ನಗರದ ಹೆಸರು ಸಿಗಲಿಲ್ಲ. ಕೇಳುವಾಗ ನಗರದ ಹೆಸರನ್ನು ಹೇಳಬಹುದು."))
                    return
                }
                area = city
                loading = false
            } else {
                await findPlaces(near: location)
            }
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        if requestingLocation { locationUnavailable() }
    }

    private func locationUnavailable() {
        fail(language.label("Couldn’t get your current location. Try again.", "ಈಗಿನ ಸ್ಥಳ ಸಿಗಲಿಲ್ಲ. ಮತ್ತೆ ಪ್ರಯತ್ನಿಸಿ."))
    }

    private func fail(_ message: String) {
        loading = false
        requestingLocation = false
        notice = message
    }

    private func findPlaces(near location: CLLocation) async {
        defer { if !Task.isCancelled { loading = false } }
        async let placeName = Self.areaName(at: location)
        let request = MKLocalPointsOfInterestRequest(center: location.coordinate, radius: 3_000)
        var categories: [MKPointOfInterestCategory] = [.museum, .park, .nationalPark, .theater, .zoo]
        if #available(iOS 18, *) { categories.append(.landmark) }
        request.pointOfInterestFilter = MKPointOfInterestFilter(including: categories)
        let search = MKLocalSearch(request: request)
        self.search = search
        let matches = try? await search.start()
        let name = await placeName
        guard !Task.isCancelled else { return }
        area = name
        if let matches {
            places = matches.mapItems.compactMap { item in
                guard item.name != nil else { return nil }
                let placeLocation: CLLocation?
                if #available(iOS 26, *) {
                    placeLocation = item.location
                } else {
                    placeLocation = item.placemark.location
                }
                let distance = location.horizontalAccuracy <= 500 ? placeLocation?.distance(from: location) : nil
                return Place(item: item, distance: distance)
            }.sorted { ($0.distance ?? .infinity) < ($1.distance ?? .infinity) }
            places = Array(places.prefix(12))
            if places.isEmpty {
                notice = language.label("No nearby attractions found.", "ಹತ್ತಿರದ ಆಕರ್ಷಣೆಗಳು ಸಿಗಲಿಲ್ಲ.")
            }
        } else {
            places = []
            notice = language.label("Couldn’t load nearby places. Try again.", "ಹತ್ತಿರದ ಸ್ಥಳಗಳು ಸಿಗಲಿಲ್ಲ. ಮತ್ತೆ ಪ್ರಯತ್ನಿಸಿ.")
        }
    }

    private static func areaName(at location: CLLocation, cityOnly: Bool = false) async -> String? {
        if #available(iOS 26, *) {
            guard let lookup = MKReverseGeocodingRequest(location: location),
                let item = try? await lookup.mapItems.first
            else { return nil }
            return item.addressRepresentations?.cityName ?? (cityOnly ? nil : item.address?.shortAddress)
        }
        return try? await CLGeocoder().reverseGeocodeLocation(location).first?.locality
    }
}

struct NearbyPlacesView: View {
    let language: ReaderLanguage
    @StateObject private var guide: NearbyPlaces
    @Environment(\.dismiss) private var dismiss

    init(language: ReaderLanguage) {
        self.language = language
        _guide = StateObject(wrappedValue: NearbyPlaces(language: language))
    }

    var body: some View {
        NavigationStack {
            List {
                if let area = guide.area {
                    Section(language.label("Current area", "ಈಗಿನ ಪ್ರದೇಶ")) {
                        Label(area, systemImage: "location")
                    }
                }
                if guide.loading {
                    ProgressView(language.label("Looking up nearby places…", "ಹತ್ತಿರದ ಸ್ಥಳಗಳನ್ನು ಹುಡುಕುತ್ತಿದೆ…"))
                }
                if let notice = guide.notice {
                    Text(notice).foregroundStyle(.secondary)
                }
                ForEach(guide.places) { place in
                    Button {
                        place.item.openInMaps()
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(place.item.name ?? "")
                                if let distance = place.distance {
                                    Text(DistanceFormatter(distance).text)
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            Image(systemName: "arrow.up.right.square")
                                .accessibilityHidden(true)
                        }
                    }
                    .accessibilityHint(language.label("Opens details in Maps", "ವಿವರಗಳನ್ನು ನಕ್ಷೆಯಲ್ಲಿ ತೆರೆಯುತ್ತದೆ"))
                }
                Button(language.label("Open Maps", "ನಕ್ಷೆ ತೆರೆಯಿರಿ"), systemImage: "map") {
                    MKMapItem.forCurrentLocation().openInMaps()
                }
            }
            .navigationTitle(language.label("Nearby places", "ಹತ್ತಿರದ ಸ್ಥಳಗಳು"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(language.label("Refresh", "ಮತ್ತೆ ನೋಡಿ"), systemImage: "arrow.clockwise") {
                        guide.refresh()
                    }
                    .disabled(guide.loading)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(language.label("Done", "ಮುಗಿಯಿತು")) { dismiss() }
                }
            }
            .task { guide.refresh() }
            .onDisappear { guide.cancel() }
        }
    }
}

private struct DistanceFormatter {
    let text: String

    init(_ distance: CLLocationDistance) {
        let formatter = MKDistanceFormatter()
        formatter.units = .metric
        text = formatter.string(fromDistance: distance)
    }
}
