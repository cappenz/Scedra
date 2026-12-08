import CoreLocation
import XCTest
@testable import Scedra

/// Pure string logic only — nothing here touches the network or MapKit.
///
/// The bug these cover: "westwind community barn" resolved fine on its own but not
/// once an appointment title was in front of it, because the wrong string was being
/// handed to the map search. Every case asserts the title and the place separately,
/// so neither half can leak into the other again.
final class ScedraPlaceTests: XCTestCase {

    // MARK: - Title vs place, end to end

    private func split(_ text: String, file: StaticString = #filePath, line: UInt = #line) -> (title: String, place: String) {
        let drafts = EventExtractor.drafts(from: text)
        guard let draft = drafts.first else {
            XCTFail("no draft produced for \"\(text)\"", file: file, line: line)
            return ("", "")
        }
        return (draft.title, draft.location)
    }

    func testTitleBeforeAtDoesNotLeakIntoThePlace() {
        let parsed = split("riding lesson at westwind community barn tomorrow at 4")
        XCTAssertEqual(parsed.title, "riding lesson")
        XCTAssertEqual(parsed.place, "westwind community barn")
    }

    func testBareVenueIsBothTheTitleAndThePlace() {
        let parsed = split("westwind community barn tomorrow at 4")
        XCTAssertEqual(parsed.title, "westwind community barn")
        XCTAssertEqual(parsed.place, "westwind community barn")
    }

    /// No "at" at all — the venue is simply juxtaposed with what she is doing.
    func testJuxtaposedVenueSplitsFromTheTitle() {
        let parsed = split("horse show westwind community barn friday 9-11")
        XCTAssertEqual(parsed.title, "horse show")
        XCTAssertEqual(parsed.place, "westwind community barn")
    }

    /// "at" is overloaded: it introduces the place *and* the time. Removing the
    /// date/time span first is what makes the remaining "at" unambiguous.
    func testSecondAtIsATimeNotPartOfThePlace() {
        let parsed = split("riding lesson at westwind community barn at 4pm")
        XCTAssertEqual(parsed.title, "riding lesson")
        XCTAssertEqual(
            parsed.place,
            "westwind community barn",
            "the trailing \"at\" from \"at 4pm\" must not end up in the map query"
        )
    }

    func testLeadingTheAndTrailingOnAreStrippedFromThePlace() {
        let parsed = split("meet steve at the westwind community barn on friday at 6")
        XCTAssertEqual(parsed.title, "meet steve")
        XCTAssertEqual(parsed.place, "westwind community barn")
    }

    func testChainAfterAtKeepsTitleSeparate() {
        let parsed = split("lunch at mcdonalds today at 3")
        XCTAssertEqual(parsed.title, "lunch")
        XCTAssertEqual(parsed.place, "mcdonalds")
    }

    func testChainPlusAreaSurvivesWholeAfterAt() {
        let parsed = split("lunch at mcdonalds menlo park today at 3")
        XCTAssertEqual(parsed.title, "lunch")
        XCTAssertEqual(parsed.place, "mcdonalds menlo park", "the named area must stay attached to the brand")
    }

    func testTitleOnlyTextKeepsHerWord() {
        let parsed = split("dentist tomorrow at 2")
        XCTAssertEqual(parsed.title, "dentist")
        XCTAssertEqual(parsed.place, "dentist", "with no venue named, the type is also the lookup key")
    }

    /// The place is often several words. Truncating it to one or two is what made
    /// a findable venue unfindable.
    func testNoVenueIsEverTruncated() {
        for text in [
            "riding lesson at westwind community barn tomorrow at 4",
            "westwind community barn tomorrow at 4",
            "horse show westwind community barn friday 9-11",
            "riding lesson at westwind community barn at 4pm",
            "meet steve at the westwind community barn on friday at 6"
        ] {
            XCTAssertEqual(
                split(text).place,
                "westwind community barn",
                "every phrasing must send the same three words to the map: \(text)"
            )
        }
    }

    func testNoTitleWordLeaksIntoThePlaceAndViceVersa() {
        let cases: [(text: String, titleWords: [String], placeWords: [String])] = [
            ("riding lesson at westwind community barn tomorrow at 4", ["riding", "lesson"], ["westwind", "community", "barn"]),
            ("horse show westwind community barn friday 9-11", ["horse", "show"], ["westwind", "community", "barn"]),
            ("meet steve at the westwind community barn on friday at 6", ["meet", "steve"], ["westwind", "community", "barn"]),
            ("lunch at mcdonalds today at 3", ["lunch"], ["mcdonalds"])
        ]
        for item in cases {
            let parsed = split(item.text)
            for word in item.titleWords {
                XCTAssertFalse(
                    parsed.place.localizedCaseInsensitiveContains(word),
                    "\"\(word)\" is part of the title but reached the place query: \(item.text)"
                )
            }
            for word in item.placeWords {
                XCTAssertFalse(
                    parsed.title.localizedCaseInsensitiveContains(word),
                    "\"\(word)\" is part of the place but reached the title: \(item.text)"
                )
            }
        }
    }

