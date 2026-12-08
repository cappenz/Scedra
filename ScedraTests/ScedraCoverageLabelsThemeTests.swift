import CoreLocation
import MapKit
import XCTest
@testable import Scedra

/// Batch F: travel labels, theme palettes, location usability, schedule edit helpers, transit copy.
final class ScedraCoverageLabelsThemeTests: XCTestCase {
    func testTravelLabelsDistinguishModesAndRoundTrips() {
        let start = Date()
        let oneWay = TravelEstimator.estimate(minutes: 18, mode: .drive, start: start, bufferMinutes: 5)
        XCTAssertEqual(TravelEstimator.localizedLegMinutes(18, mode: .drive), ScedraString("~18 min drive"))
        XCTAssertEqual(TravelEstimator.localizedLegMinutes(18, mode: .transit), ScedraString("~18 min transit"))
        XCTAssertEqual(TravelEstimator.localizedLegMinutes(18, mode: .walk), ScedraString("~18 min walk"))
        XCTAssertEqual(TravelEstimator.localizedEachWay(18, mode: .drive), ScedraString("~18 min drive each way"))
        XCTAssertEqual(TravelEstimator.displayedTravelLabel(for: oneWay), TravelMode.drive.travelLabel)
        XCTAssertEqual(TravelEstimator.noteKind(for: oneWay), "Drive")

        let roundTrip = TravelEstimator.estimate(
            minutes: 18,
            mode: .transit,
            start: start,
            bufferMinutes: 0,
            returnMinutes: 22
        )
        XCTAssertTrue(
            TravelEstimator.legSummary(for: roundTrip).contains("18")
                && TravelEstimator.legSummary(for: roundTrip).contains("22")
        )
        XCTAssertEqual(TravelEstimator.noteKind(for: roundTrip), "Transit")

        let equalReturn = TravelEstimator.estimate(
            minutes: 20,
            mode: .drive,
            start: start,
            bufferMinutes: 0,
            returnMinutes: 20
        )
        XCTAssertEqual(
            TravelEstimator.legSummary(for: equalReturn),
            TravelEstimator.localizedEachWay(20, mode: .drive)
        )
    }

    func testAcceptsRouteTransportMatchesRequest() {
        XCTAssertTrue(TravelEstimator.accepts(routeTransport: .automobile, requested: .automobile))
        XCTAssertTrue(TravelEstimator.accepts(routeTransport: .transit, requested: .transit))
        XCTAssertFalse(TravelEstimator.accepts(routeTransport: .automobile, requested: .transit))
        XCTAssertTrue(TravelEstimator.accepts(routeTransport: .walking, requested: .walking))
        XCTAssertTrue(TravelEstimator.accepts(routeTransport: .automobile, requested: .any))
    }

    func testThemePalettesAndProfileTitlesAreDistinct() {
        for id in ScedraThemeID.allCases {
            let palette = ScedraTheme.palette(for: id)
            XCTAssertFalse(id.title.isEmpty)
            XCTAssertNotNil(palette.purple)
            XCTAssertNotNil(palette.card)
        }
        XCTAssertEqual(ScedraThemeID.lavender.title, ScedraString("Lavender"))
        XCTAssertEqual(ScedraThemeID.midnight.title, ScedraString("Midnight"))

        for mode in TravelMode.allCases {
            XCTAssertFalse(mode.title.isEmpty)
        }
        for origin in PlaceSearchFrom.allCases {
            XCTAssertFalse(origin.title.isEmpty)
        }
        XCTAssertEqual(DriveTimePlacement.separateEvent.rawValue.isEmpty, false)
        XCTAssertEqual(DriveTimePlacement.resolved().rawValue.isEmpty, false)
    }

