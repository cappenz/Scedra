import AVFoundation
import CoreLocation
import os
import SwiftUI
import UIKit

@Observable
final class Speaker {
    private let synthesizer = AVSpeechSynthesizer()

    func speak(_ text: String) {
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
        let utterance = AVSpeechUtterance(string: text)
        utterance.rate = 0.47
        synthesizer.speak(utterance)
    }
}

enum TravelState: Equatable {
    case idle
    case estimating
    case ready(TravelEstimate)
    /// Shown as plain text so the screen never hides a failure behind blank space.
    case unavailable(String)
}

/// Details that change which route Confirm is allowed to save.
struct ConfirmRouteSignature: Equatable {
    var place: String
    var latitude: Double?
    var longitude: Double?
    var arrival: Date
    var end: Date
    var mode: TravelMode
    var extraBefore: Int
    var extraAfter: Int
    var buffer: Int
    var placement: String
    var origin: String
}

enum ConfirmTravelChoice: Equatable {
    /// No place, or she explicitly chose to save with no travel time.
    case proceedWithout
    /// A Maps estimate that still matches the details she confirmed.
    case proceed(TravelEstimate)
    /// Do not save yet. She can retry or save without travel time.
    case ask(String)
}

/// What Confirm waits on before the spinner ends.
enum ConfirmWork: Equatable {
    case route
    case appointment
    case driveBlocks(Int)
    case refresh
    /// Full-day Maps rebuild. This is what made Confirm slower.
    case dayReconcile
}

enum ConfirmSchedule {
    static func steps(travelRequested: Bool, routeReady: Bool, driveBlockCount: Int) -> [ConfirmWork] {
        var steps: [ConfirmWork] = []
        if travelRequested && !routeReady {
            steps.append(.route)
        }
        steps.append(.appointment)
        if travelRequested, driveBlockCount > 0 {
            steps.append(.driveBlocks(driveBlockCount))
        }
        steps.append(.refresh)
        return steps
    }
}

struct ConfirmTimings: Equatable {
    var locationLookupMs = 0
    var routeCalculationMs = 0
    var routeReused = false
    var appointmentWriteMs = 0
    var driveWriteMs = 0
    var refreshAfterWriteMs = 0
    var spinnerAfterWriteMs = 0
}

/// Darkens while the finger is down, and stays dark if saving is still going.
/// The save itself is not delayed.
private struct ConfirmButtonStyle: ButtonStyle {
    var isSaving: Bool

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed || isSaving
        configuration.label
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .background(ScedraTheme.purple, in: Capsule())
            .overlay {
                Capsule().fill(Color.black.opacity(pressed ? 0.22 : 0))
            }
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
    }
}

/// Confirm's travel decision. A missing or stale route never becomes a save.
enum ConfirmTravelGate {
    static let waitLimit = Duration.seconds(6)

    static func choose(
        needsTravel: Bool,
        allowMissing: Bool,
        estimate: TravelEstimate?,
        estimateMatches: Bool,
        failure: String?,
        stillWorking: Bool,
        timedOut: Bool
    ) -> ConfirmTravelChoice? {
        if !needsTravel || allowMissing { return .proceedWithout }
        if let estimate, estimateMatches, DriveChainLogic.isPlausibleMapsMinutes(estimate.minutes) {
            return .proceed(estimate)
        }
        if stillWorking && !timedOut { return nil }
        return .ask(failure ?? ScedraString("Maps didn’t return a travel time."))
    }
}

struct ReviewView: View {
    @Binding var drafts: [DraftEvent]
    var calendar: CalendarStore
    var onFinished: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(OnboardingGuide.self) private var onboarding
    @AppStorage(UserProfile.homeGapKey) private var homeGap = UserProfile.defaultHomeGapMinutes
    @AppStorage(UserProfile.searchFromKey) private var searchFromRaw = PlaceSearchFrom.currentLocation.rawValue
    @AppStorage(UserProfile.driveTimePlacementKey) private var driveTimePlacementRaw = DriveTimePlacement.separateEvent.rawValue
    @State private var index = 0
    @State private var errorMessage: String?
    @State private var isSaving = false
    @State private var saveStatus = ""
    @State private var travelPrompt: String?
    @State private var savedEventID: String?
    @State private var confirmTask: Task<Void, Never>?
    @State private var travelRouteSignature: ConfirmRouteSignature?
    @State private var travelGeneration = 0
    @State private var travelInFlight = false
    @State private var locationLookupMs = 0
    @State private var routeCalculationMs = 0
    @State private var showOriginal = false
    @State private var speaker = Speaker()
    @State private var placeResolver = PlaceResolver()
    @State private var isResolvingLocation = false
    @State private var locationNote: String?
    @State private var placeOptions: [PlaceOption] = []
    @State private var showsPlaceOptions = false
    @State private var isLoadingPlaceOptions = false
    @State private var resolveTask: Task<Void, Never>?
    @State private var conflicts: [CalendarConflict] = []
    @State private var travel: TravelState = .idle
    @State private var travelTask: Task<Void, Never>?
    @State private var nearbyTransitLine: String?
    @FocusState private var focusedField: ReviewField?
    @State private var startText = ""
    @State private var endText = ""
    @State private var extraBeforeText = "0"
    @State private var extraAfterText = "0"
    @State private var didApplyDefaultTravelMode: Set<UUID> = []

    private enum ReviewField: Hashable {
        case title, start, end, extraBefore, extraAfter, location
    }