    /// Dates and times belong to neither half.
    func testNoDateOrTimeFragmentSurvivesInEitherHalf() {
        let fragments = ["tomorrow", "friday", "today", "4pm", "9-11", " at 4", " at 6", " at 3", " at 2"]
        for text in [
            "riding lesson at westwind community barn tomorrow at 4",
            "westwind community barn tomorrow at 4",
            "horse show westwind community barn friday 9-11",
            "riding lesson at westwind community barn at 4pm",
            "meet steve at the westwind community barn on friday at 6",
            "lunch at mcdonalds today at 3",
            "lunch at mcdonalds menlo park today at 3",
            "dentist tomorrow at 2"
        ] {
            let parsed = split(text)
            for fragment in fragments {
                XCTAssertFalse(
                    parsed.place.localizedCaseInsensitiveContains(fragment),
                    "\"\(fragment)\" left in the place for: \(text) -> \(parsed.place)"
                )
                XCTAssertFalse(
                    parsed.title.localizedCaseInsensitiveContains(fragment),
                    "\"\(fragment)\" left in the title for: \(text) -> \(parsed.title)"
                )
            }
        }
    }

    // MARK: - Saving is never blocked by a messy title

    func testEveryShapeStillHasBothADateAndATime() {
        for text in [
            "riding lesson at westwind community barn tomorrow at 4",
            "westwind community barn tomorrow at 4",
            "horse show westwind community barn friday 9-11",
            "riding lesson at westwind community barn at 4pm",
            "meet steve at the westwind community barn on friday at 6",
            "lunch at mcdonalds today at 3",
            "lunch at mcdonalds menlo park today at 3",
            "dentist tomorrow at 2"
        ] {
            let draft = EventExtractor.drafts(from: text).first
            XCTAssertEqual(draft?.hasDate, true, "lost the date for: \(text)")
            XCTAssertEqual(draft?.hasTime, true, "lost the time for: \(text)")
        }
    }

    func testUnfindableVenueStillSavesWithHerOwnWords() {
        var draft = EventExtractor.drafts(from: "riding lesson at westwind community barn tomorrow at 4")[0]
        draft.clearResolvedPlace()
        XCTAssertEqual(draft.locationToSave, "westwind community barn")
        XCTAssertEqual(draft.calendarTitle, "riding lesson")
    }

    // MARK: - The split unit itself

    func testTitleAndPlaceOnAlreadyStrippedText() {
        XCTAssertEqual(
            EventExtractor.titleAndPlace(in: "riding lesson at westwind community barn at"),
            EventExtractor.TitlePlace(title: "riding lesson", place: "westwind community barn")
        )
        XCTAssertEqual(
            EventExtractor.titleAndPlace(in: "the westwind community barn on"),
            EventExtractor.TitlePlace(title: "the westwind community barn", place: "westwind community barn")
        )
        XCTAssertEqual(
            EventExtractor.titleAndPlace(in: "horse show westwind community barn"),
            EventExtractor.TitlePlace(title: "horse show", place: "westwind community barn")
        )
    }

    /// A lone trailing word is too thin to call a venue, so her wording is left alone.
    func testAmbiguousTwoWordTextIsNotCarvedUp() {
        XCTAssertEqual(
            EventExtractor.titleAndPlace(in: "westwind community barn"),
            EventExtractor.TitlePlace(title: "westwind community barn", place: "westwind community barn")
        )
    }

    // MARK: - Area splitting only fires on a real "brand + area"

    func testVenueNameIsNeverCarvedIntoAPlaceAndAnInventedArea() {
        XCTAssertTrue(
            PlaceResolver.placeAreaSplits(from: "westwind community barn").isEmpty,
            "\"community barn\" is part of the venue name, not a town"
        )
        let plan = PlaceResolver.searchPlan(for: "westwind community barn")
        XCTAssertEqual(plan.fullPhrase, "westwind community barn")
        XCTAssertTrue(plan.areaCandidates.isEmpty)
        XCTAssertFalse(plan.prefersNamedArea)
        XCTAssertTrue(plan.isDistinctiveVenue)
    }

