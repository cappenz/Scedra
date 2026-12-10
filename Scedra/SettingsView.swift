import SwiftUI
import UIKit

struct SettingsView: View {
    @AppStorage(UserProfile.nameKey) private var name = ""
    @AppStorage("scedra.homeAddress") private var homeAddress = ""
    @AppStorage(UserProfile.homeGapKey) private var homeGap = UserProfile.defaultHomeGapMinutes
    @AppStorage(UserProfile.workOutKey) private var minHomeMinutes = UserProfile.defaultMinimumHomeMinutes
    @AppStorage(UserProfile.standingBringKey) private var standingBring = ""
    @AppStorage(UserProfile.travelModeKey) private var travelModeRaw = TravelMode.drive.rawValue
    @AppStorage(UserProfile.walkMinutesKey) private var walkMinutes = 15
    @AppStorage(UserProfile.driveTimePlacementKey) private var driveTimePlacementRaw = DriveTimePlacement.separateEvent.rawValue
    @AppStorage(ScedraThemeStore.key) private var themeID = ScedraThemeID.lavender.rawValue
    @AppStorage(AnalyticsManager.consentKey) private var analyticsEnabled = false
    @State private var analyticsIDNote = ""
    @State private var details = ProfileDetailsStore.load()
    @FocusState private var focusedField: SettingsField?
    @State private var highlightHome = false
    @Environment(\.dismiss) private var dismiss
    @Environment(OnboardingGuide.self) private var onboarding

    private enum SettingsField: Hashable {
        case name, standingBring, home, notes
        case placeLabel(UUID)
        case placeAddress(UUID)
    }

    private var travelMode: Binding<TravelMode> {
        Binding(
            get: { TravelMode(rawValue: travelModeRaw) ?? .drive },
            set: { travelModeRaw = $0.rawValue }
        )
    }

    private var driveTimePlacement: Binding<DriveTimePlacement> {
        Binding(
            get: { DriveTimePlacement(rawValue: driveTimePlacementRaw) ?? .separateEvent },
            set: { driveTimePlacementRaw = $0.rawValue }
        )
    }

