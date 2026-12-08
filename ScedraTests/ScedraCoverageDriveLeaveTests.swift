import CoreLocation
import XCTest
@testable import Scedra

/// Batch A: DriveEventLinkStore persistence and leave-now pure helpers.
final class ScedraCoverageDriveLeaveTests: XCTestCase {
    private var suiteName = ""
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suiteName = "scedra.drive.leave.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        super.tearDown()
    }

    func testDriveEventLinkStoreRoundTripsChainAndLegacyLegs() {
        DriveEventLinkStore.save("ek-drive-in", for: "ek-dentist", leg: .inbound, defaults: defaults)
        DriveEventLinkStore.save("ek-drive-home", for: "ek-dentist", leg: .onward, defaults: defaults)
        let betweenKey = DriveChainLogic.chainKey(from: "ek-boba", to: "ek-dentist")
        DriveEventLinkStore.save("ek-drive-between", forChainKey: betweenKey, defaults: defaults)

        XCTAssertEqual(
            DriveEventLinkStore.identifier(for: "ek-dentist", leg: .inbound, defaults: defaults),
            "ek-drive-in"
        )
        XCTAssertEqual(
            DriveEventLinkStore.identifier(for: "ek-dentist", leg: .onward, defaults: defaults),
            "ek-drive-home"
        )
        XCTAssertEqual(
            DriveEventLinkStore.identifier(forChainKey: betweenKey, defaults: defaults),
            "ek-drive-between"
        )
        XCTAssertEqual(
            DriveEventLinkStore.appointmentID(forDrive: "ek-drive-between", defaults: defaults),
            "ek-boba"
        )
        XCTAssertTrue(DriveEventLinkStore.allDriveIdentifiers(defaults: defaults).contains("ek-drive-in"))
        XCTAssertTrue(DriveEventLinkStore.allChainEntries(defaults: defaults).keys.contains(betweenKey))

        DriveEventLinkStore.remove(chainKey: betweenKey, defaults: defaults)
        XCTAssertNil(DriveEventLinkStore.identifier(forChainKey: betweenKey, defaults: defaults))

        DriveEventLinkStore.remove(driveID: "ek-drive-in", defaults: defaults)
        XCTAssertNil(DriveEventLinkStore.identifier(for: "ek-dentist", leg: .inbound, defaults: defaults))

        DriveEventLinkStore.remove(for: "ek-dentist", defaults: defaults)
        XCTAssertNil(DriveEventLinkStore.identifier(for: "ek-dentist", leg: .onward, defaults: defaults))
        XCTAssertTrue(DriveEventLinkStore.allDriveIdentifiers(defaults: defaults).isEmpty)
    }

    func testDriveEventLinkStoreIgnoresEmptyIdentifiers() {
        DriveEventLinkStore.save("", for: "ek-a", leg: .inbound, defaults: defaults)
        DriveEventLinkStore.save("ek-drive", for: "", leg: .inbound, defaults: defaults)
        DriveEventLinkStore.save("", forChainKey: "from:a|to:b", defaults: defaults)
        XCTAssertNil(DriveEventLinkStore.identifier(for: "ek-a", leg: .inbound, defaults: defaults))
        XCTAssertNil(DriveEventLinkStore.identifier(forChainKey: "from:a|to:b", defaults: defaults))
        XCTAssertNil(DriveEventLinkStore.appointmentID(forDrive: "", defaults: defaults))
    }

    func testNeighborsForExistingReturnPreferHomeThenNextStop() {
        let travel = TravelEstimator.estimate(
            minutes: 12,
            mode: .drive,
            start: Date(),
            bufferMinutes: 0,
            returnMinutes: 15
        )
        let home = DriveTimeLogic.neighborsForExistingReturn(
            previousPlace: "Clinic",
            homeIsSet: true,
            homeLabel: "Apple Park",
            nextPlace: "Target",
            travel: travel
        )
        XCTAssertEqual(home.onwardPlace, "Apple Park")
        XCTAssertEqual(home.onwardMinutes, 15)
        XCTAssertTrue(home.onwardGoesHome)

        let next = DriveTimeLogic.neighborsForExistingReturn(
            previousPlace: "Clinic",
            homeIsSet: false,
            homeLabel: "",
            nextPlace: "Target",
            travel: travel
        )
        XCTAssertEqual(next.onwardPlace, "Target")
        XCTAssertEqual(next.onwardMinutes, 15)
        XCTAssertFalse(next.onwardGoesHome)

        let nowhere = DriveTimeLogic.neighborsForExistingReturn(
            previousPlace: nil,
            homeIsSet: false,
            homeLabel: "",
            nextPlace: nil,
            travel: nil
        )
        XCTAssertNil(nowhere.onwardPlace)
        XCTAssertNil(nowhere.onwardMinutes)
    }

    func testDriveEventTitlesPreferAppointmentNameAndMode() {
        XCTAssertEqual(
            DriveTimeLogic.driveEventTitle(place: "Stanford Hospital", appointmentTitle: "Dentist"),
            ScedraString("Drive to Dentist")
        )
        XCTAssertTrue(
            DriveTimeLogic.driveEventTitle(place: "Barn", appointmentTitle: "", mode: .transit)
                .localizedCaseInsensitiveContains("transit")
        )
        XCTAssertEqual(
            DriveTimeLogic.betweenEventTitle(from: "Boba", to: "Target"),
            ScedraString("Drive to Target from Boba")
        )
        XCTAssertEqual(
            DriveTimeLogic.onwardEventTitle(from: "Target", goingHome: true, mode: .drive),
            ScedraString("Drive home")
        )
        XCTAssertTrue(
            DriveTimeLogic.onwardEventTitle(from: "Target", goingHome: false, mode: .walk)
                .localizedCaseInsensitiveContains("walk")
        )
    }

    func testDestinationFromDriveTitleStripsFromClause() {
        XCTAssertEqual(
            LeaveToNavigateNotifier.destinationFromDriveTitle("Drive to Target from Boba"),
            "Target"
        )
        XCTAssertEqual(
            LeaveToNavigateNotifier.destinationFromDriveTitle("Transit to Clinic"),
            "Clinic"
        )
        XCTAssertEqual(
            LeaveToNavigateNotifier.destinationFromDriveTitle("Walk to School from Home"),
            "School"
        )
        XCTAssertNil(LeaveToNavigateNotifier.destinationFromDriveTitle("Dentist cleaning"))
        XCTAssertNil(LeaveToNavigateNotifier.destinationFromDriveTitle("Drive to "))
    }

    func testLeaveNowUserInfoAndTitles() {
        let draft = LeaveToNavigateDraft(
            identifier: "scedra.leave.ek-1",
            title: "Leave now",
            body: "Tap",
            fire: Date().addingTimeInterval(3_600),
            latitude: 37.44,
            longitude: -122.14,
            placeName: "Safeway",
            mode: .transit
        )
        let info = LeaveToNavigateNotifier.userInfo(for: draft)
        XCTAssertEqual(info[LeaveToNavigateNotifier.latitudeKey] as? Double, 37.44)
        XCTAssertEqual(info[LeaveToNavigateNotifier.longitudeKey] as? Double, -122.14)
        XCTAssertEqual(info[LeaveToNavigateNotifier.nameKey] as? String, "Safeway")
        XCTAssertEqual(info[LeaveToNavigateNotifier.modeKey] as? String, TravelMode.transit.rawValue)

        XCTAssertEqual(
            LeaveToNavigateNotifier.leaveNowTitle(destination: "School", mode: .drive),
            ScedraString("Leave now — drive to School")
        )
        XCTAssertEqual(
            LeaveToNavigateNotifier.leaveNowTitle(destination: "School", mode: .walk),
            ScedraString("Leave now — walk to School")
        )
        XCTAssertEqual(
            LeaveToNavigateNotifier.mapsApp(for: LeaveToNavigateNotifier.wazeAction),
            "waze"
        )
        XCTAssertEqual(
            LeaveToNavigateNotifier.mapsApp(for: LeaveToNavigateNotifier.googleAction),
            "google"
        )
        XCTAssertNil(LeaveToNavigateNotifier.mapsApp(for: "unknown"))
    }

    func testReturnMinutesAndGoHomeDriveDetection() {
        XCTAssertEqual(
            LeaveToNavigateNotifier.returnMinutes(from: "Drive: ~25 min · ~18 min back"),
            18
        )
        XCTAssertNil(LeaveToNavigateNotifier.returnMinutes(from: "Drive: ~25 min"))
        XCTAssertNil(LeaveToNavigateNotifier.returnMinutes(from: nil))

        let home = TodayItem(
            id: "ek-home",
            title: "Drive home",
            start: Date(),
            end: Date().addingTimeInterval(900),
            isAllDay: false,
            location: "Home",
            notes: DriveTimeLogic.driveNotes(forAppointment: "ek-a", leg: .onward)
        )
        XCTAssertTrue(LeaveToNavigateNotifier.isGoHomeDrive(home))
        XCTAssertNil(LeaveToNavigateNotifier.draft(for: home, now: Date().addingTimeInterval(-3_600)))
    }
}