    func testBrandPlusAreaStillSplits() {
        XCTAssertEqual(
            PlaceMemory.brandAndRemainder(in: "mcdonalds menlo park")?.brand,
            "mcdonalds"
        )
        XCTAssertEqual(
            PlaceMemory.brandAndRemainder(in: "mcdonalds menlo park")?.remainder,
            "menlo park"
        )
        XCTAssertNil(PlaceMemory.brandAndRemainder(in: "westwind community barn"))
        XCTAssertNil(PlaceMemory.brandAndRemainder(in: "mcdonalds"))

        XCTAssertTrue(
            PlaceResolver.placeAreaSplits(from: "mcdonalds menlo park").isEmpty,
            "no chain list — a town after a name is still just the typed phrase"
        )
        XCTAssertFalse(
            PlaceResolver.searchPlan(for: "mcdonalds menlo park").prefersNamedArea,
            "only an explicit in/near/at names an area"
        )
        let inTown = PlaceResolver.placeAreaSplits(from: "mcdonalds in menlo park").first
        XCTAssertEqual(inTown?.place.lowercased(), "mcdonalds")
        XCTAssertEqual(inTown?.area.lowercased(), "menlo park")
        XCTAssertFalse(
            PlaceResolver.searchPlan(for: "mcdonalds").prefersNamedArea,
            "a bare chain name does not pin to a named area"
        )
        XCTAssertEqual(
            PlaceResolver.searchPlan(for: "mcdonalds").originPolicy(homeAddressIsSet: true),
            .home
        )
    }

    // MARK: - Falling back to shorter phrases when the split is ambiguous

    func testShorterPhrasesAreOnlyTriedWhenLeadingWordsCouldBeATitle() {
        XCTAssertEqual(
            PlaceResolver.resolutionPhrases(for: "westwind community barn"),
            ["westwind community barn"],
            "a three-word venue name must be searched whole and never shortened"
        )
        XCTAssertEqual(PlaceResolver.resolutionPhrases(for: "mcdonalds"), ["mcdonalds"])
        XCTAssertEqual(
            PlaceResolver.resolutionPhrases(for: "mcdonalds menlo park"),
            ["mcdonalds menlo park"],
            "a named area must never be dropped to reach a store near her house"
        )

        let ambiguous = PlaceResolver.resolutionPhrases(for: "annual gathering westwind community barn")
        XCTAssertEqual(ambiguous.first, "annual gathering westwind community barn")
        XCTAssertEqual(
            ambiguous.last,
            "westwind community barn",
            "the longest tail that could be the venue has to be reachable"
        )
    }

    // MARK: - Messy voice / OCR / typed input

    private func parsed(_ text: String, file: StaticString = #filePath, line: UInt = #line) -> DraftEvent {
        let drafts = EventExtractor.drafts(from: text)
        if let draft = drafts.first {
            return draft
        }
        XCTFail("no draft produced for \"\(text)\"", file: file, line: line)
        return EventExtractor.drafts(from: "dentist tomorrow at 2")[0]
    }

    func testMessyInputsSplitTitlePlaceAndTime() {
        PlaceMemory.resetForTests()
        defer { PlaceMemory.resetForTests() }

        let cases: [(text: String, title: String, place: String, hasTime: Bool)] = [
            ("riding lesson at westwind community barn tomorrow at 4", "riding lesson", "westwind community barn", true),
            ("riding west wind barn today at 10", "riding", "west wind barn", true),
            ("westwind community barn tomorrow at 4", "westwind community barn", "westwind community barn", true),
            ("horse show westwind community barn friday 9-11", "horse show", "westwind community barn", true),
            ("lunch mcdonalds menlo park 3", "lunch", "mcdonalds menlo park", true),
            ("dentist 2pm", "dentist", "dentist", true),
            ("meet at the barn friday 6", "meet", "barn", true),
            ("i have a dentist appointment tomorrow at 2 at stanford", "dentist appointment", "stanford", true),
            ("um so like riding lesson at westwind tomorrow at four", "riding lesson", "westwind", true),
            ("Riding, West wind barn", "Riding", "West wind barn", false),
            ("Riding, West wind barn tomorrow at 10", "Riding", "West wind barn", true)
        ]

        for item in cases {
            let draft = parsed(item.text)
            XCTAssertEqual(draft.title, item.title, "title for: \(item.text)")
            XCTAssertEqual(draft.location, item.place, "place for: \(item.text)")
            XCTAssertEqual(draft.hasTime, item.hasTime, "time flag for: \(item.text)")
            XCTAssertFalse(draft.title.localizedCaseInsensitiveContains("tomorrow"), item.text)
            XCTAssertFalse(draft.location.localizedCaseInsensitiveContains("tomorrow"), item.text)
            XCTAssertFalse(draft.location.localizedCaseInsensitiveContains("friday"), item.text)
            XCTAssertFalse(draft.location.localizedCaseInsensitiveContains("four"), "spoken time leaked into place: \(item.text)")
        }
    }