    var body: some View {
        @Bindable var onboarding = onboarding
        ZStack {
            ScedraTheme.background.ignoresSafeArea(edges: .top)

            if drafts.indices.contains(index) {
                // Draft first, then one-line notice cards in this same scroll —
                // not a modal, not sticky, and Confirm stays in the footer.
                ScrollView(.vertical, showsIndicators: true) {
                    VStack(alignment: .leading, spacing: 16) {
                        if drafts.count > 1 {
                            Text("\(index + 1) of \(drafts.count)")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(ScedraTheme.purple)
                        }

                        reviewCard
                        conflictCard
                        homeGapCard
                        extraTimeRow
                        actionRow
                    }
                    .padding(20)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollDisabled(false)
                .scrollDismissesKeyboard(.immediately)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .allowsHitTesting(!isSaving)
            }
        }
        .scedraDismissesKeyboard($focusedField)
        .scedraUsesSelectedTheme()
        .navigationTitle("Review")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.automatic, for: .navigationBar)
        .toolbar(.hidden, for: .tabBar)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            confirmFooter
        }
        .interactiveDismissDisabled(isSaving)
        .navigationBarBackButtonHidden(isSaving)
        .sheet(isPresented: $showOriginal) {
            originalSheet
        }
        .onAppear {
            syncTypedFields(force: true)
        }
        .onChange(of: focusedField) { oldValue, _ in
            _ = commitField(oldValue)
        }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") {
                    dismissKeyboard()
                }
            }
        }
        .task(id: index) {
            syncTypedFields(force: true)
            applyDefaultTravelModeIfNeeded()
            locationNote = nil
            resetPlaceOptions()
            resolveTask?.cancel()
            travelTask?.cancel()
            travel = TravelEstimator.shouldEstimate(for: drafts[index])
                ? .estimating
                : .unavailable(TravelEstimator.noLocationMessage)
            let task = Task {
                await resolveCurrentPlace()
            }
            resolveTask = task
            await task.value
        }
        .task(id: conflictSignature) {
            refreshConflicts()
            scheduleTravelEstimate()
        }
        .onDisappear {
            resolveTask?.cancel()
            travelTask?.cancel()
        }
    }

    @ViewBuilder
    private var locationResolutionRow: some View {
        if isResolvingLocation {
            HStack(spacing: 8) {
                ProgressView()
                    .tint(ScedraTheme.purple)
                Text(findingPlaceLabel)
            }
            .font(.caption)
            .foregroundStyle(ScedraTheme.purple)
        } else if let resolved = current.resolvedLocation, !resolved.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(resolved)
                        .font(.body.weight(.medium))
                        .foregroundStyle(ScedraTheme.deepPurple)
                    Text(current.resolvedCaption ?? ScedraString("Nearby match"))
                        .font(.caption)
                        .foregroundStyle(ScedraTheme.purple)
                }
                if showsPlaceOptions {
                    placeOptionList(excluding: resolved)
                } else if !current.location.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Button(ScedraString("Not this one?")) {
                        Task { await revealPlaceOptions() }
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(ScedraTheme.purple)
                    .buttonStyle(.plain)
                }
            }
        } else if showsPlaceOptions, !placeOptions.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text(ScedraString("Which one did you mean?"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(ScedraTheme.purple)
                placeOptionList(excluding: nil)
                Text(ScedraString("Not listed? Add a street or town to the location."))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        } else if let locationNote {
            Text(locationNote)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func placeOptionList(excluding displayLine: String?) -> some View {
        let choices = placeOptions.filter { $0.place.displayLine != displayLine }
        if isLoadingPlaceOptions {
            ProgressView()
                .tint(ScedraTheme.purple)
        } else if choices.isEmpty {
            Text(ScedraString("No other matches nearby — add a street or town to the location."))
                .font(.caption)
                .foregroundStyle(.secondary)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(choices) { option in
                    Button {
                        choosePlace(option)
                    } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(option.place.name)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(ScedraTheme.deepPurple)
                                if !option.place.address.isEmpty {
                                    Text(option.place.address)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                            Spacer(minLength: 4)
                            if let meters = option.meters {
                                Text(distanceLabel(meters))
                                    .font(.caption)
                                    .foregroundStyle(ScedraTheme.purple)
                            }
                        }
                        .padding(.vertical, 6)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if option.id != choices.last?.id {
                        Divider()
                    }
                }
            }
            .padding(.horizontal, 10)
            .background(ScedraTheme.blush, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    private func distanceLabel(_ meters: CLLocationDistance) -> String {
        Measurement(value: meters, unit: UnitLength.meters)
            .formatted(.measurement(width: .abbreviated, usage: .road, numberFormatStyle: .number.precision(.fractionLength(0...1))))
    }

    private func resetPlaceOptions() {
        placeOptions = []
        showsPlaceOptions = false
        isLoadingPlaceOptions = false
    }

    /// The first lookup's runner-ups when there are some; otherwise a fresh search
    /// that skips the remembered pick so she sees real alternatives.
    private func revealPlaceOptions() async {
        guard drafts.indices.contains(index) else { return }
        let query = drafts[index].location.trimmingCharacters(in: .whitespacesAndNewlines)
        let shown = current.resolvedLocation
        showsPlaceOptions = true
        guard !placeOptions.contains(where: { $0.place.displayLine != shown }) else { return }
        isLoadingPlaceOptions = true
        let fresh = await placeResolver.lookup(query, ignoringMemory: true)
        guard drafts.indices.contains(index),
              drafts[index].location.trimmingCharacters(in: .whitespacesAndNewlines) == query else { return }
        placeOptions = fresh.options
        isLoadingPlaceOptions = false
        if !placeOptions.isEmpty {
            AnalyticsManager.locationOptionsPresented(count: placeOptions.count)
        }
    }

    private func choosePlace(_ option: PlaceOption) {
        guard drafts.indices.contains(index), option.place.hasUsablePin else { return }
        let query = drafts[index].location.trimmingCharacters(in: .whitespacesAndNewlines)
        var place = option.place
        place.caption = ScedraString("Your pick")
        drafts[index].applyResolvedPlace(place)
        if !query.isEmpty {
            placeResolver.rememberChoice(option.place, for: query)
        }
        showsPlaceOptions = false
        locationNote = nil
        AnalyticsManager.locationOptionSelected()
        travelTask?.cancel()
        travel = .estimating
        refreshConflicts()
        scheduleTravelEstimate()
    }

    /// Always visible when there is a start: good Maps minutes, loading, or a warning.
    /// Never a guessed number — no drive is better than a bad drive.
    @ViewBuilder
    private var travelRow: some View {
        if showsDriveSection {
            switch travel {
            case .idle:
                driveStatus(
                    TravelEstimator.noLocationMessage,
                    systemImage: "exclamationmark.triangle",
                    spinning: false
                )
            case .estimating:
                driveStatus(
                    TravelEstimator.loadingMessage(for: current.travelMode),
                    systemImage: nil,
                    spinning: true
                )
            case .ready(let estimate):
                VStack(alignment: .leading, spacing: 2) {
                    Label(
                        TravelEstimator.line(for: estimate),
                        systemImage: travelIcon(estimate.fellBackToDriving ? .drive : estimate.mode)
                    )
                        .font(.caption.weight(.medium))
                        .foregroundStyle(ScedraTheme.purple)
                    if let note = TravelEstimator.note(for: estimate) {
                        Text(note)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            case .unavailable(let reason):
                driveStatus(
                    reason,
                    systemImage: "exclamationmark.triangle",
                    spinning: false
                )
            }
            if let nearbyTransitLine {
                Text(nearbyTransitLine)
                    .font(.caption)
                    .foregroundStyle(ScedraTheme.purple)
            }
        }
    }

    private var showsDriveSection: Bool {
        guard drafts.indices.contains(index) else { return false }
        return drafts[index].hasDisplayedDateAndTime
    }

    @ViewBuilder
    private func driveStatus(_ text: String, systemImage: String?, spinning: Bool) -> some View {
        HStack(spacing: 8) {
            if spinning {
                ProgressView()
                    .tint(ScedraTheme.purple)
            } else if let systemImage {
                Image(systemName: systemImage)
            }
            Text(text)
        }
        .font(.caption.weight(.medium))
        .foregroundStyle(spinning ? ScedraTheme.purple : .secondary)
    }

    /// Sticky Confirm + error, kept above the home indicator (tab bar is hidden on Review).
    private var confirmFooter: some View {
        VStack(alignment: .leading, spacing: 10) {
            if onboarding.eventWalkthrough == .review {
                HStack {
                    Spacer(minLength: 8)
                    OnboardingCoachSkipChip {
                        onboarding.skipEventWalkthrough()
                    }
                }
            }

            if let errorMessage {
                Text(errorMessage)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let travelPrompt, !isSaving {
                Text(travelPrompt)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            Button(action: primaryConfirmAction) {
                Group {
                    if isSaving {
                        HStack(spacing: 10) {
                            ProgressView()
                                .controlSize(.small)
                                .tint(.white)
                            Text(saveStatus)
                                .font(.headline)
                        }
                    } else {
                        Text(confirmButtonTitle)
                            .font(.headline)
                    }
                }
            }
            .buttonStyle(ConfirmButtonStyle(isSaving: isSaving))
            .foregroundStyle(.white)
            .allowsHitTesting(!isSaving)
            .accessibilityLabel(isSaving ? saveStatus : confirmButtonTitle)
            .onboardingCoachPulse(
                isActive: onboarding.eventWalkthrough == .review && !isSaving,
                showsArrow: true,
                arrowSize: 16
            )
            if travelPrompt != nil && !isSaving {
                Button(ScedraString("Save without travel time")) {
                    confirm(allowMissingTravel: true)
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(ScedraTheme.purple)
                .frame(maxWidth: .infinity)
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity)
        .background {
            ScedraTheme.background
                .ignoresSafeArea(edges: .bottom)
        }
    }

    private func travelIcon(_ mode: TravelMode) -> String {
        switch mode {
        case .drive: "car.fill"
        case .transit: "tram.fill"
        case .walk: "figure.walk"
        }
    }

    private var current: DraftEvent {
        drafts[index]
    }

    private var conflictSignature: String {
        guard drafts.indices.contains(index) else { return "" }
        let draft = drafts[index]
        return "\(index)-\(draft.start.timeIntervalSince1970)-\(draft.end.timeIntervalSince1970)-\(draft.arrivalTarget.timeIntervalSince1970)-\(draft.extraBeforeMinutes)-\(draft.extraAfterMinutes)-\(draft.locationToSave)-\(draft.locationLatitude ?? 0)-\(draft.locationLongitude ?? 0)-\(draft.travelMode.rawValue)-\(searchFromRaw)-\(driveTimePlacementRaw)"
    }

    private var findingPlaceLabel: String {
        let query = current.location.trimmingCharacters(in: .whitespacesAndNewlines)
        if PlaceResolver.placeAreaSplits(from: query).isEmpty {
            return ScedraString("Finding nearby…")
        }
        return ScedraString("Finding in that area…")
    }

    private var reviewCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            TextField("Title", text: titleBinding)
                .font(.system(size: 28, weight: .regular, design: .serif))
                .foregroundStyle(ScedraTheme.deepPurple)
                .focused($focusedField, equals: .title)
                .submitLabel(.done)
                .onSubmit { dismissKeyboard() }

            DatePicker("Date", selection: dateBinding, displayedComponents: .date)
                .tint(ScedraTheme.purple)

            HStack(alignment: .top, spacing: 12) {
                typedTimeField("Start", text: $startText, field: .start, prompt: "2:30 PM")
                typedTimeField("End", text: $endText, field: .end, prompt: "3:30 PM")
            }
            if current.durationAssumed {
                Text("Duration assumed")
                    .font(.caption)
                    .foregroundStyle(ScedraTheme.purple)
            }
            if current.hasDisplayedDateAndTime, !current.hasDate || !current.hasTime {
                Text("Date and time filled from now — change if needed.")
                    .font(.caption)
                    .foregroundStyle(ScedraTheme.purple)
            }

            TextField("Location", text: locationBinding, prompt: Text("Location (optional)"))
                .textFieldStyle(.plain)
                .focused($focusedField, equals: .location)
                .submitLabel(.done)
                .onSubmit { dismissKeyboard() }
                .padding(10)
                .background(ScedraTheme.blush, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            locationResolutionRow
            SearchFromToggle(origin: searchFromBinding)
            if showsDriveSection {
                AppointmentTravelModeToggle(mode: travelModeBinding)
            }
            travelRow
            navigateRow

            VStack(alignment: .leading, spacing: 2) {
                Text(windowLabel)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                calendarBlockRow
            }
        }
        .scedraCard()
    }

    private var extraTimeRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Extra time")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(ScedraTheme.deepPurple)

            extraMinutesField("Before", text: $extraBeforeText, field: .extraBefore)
            extraMinutesField("After", text: $extraAfterText, field: .extraAfter)
        }
        .scedraCard()
    }

    private func typedTimeField(
        _ title: LocalizedStringKey,
        text: Binding<String>,
        field: ReviewField,
        prompt: LocalizedStringKey
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(ScedraTheme.purple)
            TextField(title, text: text, prompt: Text(prompt))
                .textFieldStyle(.plain)
                .keyboardType(.numbersAndPunctuation)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($focusedField, equals: field)
                .submitLabel(.done)
                .onSubmit { dismissKeyboard() }
                .padding(10)
                .background(ScedraTheme.blush, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .accessibilityLabel("\(title) time")
        }
    }

    private func extraMinutesField(_ title: LocalizedStringKey, text: Binding<String>, field: ReviewField) -> some View {
        HStack {
            Text(title)
                .font(.body.weight(.medium))
            Spacer()
            TextField("0", text: text)
                .textFieldStyle(.plain)
                .keyboardType(.numbersAndPunctuation)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .multilineTextAlignment(.trailing)
                .focused($focusedField, equals: field)
                .submitLabel(.done)
                .onSubmit { dismissKeyboard() }
                .padding(10)
                .frame(width: 88)
                .background(ScedraTheme.blush, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .accessibilityLabel(Text("Extra time \(title)"))
            Text("min")
                .font(.caption)
                .foregroundStyle(ScedraTheme.purple)
        }
    }

    @ViewBuilder
    private var homeGapCard: some View {
        HomeGapSection(
            stops: homeGapStops,
            involving: drafts.indices.contains(index) ? [drafts[index].id.uuidString] : [],
            hidesLivedConflicts: !conflicts.isEmpty
        )
    }

    /// Day's timed events plus this draft, so Review can see the stop next door.
    private var homeGapStops: [HomeGapStop] {
        guard drafts.indices.contains(index) else { return [] }
        let draft = drafts[index]
        _ = calendar.today
        _ = calendar.selectedDayEvents
        var stops = calendar.events(on: draft.start)
            .filter { !$0.isAllDay }
            .map { $0.asHomeGapStop() }
        stops.append(draft.asHomeGapStop())
        return stops
    }

    @ViewBuilder
    private var navigateRow: some View {
        if let latitude = current.locationLatitude, let longitude = current.locationLongitude {
            NavigateRow(
                latitude: latitude,
                longitude: longitude,
                name: current.locationToSave.isEmpty ? current.calendarTitle : current.locationToSave,
                leaveNow: isLeaveNow,
                mode: current.travelMode
            )
        }
    }

    private var isLeaveNow: Bool {
        if case .ready(let estimate) = travel {
            return Date() >= estimate.leaveBy
        }
        return false
    }

    /// Inline banner in the same scroll as the draft. Confirm stays in the footer;
    /// the card starts as one line so it cannot eat the page.
    @ViewBuilder
    private var conflictCard: some View {
        if calendar.access == .writeOnly, current.hasDisplayedDateAndTime {
            CollapsibleNoticeCard(headline: ScedraString("Conflict"), accent: ScedraTheme.conflict) {
                Text("Grant full Calendar access to check overlaps. Events won’t move.")
                    .font(.subheadline)
                    .foregroundStyle(ScedraTheme.deepPurple)
            }
            .id("write-only-\(index)")
        } else if !conflicts.isEmpty {
            CollapsibleNoticeCard(headline: ScedraString("Conflict"), accent: ScedraTheme.conflict) {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(conflicts) { conflict in
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Overlaps \(conflict.title)")
                                .font(.system(size: 20, weight: .regular, design: .serif))
                                .foregroundStyle(ScedraTheme.deepPurple)
                            Text(conflictTime(conflict))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                    if calendarBlock.isPadded {
                        Text("Includes drive. Appointment is \(TravelEstimator.appointmentWindow(from: current.start, to: current.end)).")
                            .font(.caption)
                            .foregroundStyle(ScedraTheme.deepPurple)
                    }
                    Text("Won’t move that event. Confirm still saves this.")
                        .font(.caption)
                        .foregroundStyle(ScedraTheme.purple)
                }
            }
            .id(conflictSignature)
        }
    }

    @ViewBuilder
    private var originalSheet: some View {
        NavigationStack {
            Group {
                switch ReviewOriginal.presentation(for: current) {
                case .photo(let url):
                    originalPhoto(url)
                case .text(let text):
                    originalText(text)
                }
            }
            .background(ScedraTheme.blush.ignoresSafeArea())
            .navigationTitle("Original")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { showOriginal = false }
                }
            }
        }
        .presentationDetents(
            {
                if case .photo = ReviewOriginal.presentation(for: current) { return [.large] }
                return [.medium, .large]
            }()
        )
    }

    private func originalPhoto(_ url: URL) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let image = OriginalImageStore.image(at: url) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: .infinity)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .accessibilityLabel("Original photo")
                }
                if !current.sourceText.isEmpty {
                    DisclosureGroup("Read text") {
                        Text(current.sourceText)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, 8)
                    }
                    .foregroundStyle(ScedraTheme.deepPurple)
                }
            }
            .padding(20)
        }
    }

    private func originalText(_ text: String) -> some View {
        ScrollView {
            Text(text)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
        }
    }

    private var actionRow: some View {
        HStack(spacing: 12) {
            Button {
                speaker.speak(spokenSummary)
            } label: {
                Label("Hear", systemImage: "speaker.wave.2.fill")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(ScedraTheme.lavender, in: Capsule())
                    .foregroundStyle(ScedraTheme.deepPurple)
            }
            .buttonStyle(.plain)

            Button {
                showOriginal = true
            } label: {
                Label(
                    "View original",
                    systemImage: {
                        if case .photo = ReviewOriginal.presentation(for: current) { return "photo" }
                        return "doc.text"
                    }()
                )
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(ScedraTheme.lavender, in: Capsule())
                    .foregroundStyle(ScedraTheme.deepPurple)
            }
            .buttonStyle(.plain)
        }
    }

    private var titleBinding: Binding<String> {
        Binding(
            get: { drafts[index].title },
            set: { drafts[index].title = $0 }
        )
    }

    private var travelModeBinding: Binding<TravelMode> {
        Binding(
            get: { drafts[index].travelMode },
            set: { newValue in
                guard drafts.indices.contains(index) else { return }
                drafts[index].travelMode = newValue
                scheduleTravelEstimate()
            }
        )
    }

    private var searchFromBinding: Binding<PlaceSearchFrom> {
        Binding(
            get: { PlaceSearchFrom(rawValue: searchFromRaw) ?? .currentLocation },
            set: { newValue in
                let previous = PlaceSearchFrom(rawValue: searchFromRaw) ?? .currentLocation
                searchFromRaw = newValue.rawValue
                guard previous != newValue, drafts.indices.contains(index) else { return }
                drafts[index].clearResolvedPlace()
                locationNote = nil
                resetPlaceOptions()
                resolveTask?.cancel()
                travelTask?.cancel()
                travel = TravelEstimator.shouldEstimate(for: drafts[index])
                    ? .estimating
                    : .unavailable(TravelEstimator.noLocationMessage)
                let task = Task {
                    await resolveCurrentPlace()
                    scheduleTravelEstimate()
                }
                resolveTask = task
            }
        )
    }

    private func applyDefaultTravelModeIfNeeded() {
        guard drafts.indices.contains(index) else { return }
        let id = drafts[index].id
        guard didApplyDefaultTravelMode.insert(id).inserted else { return }
        drafts[index].travelMode = TravelMode.appointmentDefault()
    }

    private var locationBinding: Binding<String> {
        Binding(
            get: { drafts[index].location },
            set: { newValue in
                drafts[index].location = newValue
                drafts[index].clearResolvedPlace()
                locationNote = nil
                resetPlaceOptions()
                scheduleResolve()
            }
        )
    }

    private func formatClock(_ date: Date) -> String {
        date.scedraDisplay(date: .omitted, time: .shortened)
    }

    private func syncTypedFields(force: Bool) {
        guard drafts.indices.contains(index) else { return }
        let draft = drafts[index]
        if force || focusedField != .start {
            startText = formatClock(draft.start)
        }
        if force || focusedField != .end {
            endText = formatClock(draft.end)
        }
        if force || focusedField != .extraBefore {
            extraBeforeText = String(draft.extraBeforeMinutes)
        }
        if force || focusedField != .extraAfter {
            extraAfterText = String(draft.extraAfterMinutes)
        }
    }

    private func dismissKeyboard() {
        _ = commitTypedFields()
        focusedField = nil
        ScedraKeyboard.resign()
        syncTypedFields(force: true)
    }

    /// Applies whatever she typed. Unchanged canonical text is left alone so Confirm
    /// does not have to re-parse a locale-formatted clock.
    @discardableResult
    private func commitTypedFields() -> Bool {
        guard drafts.indices.contains(index) else { return false }
        var ok = true
        var extraChanged = false
        var appliedWindow = false

        let startCanonical = formatClock(drafts[index].start)
        if !ReviewTimeTyping.normalize(startText).isEmpty,
           !ReviewTimeTyping.clocksMatch(startText, formatted: startCanonical) {
            if let parsed = ReviewTimeTyping.parseAppointment(startText) {
                drafts[index].applyTypedAppointment(parsed, asEnd: false)
                if case .window = parsed { appliedWindow = true }
            } else {
                ok = false
            }
        }

        let endCanonical = formatClock(drafts[index].end)
        if !appliedWindow,
           !ReviewTimeTyping.normalize(endText).isEmpty,
           !ReviewTimeTyping.clocksMatch(endText, formatted: endCanonical) {
            if !drafts[index].applyTypedEnd(endText) {
                ok = false
            }
        }

        let beforeWas = drafts[index].extraBeforeMinutes
        if !ReviewTimeTyping.clocksMatch(extraBeforeText, formatted: String(beforeWas)) {
            if drafts[index].applyTypedExtraBefore(extraBeforeText) {
                extraChanged = extraChanged || drafts[index].extraBeforeMinutes != beforeWas
            } else {
                ok = false
            }
        }

        let afterWas = drafts[index].extraAfterMinutes
        if !ReviewTimeTyping.clocksMatch(extraAfterText, formatted: String(afterWas)) {
            if drafts[index].applyTypedExtraAfter(extraAfterText) {
                extraChanged = extraChanged || drafts[index].extraAfterMinutes != afterWas
            } else {
                ok = false
            }
        }

        if extraChanged {
            applyExtraToReadyTravel()
        }
        if ok {
            syncTypedFields(force: false)
        }
        return ok
    }

    @discardableResult
    private func commitField(_ field: ReviewField?) -> Bool {
        guard let field, drafts.indices.contains(index) else { return true }
        switch field {
        case .title, .location:
            return true
        case .start:
            if ReviewTimeTyping.normalize(startText).isEmpty
                || ReviewTimeTyping.clocksMatch(startText, formatted: formatClock(drafts[index].start)) {
                return true
            }
            guard drafts[index].applyTypedStart(startText) else { return false }
        case .end:
            if ReviewTimeTyping.normalize(endText).isEmpty
                || ReviewTimeTyping.clocksMatch(endText, formatted: formatClock(drafts[index].end)) {
                return true
            }
            guard drafts[index].applyTypedEnd(endText) else { return false }
        case .extraBefore:
            let was = drafts[index].extraBeforeMinutes
            if ReviewTimeTyping.clocksMatch(extraBeforeText, formatted: String(was)) {
                return true
            }
            guard drafts[index].applyTypedExtraBefore(extraBeforeText) else { return false }
            if drafts[index].extraBeforeMinutes != was {
                applyExtraToReadyTravel()
            }
        case .extraAfter:
            let was = drafts[index].extraAfterMinutes
            if ReviewTimeTyping.clocksMatch(extraAfterText, formatted: String(was)) {
                return true
            }
            guard drafts[index].applyTypedExtraAfter(extraAfterText) else { return false }
            if drafts[index].extraAfterMinutes != was {
                applyExtraToReadyTravel()
            }
        }
        syncTypedFields(force: false)
        return true
    }

    /// Extra time is not Maps time — reuse the last route and only refresh leave-by / padding.
    private func applyExtraToReadyTravel() {
        if case .ready(let estimate) = travel, drafts.indices.contains(index) {
            let draft = drafts[index]
            travel = .ready(
                TravelEstimator.estimate(
                    minutes: estimate.minutes,
                    mode: estimate.mode,
                    start: draft.arrivalTarget,
                    bufferMinutes: estimate.bufferMinutes,
                    fellBackToDriving: estimate.fellBackToDriving,
                    returnMinutes: estimate.returnMinutes,
                    fromHome: estimate.fromHome,
                    extraBeforeMinutes: draft.extraBeforeMinutes,
                    extraAfterMinutes: draft.extraAfterMinutes
                )
            )
        }
        refreshConflicts()
    }

    private var dateBinding: Binding<Date> {
        Binding(
            get: { drafts[index].start },
            set: { newValue in
                let calendar = Calendar.current
                let time = calendar.dateComponents([.hour, .minute], from: drafts[index].start)
                let updated = calendar.date(
                    bySettingHour: time.hour ?? 0,
                    minute: time.minute ?? 0,
                    second: 0,
                    of: newValue
                ) ?? newValue
                if let arrive = drafts[index].arriveBy {
                    let lead = drafts[index].start.timeIntervalSince(arrive)
                    drafts[index].arriveBy = updated.addingTimeInterval(-lead)
                }
                drafts[index].start = updated
                drafts[index].hasDate = true
            }
        )
    }

    private var durationLabel: String {
        extraMinutesLabel(current.durationMinutes)
    }

    private func extraMinutesLabel(_ minutes: Int) -> String {
        if minutes % 60 == 0 {
            let hours = minutes / 60
            if hours == 0 { return ScedraString("0 min") }
            return hours == 1 ? ScedraString("1 hr") : ScedraString("\(hours) hr")
        }
        if minutes > 60 {
            return ScedraString("\(minutes / 60) hr \(minutes % 60) min")
        }
        return ScedraString("\(minutes) min")
    }

    private var windowLabel: String {
        let start = current.start.scedraDisplay(date: .abbreviated, time: .shortened)
        let end = current.end.scedraDisplay(date: .omitted, time: .shortened)
        return "\(start) – \(end)"
    }

    /// The estimate Confirm will write when it still matches the details on screen.
    private var readyTravel: TravelEstimate? {
        guard case .ready(let estimate) = travel,
              DriveChainLogic.isPlausibleMapsMinutes(estimate.minutes)
        else { return nil }
        return estimate
    }

    /// What goes on the calendar: padded appointment, or official times plus a drive event.
    private var calendarBlock: TravelEstimator.CalendarBlock {
        let plan = driveTimePlan
        return TravelEstimator.CalendarBlock(
            start: plan.appointmentStart,
            end: plan.appointmentEnd,
            isPadded: plan.isAppointmentPadded
        )
    }

    private var driveTimePlan: DriveTimePlan {
        DriveTimeLogic.plan(
            officialStart: current.arrivalTarget,
            officialEnd: current.end,
            travel: readyTravel,
            extraBeforeMinutes: current.extraBeforeMinutes,
            extraAfterMinutes: current.extraAfterMinutes,
            place: current.locationToSave,
            appointmentTitle: current.calendarTitle,
            placement: DriveTimePlacement(rawValue: driveTimePlacementRaw) ?? .separateEvent,
            neighbors: neighborsForCurrent
        )
    }

    private func drivePlan(for draft: DraftEvent, travel: TravelEstimate?) -> DriveTimePlan {
        let start = draft.arrivalTarget
        let candidates = (calendar.today + calendar.selectedDayEvents)
            .filter { !$0.isAllDay && !$0.isDriveEvent }
            .sorted { $0.officialStart < $1.officialStart }
        let previous = candidates.last { $0.officialStart < start }
        let next = candidates.first { $0.officialStart > start }
        let homeLabel = (UserDefaults.standard.string(forKey: PlaceResolver.homeAddressKey) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let neighbors = DriveTimeLogic.neighborsForExistingReturn(
            previousPlace: previous?.placeLabel,
            homeIsSet: PlaceResolver.isHomeAddressSet,
            homeLabel: homeLabel,
            nextPlace: next?.placeLabel,
            travel: travel
        )
        return DriveTimeLogic.plan(
            officialStart: draft.arrivalTarget,
            officialEnd: draft.end,
            travel: travel,
            extraBeforeMinutes: draft.extraBeforeMinutes,
            extraAfterMinutes: draft.extraAfterMinutes,
            place: draft.locationToSave,
            appointmentTitle: draft.calendarTitle,
            placement: DriveTimePlacement(rawValue: driveTimePlacementRaw) ?? .separateEvent,
            neighbors: neighbors
        )
    }

    private static func milliseconds(from start: ContinuousClock.Instant, to end: ContinuousClock.Instant) -> Int {
        let parts = start.duration(to: end).components
        return Int(parts.seconds) * 1000 + Int(parts.attoseconds / 1_000_000_000_000_000)
    }

    private var neighborsForCurrent: DriveNeighborContext {
        let start = current.arrivalTarget
        let candidates = (calendar.today + calendar.selectedDayEvents)
            .filter { !$0.isAllDay && !$0.isDriveEvent }
            .sorted { $0.officialStart < $1.officialStart }
        let previous = candidates.last { $0.officialStart < start }
        let next = candidates.first { $0.officialStart > start }
        let homeLabel = (UserDefaults.standard.string(forKey: PlaceResolver.homeAddressKey) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return DriveTimeLogic.neighborsForExistingReturn(
            previousPlace: previous?.placeLabel,
            homeIsSet: PlaceResolver.isHomeAddressSet,
            homeLabel: homeLabel,
            nextPlace: next?.placeLabel,
            travel: readyTravel
        )
    }

    @ViewBuilder
    private var calendarBlockRow: some View {
        if let label = TravelEstimator.blockLabel(for: calendarBlock, mode: current.travelMode) {
            Text(label)
                .font(.caption)
                .foregroundStyle(ScedraTheme.purple)
        }
    }

    private var spokenSummary: String {
        var parts = [current.calendarTitle]
        if current.hasDisplayedDateAndTime {
            parts.append(current.start.scedraDisplay(date: .complete, time: .omitted))
            parts.append(ScedraString("at \(current.start.scedraDisplay(date: .omitted, time: .shortened))"))
        }
        parts.append(ScedraString("for \(durationLabel)"))
        if current.durationAssumed {
            parts.append(ScedraString("Duration assumed"))
        }
        let place = current.locationToSave
        if !place.isEmpty {
            parts.append(ScedraString("at \(place)"))
        }
        if current.extraBeforeMinutes > 0 {
            parts.append(ScedraString("arrive \(extraMinutesLabel(current.extraBeforeMinutes)) early"))
        }
        if current.extraAfterMinutes > 0 {
            parts.append(ScedraString("stay \(extraMinutesLabel(current.extraAfterMinutes)) after"))
        }
        return parts.joined(separator: ", ")
    }

    private func scheduleResolve() {
        travelTask?.cancel()
        resolveTask?.cancel()
        travel = TravelEstimator.shouldEstimate(for: drafts[index])
            ? .estimating
            : .unavailable(TravelEstimator.noLocationMessage)
        resolveTask = Task {
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            await resolveCurrentPlace()
            scheduleTravelEstimate()
        }
    }

    /// Starts the route early. Confirm awaits this task instead of asking Maps again.
    /// Drive time still has to *show* — loading or an honest failure, never a blank.
    private func scheduleTravelEstimate() {
        travelTask?.cancel()
        travelGeneration += 1
        let generation = travelGeneration
        guard drafts.indices.contains(index) else {
            travelInFlight = false
            return
        }
        let draft = drafts[index]
        nearbyTransitLine = nil
        guard TravelEstimator.shouldEstimate(for: draft) else {
            travelInFlight = false
            travel = .unavailable(TravelEstimator.noLocationMessage)
            return
        }
        guard let latitude = draft.locationLatitude, let longitude = draft.locationLongitude else {
            // Keep the loading line until lookup finishes — don't flash "couldn't pin"
            // while MapKit is still working, or if this task raced ahead of resolve.
            let hasPlace = !draft.location.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            let lookupStillOpen = isResolvingLocation
                || (draft.resolvedLocation == nil && locationNote == nil && hasPlace)
            travelInFlight = false
            travel = lookupStillOpen
                ? .estimating
                : .unavailable(TravelEstimator.noPinMessage)
            return
        }
        let buffer = homeGap
        let start = draft.arrivalTarget
        let end = draft.end
        let extraBefore = draft.extraBeforeMinutes
        let extraAfter = draft.extraAfterMinutes
        let mode = draft.travelMode
        let signature = routeSignature(for: draft)
        travelRouteSignature = nil
        travel = .estimating
        travelInFlight = true
        travelTask = Task {
            defer {
                if travelGeneration == generation {
                    travelInFlight = false
                }
            }
            let pin = await placeResolver.resolvedTravelOrigin()
            guard !Task.isCancelled else { return }
            guard let pin else {
                travel = .unavailable(TravelEstimator.noOriginMessage)
                return
            }
            let routeStarted = ContinuousClock.now
            let estimate = await TravelEstimator.roundTripEstimate(
                from: pin.location,
                toLatitude: latitude,
                longitude: longitude,
                mode: mode,
                start: start,
                end: end,
                bufferMinutes: buffer,
                fromHome: pin.fromHome,
                extraBeforeMinutes: extraBefore,
                extraAfterMinutes: extraAfter
            )
            guard !Task.isCancelled else { return }
            routeCalculationMs = Self.milliseconds(from: routeStarted, to: ContinuousClock.now)
            guard drafts.indices.contains(index), routeSignature(for: drafts[index]) == signature else { return }
            travelRouteSignature = signature
            travel = estimate.map(TravelState.ready) ?? .unavailable(TravelEstimator.noRouteMessage(for: mode))
            if let stop = await NearbyTransit.nearest(
                to: CLLocationCoordinate2D(latitude: latitude, longitude: longitude),
                excluding: pin.location.coordinate
            ) {
                nearbyTransitLine = stop.line
            }
            // The block just grew by the drive, so overlaps have to be rechecked.
            refreshConflicts()
        }
    }

    private func resolveCurrentPlace() async {
        guard drafts.indices.contains(index) else { return }
        let query = drafts[index].location.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = drafts[index].title

        if drafts[index].resolvedLocation?.isEmpty == false {
            isResolvingLocation = false
            locationNote = nil
            return
        }

        guard !query.isEmpty else {
            drafts[index].clearResolvedPlace()
            locationNote = nil
            isResolvingLocation = false
            return
        }

        var savedQueries = [query]
        if !title.isEmpty { savedQueries.append("\(title) \(query)") }
        for candidate in savedQueries where !candidate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if let saved = await placeResolver.resolvedSavedPlace(matching: candidate), saved.hasUsablePin {
                guard !Task.isCancelled, drafts.indices.contains(index) else { return }
                drafts[index].applyResolvedPlace(saved)
                if drafts[index].location.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    drafts[index].location = saved.displayLine
                }
                locationNote = nil
                isResolvingLocation = false
                return
            }
        }

        if PlaceMemory.shouldPreferMemory(title: title, locationQuery: query),
           let remembered = PlaceMemory.remembered(forTitle: title),
           remembered.latitude != nil, remembered.longitude != nil {
            drafts[index].applyRememberedPlace(remembered)
            locationNote = nil
            isResolvingLocation = false
            return
        }

        isResolvingLocation = true
        locationNote = nil
        let lookupStarted = ContinuousClock.now
        let found = await placeResolver.lookup(query)
        locationLookupMs = Self.milliseconds(from: lookupStarted, to: ContinuousClock.now)
        guard !Task.isCancelled, drafts.indices.contains(index) else { return }
        isResolvingLocation = false
        placeOptions = found.options.filter { $0.place.hasUsablePin }

        if let place = found.best, place.hasUsablePin {
            drafts[index].applyResolvedPlace(place)
            showsPlaceOptions = false
            locationNote = nil
        } else {
            drafts[index].clearResolvedPlace()
            showsPlaceOptions = !placeOptions.isEmpty
            if showsPlaceOptions {
                AnalyticsManager.locationOptionsPresented(count: placeOptions.count)
            }
            locationNote = PlaceResolver.placeAreaSplits(from: query).isEmpty
                ? ScedraString("Couldn’t find that place — no drive time added")
                : ScedraString("No match in that area — no drive time added")
        }
    }

    /// Checked against the travel-inclusive block — that is the honest answer to
    /// "can this day be lived" — while the card still quotes the real appointment times.
    private func refreshConflicts() {
        guard drafts.indices.contains(index), drafts[index].hasDisplayedDateAndTime else {
            conflicts = []
            return
        }
        let plan = driveTimePlan
        var found = calendar.conflicts(overlapping: plan.appointmentStart, end: plan.appointmentEnd)
        for drive in [plan.driveEvent, plan.returnDriveEvent].compactMap({ $0 }) {
            for conflict in calendar.conflicts(overlapping: drive.start, end: drive.end)
            where !found.contains(where: { $0.id == conflict.id }) {
                found.append(conflict)
            }
        }
        conflicts = found
    }

    private func conflictTime(_ conflict: CalendarConflict) -> String {
        let start = conflict.start.scedraDisplay(date: .omitted, time: .shortened)
        let end = conflict.end.scedraDisplay(date: .omitted, time: .shortened)
        return "\(start) – \(end)"
    }

    private var confirmButtonTitle: String {
        if travelPrompt != nil { return ScedraString("Try again") }
        if savedEventID != nil { return ScedraString("Retry saving travel") }
        return ScedraString("Confirm")
    }

    private func primaryConfirmAction() {
        confirm(allowMissingTravel: false)
    }

    private func routeSignature(for draft: DraftEvent) -> ConfirmRouteSignature {
        ConfirmRouteSignature(
            place: draft.locationToSave,
            latitude: draft.locationLatitude,
            longitude: draft.locationLongitude,
            arrival: draft.arrivalTarget,
            end: draft.end,
            mode: draft.travelMode,
            extraBefore: draft.extraBeforeMinutes,
            extraAfter: draft.extraAfterMinutes,
            buffer: homeGap,
            placement: driveTimePlacementRaw,
            origin: searchFromRaw
        )
    }

    private var unavailableTravelMessage: String? {
        if case .unavailable(let reason) = travel { return reason }
        return nil
    }

    /// Waits for the route already in flight. A newer edit is not overwritten
    /// with the route that was current when Confirm was tapped.
    private func resolveTravel(signature: ConfirmRouteSignature) async -> ConfirmTravelChoice {
        let deadline = ContinuousClock.now.advanced(by: ConfirmTravelGate.waitLimit)
        if let choice = travelChoice(signature: signature, timedOut: false) {
            return choice
        }
        if isResolvingLocation, let resolveTask {
            await resolveTask.value
        }
        if let choice = travelChoice(signature: signature, timedOut: false) {
            return choice
        }
        if !travelInFlight {
            scheduleTravelEstimate()
        }
        if travelInFlight, let travelTask {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                let gate = ResumeOnce<Void>()
                Task {
                    await travelTask.value
                    gate.resume(continuation, returning: ())
                }
                Task {
                    try? await Task.sleep(until: deadline, clock: .continuous)
                    gate.resume(continuation, returning: ())
                }
            }
        }
        return travelChoice(signature: signature, timedOut: ContinuousClock.now >= deadline)
            ?? .ask(unavailableTravelMessage ?? ScedraString("Maps didn’t return a travel time."))
    }

    private func travelChoice(signature: ConfirmRouteSignature, timedOut: Bool) -> ConfirmTravelChoice? {
        guard drafts.indices.contains(index) else {
            return .ask(ScedraString("Maps didn’t return a travel time."))
        }
        if routeSignature(for: drafts[index]) != signature {
            return .ask(ScedraString("Those details changed. Check the drive time, then confirm again."))
        }
        let matching = travelRouteSignature == signature ? readyTravel : nil
        let routeStillOpen: Bool
        if case .estimating = travel {
            routeStillOpen = true
        } else {
            routeStillOpen = false
        }
        return ConfirmTravelGate.choose(
            needsTravel: true,
            allowMissing: false,
            estimate: matching,
            estimateMatches: matching != nil,
            failure: unavailableTravelMessage,
            stillWorking: isResolvingLocation || travelInFlight || routeStillOpen,
            timedOut: timedOut
        )
    }

    private func confirm(allowMissingTravel: Bool = false) {
        guard !isSaving, drafts.indices.contains(index) else { return }
        // Paint the wheel before keyboard, parsing, or Maps. Those were the stall.
        isSaving = true
        travelPrompt = nil
        errorMessage = nil
        saveStatus = ScedraString("Saving event…")
        let conflicted = !conflicts.isEmpty
        confirmTask = Task { @MainActor in
            let clock = ContinuousClock()
            let started = clock.now
            var savedAt = ContinuousClock.now
            var routeWasReady = false
            await Task.yield()
            defer {
                let after = Self.milliseconds(from: savedAt, to: clock.now)
                var timings = calendar.lastConfirmTimings
                timings.locationLookupMs = locationLookupMs
                timings.routeCalculationMs = routeCalculationMs
                timings.routeReused = routeWasReady
                timings.spinnerAfterWriteMs = after
                calendar.lastConfirmTimings = timings
                Logger(subsystem: "appenz.Scedra", category: "confirm").debug(
                    "location \(timings.locationLookupMs) ms, route \(timings.routeCalculationMs) ms, reused \(timings.routeReused ? "yes" : "no"), appointment \(timings.appointmentWriteMs) ms, drives \(timings.driveWriteMs) ms, refresh \(timings.refreshAfterWriteMs) ms, spinner after write \(after) ms"
                )
                isSaving = false
            }
            dismissKeyboard()
            guard drafts.indices.contains(index) else { return }
            if !commitTypedFields() {
                // Locale-formatted clocks (narrow spaces, "10 h 16") must not block
                // Confirm when the card is already showing a start–end window.
                if drafts[index].hasDisplayedDateAndTime {
                    syncTypedFields(force: true)
                } else {
                    errorMessage = ScedraString("Couldn’t read what you typed.")
                    AnalyticsManager.schedulingFailed(category: "unreadable")
                    return
                }
            }
            guard let ready = CalendarSaveGate.readyToSave(drafts[index]) else {
                errorMessage = CalendarStoreError.missingDateOrTime.errorDescription
                AnalyticsManager.schedulingFailed(category: "missing_time")
                return
            }
            drafts[index] = ready
            let snapshot = drafts[index]
            let signature = routeSignature(for: snapshot)
            let needsTravel = TravelEstimator.shouldEstimate(for: snapshot)
            let choice: ConfirmTravelChoice
            if allowMissingTravel || !needsTravel {
                choice = .proceedWithout
                routeWasReady = false
            } else if snapshot.locationLatitude == nil, showsPlaceOptions, !placeOptions.isEmpty {
                choice = .ask(ScedraString("Pick a place, or save without travel time."))
                routeWasReady = false
            } else if let readyChoice = travelChoice(signature: signature, timedOut: false) {
                choice = readyChoice
                if case .proceed = readyChoice {
                    routeWasReady = true
                }
            } else {
                routeWasReady = false
                saveStatus = ScedraString("Calculating travel time…")
                choice = await resolveTravel(signature: signature)
            }
            let waited = clock.now
            let waitMs = Self.milliseconds(from: started, to: waited)
            if !routeWasReady, waitMs > 0 {
                routeCalculationMs = waitMs
            }
            Logger(subsystem: "appenz.Scedra", category: "confirm").debug("travel wait \(waitMs) ms")
            guard !Task.isCancelled else { return }
            let travelToSave: TravelEstimate?
            switch choice {
            case .ask(let message):
                travelPrompt = message
                return
            case .proceedWithout:
                travelToSave = nil
            case .proceed(let estimate):
                guard drafts.indices.contains(index), routeSignature(for: drafts[index]) == signature else {
                    travelPrompt = ScedraString("Those details changed. Check the drive time, then confirm again.")
                    return
                }
                travelToSave = estimate
            }
            saveStatus = ScedraString("Saving event…")
            let plan = travelToSave == nil ? nil : drivePlan(for: snapshot, travel: travelToSave)
            let blocks = [plan?.driveEvent, plan?.returnDriveEvent].compactMap { $0 }.count
            let steps = ConfirmSchedule.steps(
                travelRequested: travelToSave != nil,
                routeReady: routeWasReady,
                driveBlockCount: blocks
            )
            Logger(subsystem: "appenz.Scedra", category: "confirm").debug("steps \(String(describing: steps))")
            do {
                _ = try await calendar.save(
                    snapshot,
                    travel: travelToSave,
                    replacing: savedEventID,
                    routeTravel: travelToSave != nil,
                    drivePlan: plan,
                    onProgress: { step in
                        switch step {
                        case .savingEvent:
                            saveStatus = ScedraString("Saving event…")
                        case .savingTravel:
                            saveStatus = ScedraString("Saving travel…")
                        }
                    }
                )
                savedAt = clock.now
                savedEventID = nil
                let requested = travelToSave != nil
                Task { @MainActor in
                    AnalyticsManager.schedulingCompleted(
                        travelRequested: requested,
                        conflictDetected: conflicted
                    )
                }
                if index + 1 < drafts.count {
                    index += 1
                } else {
                    onFinished()
                    dismiss()
                }
            } catch let CalendarStoreError.travelBlocksFailed(savedID) {
                savedEventID = savedID
                errorMessage = CalendarStoreError.travelBlocksFailed(savedID: savedID).errorDescription
                Task { @MainActor in
                    AnalyticsManager.schedulingFailed(category: "travel_blocks")
                }
            } catch {
                errorMessage = error.localizedDescription
                Task { @MainActor in
                    AnalyticsManager.schedulingFailed(
                        category: AnalyticsManager.schedulingCategory(for: error)
                    )
                }
            }
        }
    }
}