    var body: some View {
        NavigationStack {
            ZStack {
                ScedraTheme.background.ignoresSafeArea()

                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 22) {
                            profileCard
                            moveCard
                            betweenStopsCard
                            homeCard
                                .id(Self.homeAnchor)
                            detailsCard
                            privacyCard
                            OnboardingSettingsEntry(guide: onboarding) {
                                dismiss()
                            }
                        }
                        .padding(20)
                    }
                    .scrollDismissesKeyboard(.immediately)
                    .onAppear { scrollToHomeIfRequested(proxy: proxy) }
                }
            }
            .scedraDismissesKeyboard($focusedField)
            .scedraUsesSelectedTheme()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .navigationBar)
            .safeAreaInset(edge: .top, spacing: 0) {
                HStack(alignment: .center) {
                    Text("Settings")
                        .font(.system(size: 30, weight: .regular, design: .serif))
                        .foregroundStyle(ScedraTheme.purple)
                    Spacer()
                    Button("Done") { dismiss() }
                        .font(.body.weight(.medium))
                        .foregroundStyle(ScedraTheme.purple)
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, 10)
                .background(ScedraTheme.background.ignoresSafeArea(edges: .top))
            }
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") {
                        focusedField = nil
                        ScedraKeyboard.resign()
                    }
                }
            }
        }
        .preferredColorScheme(selectedTheme.preferredColorScheme)
    }

    private var profileCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Mini profile")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(ScedraTheme.deepPurple)
            TextField("Your name", text: $name)
                .textFieldStyle(.plain)
                .focused($focusedField, equals: .name)
                .submitLabel(.done)
                .onSubmit { focusedField = nil }
                .padding(12)
                .background(ScedraTheme.blush, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            Text("For the greeting. Blank is just “Hi”.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            themeRow
        }
        .scedraCard()
    }

    private var privacyCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(ScedraString("Privacy"))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(ScedraTheme.deepPurple)
            Toggle(ScedraString("Share analytics with PostHog"), isOn: $analyticsEnabled)
                .tint(ScedraTheme.purple)
                .onChange(of: analyticsEnabled) { _, enabled in
                    AnalyticsManager.setEnabled(enabled)
                }
            Text(ScedraString("App usage and basic device information, such as OS and device type. Event names, places, voice, and photos stay on this phone. Session replay is off."))
                .font(.footnote)
                .foregroundStyle(.secondary)
            Text(ScedraString("To request deletion of previously collected analytics, copy your analytics ID and email charlotte@appenzeller.net. Turning off analytics stops future collection but does not delete information already collected."))
                .font(.footnote)
                .foregroundStyle(.secondary)
            Button(action: copyAnalyticsID) {
                Text(ScedraString("Copy analytics ID"))
                    .font(.body.weight(.semibold))
                    .foregroundStyle(ScedraTheme.purple)
            }
            .buttonStyle(.plain)
            if !analyticsIDNote.isEmpty {
                Text(analyticsIDNote)
                    .font(.footnote)
                    .foregroundStyle(ScedraTheme.deepPurple)
                    .accessibilityAddTraits(.updatesFrequently)
            }
        }
        .scedraCard()
    }

    private func copyAnalyticsID() {
        guard let identifier = AnalyticsManager.existingInstallationIdentifier() else {
            analyticsIDNote = ScedraString("No analytics ID available.")
            return
        }
        UIPasteboard.general.string = identifier
        analyticsIDNote = ScedraString("Copied")
    }

    private var selectedTheme: ScedraThemeID {
        ScedraThemeID(rawValue: themeID) ?? .lavender
    }

    private var themeRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Look")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(ScedraTheme.deepPurple)
            HStack(spacing: 8) {
                ForEach(ScedraThemeID.allCases) { id in
                    let palette = ScedraTheme.palette(for: id)
                    let selected = selectedTheme == id
                    Button {
                        themeID = id.rawValue
                    } label: {
                        VStack(spacing: 5) {
                            Circle()
                                .fill(palette.swatch)
                                .frame(width: 22, height: 22)
                                .overlay {
                                    Circle()
                                        .strokeBorder(selected ? palette.deepPurple : .clear, lineWidth: 2)
                                        .padding(-3)
                                }
                            Text(id.title)
                                .font(.caption2.weight(selected ? .semibold : .regular))
                                .foregroundStyle(selected ? ScedraTheme.deepPurple : .secondary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(id.title)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
    }

    private var moveCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("How I move")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(ScedraTheme.deepPurple)

            Picker("Travel", selection: travelMode) {
                ForEach(TravelMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .tint(ScedraTheme.purple)

            labeledStepper("I’ll walk up to", value: $walkMinutes, suffix: .minutes)

            Text("Walk is a mention only. Events never move.")
                .font(.footnote)
                .foregroundStyle(.secondary)

            Picker("Drive time", selection: driveTimePlacement) {
                ForEach(DriveTimePlacement.allCases) { placement in
                    Text(placement.title).tag(placement)
                }
            }
            .pickerStyle(.segmented)
            .tint(ScedraTheme.purple)
            Text("Existing calendar events get drive time above and below. New events you save in Scedra use this choice.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .scedraCard()
    }

    private var betweenStopsCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Between stops")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(ScedraTheme.deepPurple)

            labeledStepper("Leaving home", value: $homeGap, suffix: .minutesExtra)
            Text("To get out the door after a home stop.")
                .font(.footnote)
                .foregroundStyle(.secondary)

            labeledStepper("If I only have", value: $minHomeMinutes, suffix: .minutesAtHome)
            Text("Shorter than this at home? Stay out.")
                .font(.footnote)
                .foregroundStyle(.secondary)

            Text("Remind me to bring")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(ScedraTheme.deepPurple)
            TextField("charger, helmet…", text: $standingBring, axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(3...6)
                .focused($focusedField, equals: .standingBring)
                .padding(12)
                .background(ScedraTheme.blush, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            Text("One per line or commas. Always on stay-out and transit.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .scedraCard()
    }

    private var homeCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Home address")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(ScedraTheme.deepPurple)
            TextField("123 Main Street", text: $homeAddress)
                .textFieldStyle(.plain)
                .focused($focusedField, equals: .home)
                .submitLabel(.done)
                .onSubmit { focusedField = nil }
                .padding(12)
                .background(ScedraTheme.blush, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            Text("Used when Search from is Home, or there’s no pin.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .scedraCard()
        .overlay {
            if highlightHome {
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .stroke(ScedraTheme.purple, lineWidth: 2)
            }
        }
    }

    private static let homeAnchor = "settings-home"

    private func scrollToHomeIfRequested(proxy: ScrollViewProxy) {
        guard onboarding.pendingFocusHome else { return }
        onboarding.consumePendingFocusHome()
        highlightHome = true
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(80))
            withAnimation(.easeInOut(duration: 0.2)) {
                proxy.scrollTo(Self.homeAnchor, anchor: .bottom)
            }
        }
    }

    private var detailsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("More details")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(ScedraTheme.deepPurple)
            Text("Work, school, extra homes. Saying “work” uses this address.")
                .font(.footnote)
                .foregroundStyle(.secondary)

            TextField("Notes — hours, parking…", text: $details.notes, axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(3...8)
                .focused($focusedField, equals: .notes)
                .padding(12)
                .background(ScedraTheme.blush, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .onChange(of: details) { _, new in
                    ProfileDetailsStore.save(new)
                }

            ForEach($details.places) { $place in
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        TextField("Work, school…", text: $place.label)
                            .textFieldStyle(.plain)
                            .focused($focusedField, equals: .placeLabel(place.id))
                            .submitLabel(.done)
                            .onSubmit { focusedField = nil }
                        Button(role: .destructive) {
                            details.places.removeAll { $0.id == place.id }
                            ProfileDetailsStore.save(details)
                        } label: {
                            Image(systemName: "minus.circle.fill")
                                .foregroundStyle(ScedraTheme.purple)
                        }
                        .accessibilityLabel("Remove this address")
                    }
                    TextField("Address", text: $place.address)
                        .textFieldStyle(.plain)
                        .focused($focusedField, equals: .placeAddress(place.id))
                        .submitLabel(.done)
                        .onSubmit { focusedField = nil }
                }
                .padding(12)
                .background(ScedraTheme.blush, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .onChange(of: place) { _, _ in
                    ProfileDetailsStore.save(details)
                }
            }

            Button {
                details.places.append(ProfilePlace(label: "", address: ""))
                ProfileDetailsStore.save(details)
            } label: {
                Label("Add an address", systemImage: "plus")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(ScedraTheme.purple)
            }
            .buttonStyle(.plain)
        }
        .scedraCard()
    }

    private enum StepperSuffix {
        case minutes
        case minutesExtra
        case minutesAtHome

        func label(_ value: Int) -> String {
            switch self {
            case .minutes: ScedraString("\(value) min")
            case .minutesExtra: ScedraString("\(value) min extra")
            case .minutesAtHome: ScedraString("\(value) min at home")
            }
        }
    }

    private func labeledStepper(_ title: LocalizedStringKey, value: Binding<Int>, suffix: StepperSuffix) -> some View {
        Stepper(value: value, in: 0...90, step: 5) {
            HStack {
                Text(title)
                    .foregroundStyle(ScedraTheme.deepPurple)
                Spacer()
                Text(suffix.label(value.wrappedValue))
                    .foregroundStyle(ScedraTheme.purple)
            }
            .font(.subheadline.weight(.medium))
        }
    }
}