    func testSpokenFourIsFourOClock() {
        XCTAssertEqual(ClockTimeParser.parse("tomorrow at four")?.hour, 16)
        XCTAssertEqual(ClockTimeParser.parse("dentist 2pm")?.hour, 14)
        XCTAssertEqual(ClockTimeParser.parse("lunch mcdonalds menlo park 3")?.hour, 15)

        let draft = parsed("um so like riding lesson at westwind tomorrow at four")
        XCTAssertEqual(Calendar.current.component(.hour, from: draft.start), 16)
        XCTAssertTrue(draft.hasTime)
        XCTAssertTrue(draft.hasDate)
    }

    func testBarnNicknameUsesRememberedVenue() {
        PlaceMemory.resetForTests()
        defer { PlaceMemory.resetForTests() }

        PlaceMemory.remember(
            title: "riding lesson",
            location: "Westwind Community Barn · 27210 Altamont Rd",
            latitude: 37.3576,
            longitude: -122.1503
        )
        XCTAssertEqual(
            PlaceMemory.remembered(matchingPlaceQuery: "barn")?.location,
            "Westwind Community Barn · 27210 Altamont Rd"
        )

        let draft = parsed("meet at the barn friday 6")
        XCTAssertEqual(draft.title, "meet")
        XCTAssertEqual(draft.location, "Westwind Community Barn · 27210 Altamont Rd")
        XCTAssertTrue(draft.hasTime)
        XCTAssertTrue(draft.hasDate)
    }

    func testVenueNameIsSearchedWhole() {
        XCTAssertEqual(
            PlaceResolver.resolutionPhrases(for: "westwind community barn"),
            ["westwind community barn"],
            "a three-word venue name must still be searched whole"
        )
    }

    func testBrandInAreaIsNotSplitIntoABareCity() {
        let parsed = split("mcdonalds in menlo park today at 3")
        XCTAssertTrue(parsed.place.localizedCaseInsensitiveContains("mcdonalds"), parsed.place)
        XCTAssertTrue(parsed.place.localizedCaseInsensitiveContains("menlo"), parsed.place)
        XCTAssertFalse(
            parsed.place.localizedCaseInsensitiveContains("today"),
            "date leaked into the place: \(parsed.place)"
        )
    }

    func testAppointmentDetailsPortalKeepsExamTitleAndClinicAddressApart() {
        let text = """
        Appointment Details
        Annual Physical Exam
        Appointment Type Annual Physical Exam
        Date Tuesday, October 14, 2026
        Appointment Time 2:30 PM – 3:15 PM
        Location Peninsula Family Health
        Address 11800 Willow Road, Suite 240, Menlo Park, CA 94025
        """
        let parsed = split(text)
        XCTAssertEqual(parsed.title, "Annual Physical Exam")
        XCTAssertTrue(parsed.place.localizedCaseInsensitiveContains("Peninsula"), parsed.place)
        XCTAssertTrue(parsed.place.contains("11800"), parsed.place)
        XCTAssertFalse(parsed.place.localizedCaseInsensitiveContains("Alex"))
        XCTAssertFalse(parsed.title.localizedCaseInsensitiveContains("Details"))
        XCTAssertFalse(parsed.title.localizedCaseInsensitiveContains("11800"))
    }

    func testDentistLeftoverStaysTheLookupKeyWithoutMemory() {
        PlaceMemory.resetForTests()
        defer { PlaceMemory.resetForTests() }
        XCTAssertEqual(
            PlaceMemory.distinctiveAliases(from: "Westwind Community Barn · 27210 Altamont Rd").sorted(),
            ["barn", "westwind community barn"]
        )
        let parsed = split("dentist 2pm")
        XCTAssertEqual(parsed.title, "dentist")
        XCTAssertEqual(parsed.place, "dentist")
    }

    func testAddressLookupPrefersTheStreetAfterTheDot() {
        XCTAssertEqual(
            PlaceResolver.addressLookupCandidates(from: "McDonald's · 165 University Ave"),
            ["165 University Ave", "McDonald's · 165 University Ave", "McDonald's"]
        )
        XCTAssertEqual(
            PlaceResolver.addressLookupCandidates(from: "1 Apple Park Way, Cupertino, CA"),
            ["1 Apple Park Way, Cupertino, CA"]
        )
        XCTAssertTrue(PlaceResolver.isSpecificAddress("1 Apple Park Way, Cupertino, CA"))
        XCTAssertTrue(PlaceResolver.isSpecificAddress("McDonald's · 165 University Ave"))
        let snippet = PlaceResolver.addressInText(
            "Meet at 27210 Altamont Rd, Los Altos Hills before 9"
        )
        XCTAssertTrue(snippet?.contains("27210") == true, snippet ?? "nil")
        XCTAssertTrue(snippet?.localizedCaseInsensitiveContains("altamont") == true, snippet ?? "nil")
        XCTAssertTrue(PlaceResolver.isSpecificAddress("27210 Altamont Rd, Los Altos Hills"))
        XCTAssertEqual(
            PlaceResolver.addressLookupCandidates(
                from: "Westwind Community Barn · 2721O Altamont Rd"
            ),
            [
                "2721O Altamont Rd",
                "Westwind Community Barn · 2721O Altamont Rd",
                "Westwind Community Barn",
            ],
            "a garbled street must still leave the venue name to search"
        )
    }

