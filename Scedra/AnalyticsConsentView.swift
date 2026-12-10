import SwiftUI

/// First-launch analytics choice. Saying no, or dismissing, leaves collection off.
struct AnalyticsConsentView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var showPolicy = false

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 18) {
                Text(ScedraString("Allow analytics with PostHog?"))
                    .font(.system(size: 28, weight: .regular, design: .serif))
                    .foregroundStyle(ScedraTheme.deepPurple)

                Text(ScedraString("Scedra uses PostHog to collect app usage and basic device information to help improve the app. You can change your choice anytime in Scedra’s settings."))
                    .font(.body)
                    .foregroundStyle(.secondary)

                Button {
                    showPolicy = true
                } label: {
                    Text(ScedraString("Privacy Policy"))
                        .font(.body.weight(.semibold))
                        .foregroundStyle(ScedraTheme.purple)
                }
                .buttonStyle(.plain)

                Spacer(minLength: 12)

                Button {
                    AnalyticsManager.allow()
                    dismiss()
                } label: {
                    Text(ScedraString("Yes, allow"))
                        .font(.body.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .foregroundStyle(.white)
                        .background(ScedraTheme.purple, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)

                Button {
                    AnalyticsManager.deny()
                    dismiss()
                } label: {
                    Text(ScedraString("No thanks"))
                        .font(.body.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .foregroundStyle(ScedraTheme.deepPurple)
                        .background(ScedraTheme.blush, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(ScedraTheme.background.ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $showPolicy) {
                AnalyticsPolicyView()
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

/// Same facts as the consent sentence: usage events and basic device fields only.
struct AnalyticsPolicyView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(ScedraString("Scedra can send analytics to PostHog, hosted in the United States, only after you tap Yes, allow. Events use an installation identifier, not your name. Session replay is off."))
                    Text(ScedraString("App usage includes which features you use, such as scheduling, tasks, location search, and travel-time calculation, plus whether those steps succeeded and how long they took. It does not include event names, task text, addresses, coordinates, voice, photos, or contacts."))
                    Text(ScedraString("Basic device information is the operating system, OS version, app version, and device type, such as Mobile or Tablet. Your phone’s name is not sent."))
                    Text(ScedraString("The events do not include your IP address, but PostHog can see the IP address of the connection. Approximate location from that IP is not turned off."))
                    Text(ScedraString("You can turn this off anytime under Settings → Privacy → Share analytics with PostHog. Turning it off stops new analytics immediately. Scedra keeps working either way."))
                    Text(ScedraString("To request deletion of previously collected analytics, copy your analytics ID and email charlotte@appenzeller.net. Turning off analytics stops future collection but does not delete information already collected."))
                }
                .font(.body)
                .foregroundStyle(ScedraTheme.deepPurple)
                .padding(24)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(ScedraTheme.background.ignoresSafeArea())
            .navigationTitle(ScedraString("Privacy Policy"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(ScedraString("Done")) { dismiss() }
                        .foregroundStyle(ScedraTheme.purple)
                }
            }
        }
    }
}