    func testLocationProviderRejectsStaleInaccurateAndZeroFixes() {
        let good = CLLocation(
            coordinate: CLLocationCoordinate2D(latitude: 37.44, longitude: -122.14),
            altitude: 0,
            horizontalAccuracy: 20,
            verticalAccuracy: 5,
            timestamp: Date()
        )
        XCTAssertTrue(LocationProvider.isUsableFix(good))

        let stale = CLLocation(
            coordinate: good.coordinate,
            altitude: 0,
            horizontalAccuracy: 20,
            verticalAccuracy: 5,
            timestamp: Date().addingTimeInterval(-400)
        )
        XCTAssertFalse(LocationProvider.isUsableFix(stale))

        let inaccurate = CLLocation(
            coordinate: good.coordinate,
            altitude: 0,
            horizontalAccuracy: 2_000,
            verticalAccuracy: 5,
            timestamp: Date()
        )
        XCTAssertFalse(LocationProvider.isUsableFix(inaccurate))

        let negative = CLLocation(
            coordinate: good.coordinate,
            altitude: 0,
            horizontalAccuracy: -1,
            verticalAccuracy: 5,
            timestamp: Date()
        )
        XCTAssertFalse(LocationProvider.isUsableFix(negative))

        let suiteName = "scedra.location.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }
        XCTAssertNil(LocationProvider.persistedLastKnown(defaults: defaults))
        LocationProvider.persistLastKnown(good, defaults: defaults)
        let loaded = LocationProvider.persistedLastKnown(defaults: defaults)
        XCTAssertEqual(loaded?.coordinate.latitude ?? 0, 37.44, accuracy: 0.001)
    }

    func testEventScheduleEditReplacingPlaceLinePreservesOriginal() {
        let notes = """
        \(EventNotes.marker)
        Clinic
        \(EventNotes.originalPrefix) dentist at clinic
        """
        let rewritten = EventScheduleEdit.replacingPlaceLine(
            in: notes,
            oldPlace: "Clinic",
            newPlace: "Stanford Hospital"
        )
        XCTAssertTrue(rewritten?.contains("Stanford Hospital") == true)
        XCTAssertTrue(rewritten?.contains(EventNotes.originalPrefix) == true)
        XCTAssertFalse(rewritten?.split(separator: "\n").contains(where: { $0.trimmingCharacters(in: .whitespaces) == "Clinic" }) == true)

        let unchanged = EventScheduleEdit.replacingPlaceLine(
            in: notes,
            oldPlace: "Clinic",
            newPlace: "Clinic"
        )
        XCTAssertEqual(unchanged, notes)
        XCTAssertNil(EventScheduleEdit.replacingPlaceLine(in: nil, oldPlace: "A", newPlace: "B"))
    }

    func testNearbyTransitStopDistanceCopy() {
        let atPlace = NearbyTransitStop(
            name: "Caltrain",
            address: "Depot",
            latitude: 37.45,
            longitude: -122.17,
            meters: 40
        )
        XCTAssertTrue(atPlace.line.localizedCaseInsensitiveContains("at the place"))
        XCTAssertEqual(atPlace.walkMinutes, 1)

        let shortWalk = NearbyTransitStop(
            name: "Bus stop",
            address: "Main",
            latitude: 37.45,
            longitude: -122.17,
            meters: 200
        )
        XCTAssertTrue(shortWalk.line.contains("walk"))
        XCTAssertEqual(shortWalk.formattedDistance, "200 m")

        let far = NearbyTransitStop(
            name: "Station",
            address: "Far",
            latitude: 37.45,
            longitude: -122.17,
            meters: 1_500
        )
        XCTAssertTrue(far.formattedDistance.contains("km"))
        XCTAssertTrue(far.line.localizedCaseInsensitiveContains("Nearest transit"))
    }

    func testLocalSearchRegionAndEnrichFromMemory() {
        let center = CLLocation(latitude: 37.44, longitude: -122.14)
        let region = PlaceResolver.localSearchRegion(around: center, radius: 6_000)
        XCTAssertEqual(region.center.latitude, 37.44, accuracy: 0.0001)
        XCTAssertGreaterThan(region.span.latitudeDelta, 0)

        let suiteName = "scedra.enrich.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer {
            PlaceMemory.defaults = .standard
            defaults.removePersistentDomain(forName: suiteName)
        }
        PlaceMemory.defaults = defaults
        PlaceMemory.remember(
            title: "Dentist",
            location: "Stanford Hospital",
            latitude: 37.43,
            longitude: -122.17
        )
        var stop = HomeGapStop(
            id: "a",
            title: "Dentist",
            place: "",
            officialStart: Date(),
            officialEnd: Date().addingTimeInterval(3_600),
            extraBeforeMinutes: 0,
            extraAfterMinutes: 0,
            usesHome: false
        )
        stop = HomeGapLogic.enrichFromMemory(stop)
        XCTAssertEqual(stop.latitude, 37.43)
        XCTAssertEqual(stop.longitude, -122.17)
    }
}