    func testFailedHomeGeocodeIsNotCached() {
        XCTAssertFalse(PlaceResolver.shouldRememberHomePin(nil))
        XCTAssertTrue(
            PlaceResolver.shouldRememberHomePin(
                CLLocation(latitude: 37.3349, longitude: -122.0090)
            )
        )
    }

    func testGeocodeTriesLastKnownThenHomeAndNothingMadeUp() {
        let last = CLLocation(latitude: 51.5074, longitude: -0.1278)
        let home = CLLocation(latitude: 37.4419, longitude: -122.1430)
        let centers = PlaceResolver.geocodeRegionCenters(lastKnown: last, home: home)
        XCTAssertEqual(centers.count, 2)
        XCTAssertEqual(centers[0].coordinate.latitude, last.coordinate.latitude, accuracy: 0.0001)
        XCTAssertEqual(centers[1].coordinate.latitude, home.coordinate.latitude, accuracy: 0.0001)
        XCTAssertTrue(PlaceResolver.geocodeRegionCenters(lastKnown: nil, home: nil).isEmpty)
    }

    @MainActor
    func testTravelBackfillEstimatesNonScedraEventWithAPlace() async {
        let start = Date().addingTimeInterval(3_600)
        let end = start.addingTimeInterval(3_600)
        let item = TodayItem(
            id: "apple-calendar-dentist",
            title: "Dentist",
            start: start,
            end: end,
            isAllDay: false,
            location: "Stanford Hospital",
            notes: "Added in Apple Calendar",
            latitude: 37.43,
            longitude: -122.17
        )
        XCTAssertFalse(item.savedInfo.isScedraEvent, "no Scedra marker — still estimate")
        XCTAssertFalse(CalendarTravelBackfill.skipsMissingScedraIdentifier(item))
        XCTAssertTrue(CalendarTravelBackfill.shouldEstimate(item))
        XCTAssertEqual(CalendarTravelBackfill.destinationQuery(for: item), "Stanford Hospital")

        let origin = CLLocation(latitude: 37.4419, longitude: -122.1430)
        let canned = TravelEstimator.estimate(
            minutes: 18,
            mode: .drive,
            start: start,
            bufferMinutes: 5,
            returnMinutes: 19
        )
        var estimatorCalls = 0
        var written: TravelEstimate?
        await CalendarTravelBackfill.fill(
            item,
            origin: origin,
            fromHome: false,
            mode: .drive,
            bufferMinutes: 5,
            resolve: { _ in
                XCTFail("structured location is already a pin")
                return nil
            },
            estimate: { _, latitude, longitude, _, _, _, _, _ in
                estimatorCalls += 1
                XCTAssertEqual(latitude, 37.43, accuracy: 0.0001)
                XCTAssertEqual(longitude, -122.17, accuracy: 0.0001)
                return canned
            },
            write: { _, travel, _, _, _ in
                written = travel
            }
        )
        XCTAssertEqual(estimatorCalls, 1)
        XCTAssertEqual(written?.minutes, 18)
    }

    func testGenericPOIUsesCurrentPinWhenSearchFromIsCurrent() {
        XCTAssertEqual(
            PlaceResolver.originPolicy(
                for: "mcdonalds",
                homeAddressIsSet: true,
                searchFrom: .currentLocation,
                hasLocationPin: true
            ),
            .currentLocation
        )
        XCTAssertEqual(
            PlaceResolver.originPolicy(
                for: "mcdonalds",
                homeAddressIsSet: true,
                searchFrom: .home,
                hasLocationPin: true
            ),
            .home
        )
        XCTAssertEqual(
            PlaceResolver.originPolicy(
                for: "mcdonalds",
                homeAddressIsSet: true,
                searchFrom: .currentLocation,
                hasLocationPin: false
            ),
            .home,
            "no pin — Home-first for a generic POI"
        )
        XCTAssertEqual(
            PlaceResolver.originPolicy(
                for: "mcdonalds menlo park",
                homeAddressIsSet: true,
                searchFrom: .currentLocation,
                hasLocationPin: true
            ),
            .currentLocation,
            "a town after a name is still searched from her, not treated as a built-in area"
        )
    }

    private func hit(_ name: String, _ address: String = "", _ latitude: Double, _ longitude: Double) -> PlaceCandidate {
        PlaceCandidate(name: name, address: address, latitude: latitude, longitude: longitude)
    }

    func testPickerTakesTheNearestBranchOfTheNamedPlace() {
        let home = CLLocation(latitude: 37.4419, longitude: -122.1430)
        let picked = PlacePicker.pick(
            [
                hit("Jamba", "University Ave, Palo Alto", 37.4445, -122.1610),
                hit("Sidewalk Juice", "Market St, San Francisco", 37.7890, -122.4010),
                hit("Sidewalk Juice", "California Ave, Palo Alto", 37.4280, -122.1430),
            ],
            query: "sidewalk juice",
            anchors: [home]
        )
        XCTAssertEqual(picked?.address, "California Ave, Palo Alto")
    }

    func testPickerNeverSubstitutesADifferentBusiness() {
        let home = CLLocation(latitude: 37.4419, longitude: -122.1430)
        XCTAssertNil(
            PlacePicker.pick(
                [hit("Jamba", "University Ave", 37.4445, -122.1610), hit("Lululemon", "University Ave", 37.4450, -122.1600)],
                query: "sidewalk juice",
                anchors: [home]
            ),
            "no name match means no place — not the nearest juice bar"
        )
        let lulus = PlacePicker.pick(
            [hit("Lululemon", "University Ave", 37.4450, -122.1600), hit("Lulu's", "El Camino Real", 37.4300, -122.1300)],
            query: "lulus",
            anchors: [home]
        )
        XCTAssertEqual(lulus?.name, "Lulu's")
    }

    func testPickerRejectsAMatchTooFarAway() {
        let home = CLLocation(latitude: 37.4419, longitude: -122.1430)
        XCTAssertNil(
            PlacePicker.pick(
                [hit("Boba Guys", "Broadway, New York", 40.7200, -73.9900)],
                query: "boba guys",
                anchors: [home]
            )
        )
    }

    func testAKindOfPlaceIsLeftForHerToChoose() {
        let home = CLLocation(latitude: 37.4419, longitude: -122.1430)
        let hits = [
            hit("Philz Coffee", "Forest Ave", 37.4500, -122.1600),
            hit("Blue Bottle Coffee", "Hamilton Ave", 37.4425, -122.1435),
            hit("Coffee & More", "Redwood City", 37.4850, -122.2300),
        ]
        XCTAssertNil(
            PlacePicker.pick(hits, query: "coffee", anchors: [home]),
            "different businesses that share a word are a choice, not a guess"
        )
        let options = PlacePicker.ranked(hits, query: "coffee", anchors: [home], nearestFirst: true)
        XCTAssertEqual(options.count, 3)
        XCTAssertEqual(Set(options.map(\.hit.name)), Set(hits.map(\.name)))
    }

    func testChoicesDropDuplicatesAndPushStopsToTheEnd() {
        let home = CLLocation(latitude: 37.4419, longitude: -122.1430)
        var stop = hit("Starbucks", "University Ave", 37.4440, -122.1610)
        stop.isTransitOrParking = true
        let options = PlacePicker.ranked(
            [
                stop,
                hit("Starbucks", "151 University Ave", 37.4450, -122.1620),
                hit("Starbucks", "151 University Ave", 37.44502, -122.16201),
                hit("Starbucks", "2000 El Camino Real", 37.4280, -122.1420),
            ],
            query: "starbucks",
            anchors: [home]
        )
        XCTAssertEqual(options.count, 3)
        XCTAssertTrue(options.last?.hit.isTransitOrParking == true)
    }

    func testNamedVenueWinsOverCloserGenericPOI() {
        let home = CLLocation(latitude: 37.4419, longitude: -122.1430)
        let generic = hit("Los Altos Community Center", "1 Main St", 37.4419, -122.1430)
        let westwind = hit("Westwind Community Barn", "27210 Altamont Rd, Los Altos Hills", 37.3576, -122.1503)
        let picked = PlacePicker.pick([generic, westwind], query: "Westwind Community Barn", anchors: [home])
        XCTAssertEqual(picked?.name, "Westwind Community Barn")
        XCTAssertNil(
            PlacePicker.pick([generic], query: "Westwind Community Barn", anchors: [home]),
            "a nearby Community Center must not steal a named venue"
        )
    }

    func testPickerCasesSeenInLiveAppleMapsResults() {
        let home = CLLocation(latitude: 37.4444, longitude: -122.1600)
        func pick(_ hits: [PlaceCandidate], _ query: String) -> PlaceCandidate? {
            PlacePicker.pick(hits, query: query, anchors: [home])
        }
        XCTAssertEqual(
            pick([
                hit("Levi's", "660 Stanford Shopping Center, Palo Alto", 37.4430, -122.1710),
                hit("Stanford Shopping Center", "660 Stanford Shopping Center, Palo Alto", 37.4435, -122.1720),
            ], "stanford shopping center")?.name,
            "Stanford Shopping Center",
            "a store whose address is the mall is not the mall"
        )
        XCTAssertEqual(
            pick([
                hit("Stanford Stadium Express", "625 Nelson Rd", 37.4340, -122.1610),
                hit("Stanford Stadium", "625 Nelson Rd", 37.4345, -122.1612),
            ], "stanford stadium")?.name,
            "Stanford Stadium"
        )
        XCTAssertNil(pick([hit("Sizzling Lunch", "Foster City", 37.5590, -122.2700)], "lunch"))
        XCTAssertNil(pick([hit("Cavallo Point", "Sausalito", 37.8330, -122.4780)], "cava"))
        XCTAssertNil(pick([hit("Cava 22", "San Francisco", 37.7550, -122.4190)], "cava"), "one word inside a name 40 km away")
        XCTAssertEqual(pick([hit("Philz Coffee", "Forest Ave", 37.4430, -122.1590)], "philz")?.name, "Philz Coffee")
        XCTAssertEqual(
            pick([
                hit("Chick-fil-A Delivery", "Menlo Park", 37.4500, -122.1700),
                hit("Chick-fil-A", "El Camino Real, Palo Alto", 37.4300, -122.1400),
            ], "chick fil a")?.name,
            "Chick-fil-A"
        )
        var parking = hit("Stanford Shopping Center", "Parking Lot", 37.4436, -122.1650)
        parking.isTransitOrParking = true
        XCTAssertEqual(
            pick([parking, hit("Stanford Shopping Center", "660 Stanford Shopping Center", 37.4435, -122.1720)], "stanford shopping center")?.address,
            "660 Stanford Shopping Center",
            "a lot named after the place is not the place"
        )
        XCTAssertEqual(
            pick([hit("Sidewalk Juice", "San Mateo", 37.5400, -122.3000)], "sidwalk juice")?.name,
            "Sidewalk Juice",
            "one missing letter is still what she meant"
        )
    }

    func testAutocompleteSuggestionMustStillReadAsWhatSheTyped() {
        XCTAssertTrue(PlacePicker.resembles("Sidewalk Juice", typed: "sidwalk juice"))
        XCTAssertTrue(PlacePicker.resembles("Lulu's", typed: "lulus"))
        XCTAssertFalse(PlacePicker.resembles("Sam's Club", typed: "lunch with sam"))
    }

    func testLocationIntentKeepsAddressesAndNamedTowns() {
        let venueAndTown = LocationIntent.parse("Nobu Palo Alto")
        XCTAssertEqual(venueAndTown.destination.lowercased(), "nobu palo alto")
        XCTAssertNil(venueAndTown.statedArea, "a trailing town is confirmed by geocode, not a word list")
        let atTown = LocationIntent.parse("coffee in menlo park")
        XCTAssertEqual(atTown.destination.lowercased(), "coffee")
        XCTAssertEqual(atTown.statedArea?.lowercased(), "menlo park")
        XCTAssertFalse(atTown.isAddress)
        let street = LocationIntent.parse("123 Main Street, San Francisco")
        XCTAssertTrue(street.isAddress)
        XCTAssertNil(street.statedArea)
        let bare = LocationIntent.parse("Starbucks")
        XCTAssertNil(bare.statedArea)
        XCTAssertEqual(bare.destination.lowercased(), "starbucks")
    }

    func testNamedTownBeatsACloserWrongCity() {
        let menlo = CLLocation(latitude: 37.4529, longitude: -122.1817)
        var local = hit("Blue Bottle Coffee", "University Ave, Palo Alto", 37.4440, -122.1610)
        local.city = "Palo Alto"
        var requested = hit("Blue Bottle Coffee", "Santa Cruz Ave, Menlo Park", 37.4510, -122.1830)
        requested.city = "Menlo Park"
        let picked = PlacePicker.pick(
            [local, requested],
            query: "Blue Bottle in Menlo Park",
            anchors: [menlo],
            requiredArea: "Menlo Park"
        )
        XCTAssertEqual(picked?.city, "Menlo Park")
    }

    func testTwoNearbyBranchesStayAChoice() {
        let home = CLLocation(latitude: 37.4419, longitude: -122.1430)
        let decision = PlacePicker.decide(
            [
                hit("Subway", "Santa Cruz Ave, Menlo Park", 37.4515, -122.1850),
                hit("Subway", "Willow Rd, Menlo Park", 37.4520, -122.1700),
                hit("Subway", "Middlefield Rd, Palo Alto", 37.4360, -122.1280),
            ],
            query: "subway",
            anchors: [home]
        )
        XCTAssertNil(decision.best, "several local branches must not auto-pin")
        XCTAssertEqual(decision.confidence, .ambiguous)
        XCTAssertGreaterThanOrEqual(decision.ranked.count, 3)
    }

    func testRememberedWestwindReusesThePinWithoutMaps() throws {
        PlaceMemory.resetForTests()
        defer { PlaceMemory.resetForTests() }

        PlaceMemory.remember(
            title: "Westwind Community Barn",
            location: "Westwind Community Barn · 27210 Altamont Rd, Los Altos Hills",
            latitude: 37.3576,
            longitude: -122.1503
        )
        let remembered = PlaceMemory.remembered(matchingPlaceQuery: "Westwind Community Barn")
        XCTAssertEqual(remembered?.latitude, 37.3576)
        let place = PlaceResolver.resolvedPlace(fromRemembered: try XCTUnwrap(remembered))
        XCTAssertEqual(place?.caption, ScedraString("Remembered"))
        XCTAssertEqual(place?.latitude ?? 0, 37.3576, accuracy: 0.0001)
        XCTAssertTrue(place?.address.contains("27210") == true, place?.address ?? "")
    }

    func testNamedVenueDisplayNameWinsOverStreetNumber() {
        XCTAssertEqual(
            PlaceResolver.displayName(
                geocodedName: "27210 Altamont Rd",
                fallbackName: "Westwind Community Barn · 27210 Altamont Rd, Los Altos Hills"
            ),
            "Westwind Community Barn"
        )
        XCTAssertEqual(
            PlaceResolver.displayName(
                geocodedName: "27210 Altamont Rd",
                fallbackName: "westwind community barn"
            ),
            "westwind community barn"
        )
        XCTAssertEqual(
            PlaceResolver.displayName(
                geocodedName: "1 Apple Park Way",
                fallbackName: "1 Apple Park Way, Cupertino, CA"
            ),
            "1 Apple Park Way"
        )
    }

    func testGeocodedVenueWithStreetIsNotANamedArea() {
        XCTAssertFalse(
            PlaceResolver.looksLikeNamedArea(
                locality: "Los Altos Hills",
                subLocality: nil,
                name: "Westwind Community Barn",
                thoroughfare: "Altamont Rd",
                subThoroughfare: "27210",
                area: "westwind community barn"
            ),
            "a geocoded venue with a street is not a town — skipping it dropped the pin"
        )
        XCTAssertTrue(
            PlaceResolver.looksLikeNamedArea(
                locality: "Menlo Park",
                subLocality: nil,
                name: "Menlo Park",
                thoroughfare: nil,
                subThoroughfare: nil,
                area: "menlo park"
            )
        )
    }

    func testNamedAreaDoesNotAllowUnscopedHomeFallback() {
        XCTAssertFalse(
            PlaceResolver.searchPlan(for: "mcdonalds in menlo park").allowsUnscopedFallback,
            "an explicit area must not pick the store by Home"
        )
        XCTAssertTrue(PlaceResolver.searchPlan(for: "westwind community barn").allowsUnscopedFallback)
        XCTAssertTrue(PlaceResolver.searchPlan(for: "mcdonalds").allowsUnscopedFallback)
        XCTAssertTrue(
            PlaceResolver.searchPlan(for: "mcdonalds menlo park").allowsUnscopedFallback,
            "without in/near the phrase is just a name search"
        )
    }

    func testPinlessResolvedPlaceIsNotAUsableHit() {
        let pinless = ResolvedPlace(name: "School", address: "1 Main", latitude: nil, longitude: nil)
        XCTAssertFalse(pinless.hasUsablePin)
        let pinned = ResolvedPlace(
            name: "School",
            address: "1 Main",
            latitude: 37.44,
            longitude: -122.14
        )
        XCTAssertTrue(pinned.hasUsablePin)
    }

    func testPlaceMemoryDoesNotCacheAFailedPin() {
        PlaceMemory.resetForTests()
        defer { PlaceMemory.resetForTests() }
        PlaceMemory.remember(
            title: "dentist",
            location: "Stanford Hospital",
            latitude: nil,
            longitude: nil
        )
        XCTAssertNil(
            PlaceMemory.remembered(forTitle: "dentist"),
            "a failed pin must not be remembered so the next pass can ask Maps again"
        )
    }

    func testExistingAppleEventReadsStreetFromNotes() {
        let start = Date().addingTimeInterval(3_600)
        let item = TodayItem(
            id: "apple-physical",
            title: "Physical",
            start: start,
            end: start.addingTimeInterval(2_700),
            isAllDay: false,
            location: "Peninsula Family Health",
            notes: "Address 11800 Willow Road, Suite 240, Menlo Park, CA 94025",
            latitude: nil,
            longitude: nil
        )
        let query = CalendarTravelBackfill.destinationQuery(for: item)
        XCTAssertTrue(query?.localizedCaseInsensitiveContains("Peninsula") == true, query ?? "nil")
        XCTAssertTrue(query?.contains("11800") == true, query ?? "nil")
        XCTAssertTrue(CalendarTravelBackfill.needsTravelRetry(item), "missing pin must retry")
    }

}
