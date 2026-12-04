import SwiftUI
import UserNotifications

struct NotificationSettingsView: View {
    let profile: UserSettings?
    let saveSettings: () -> Void
    let requestPermission: (Bool) -> Void

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @State private var permission: NotificationPermission = .unknown

    var body: some View {
        Form {
            if let hint = permission.hint {
                Section {
                    Label(hint, systemImage: "bell.slash.fill")
                        .foregroundStyle(.secondary)
                    if permission == .denied, let url = NotificationPermission.settingsURL {
                        Button("Einstellungen öffnen") { openURL(url) }
                    } else if permission == .notAsked {
                        Button("Benachrichtigungen erlauben") {
                            Task {
                                _ = await FixedCostNotificationScheduler.requestAuthorizationIfNeeded()
                                await refreshPermission()
                            }
                        }
                    }
                }
            }
            NotificationSettingsSection(
                profile: profile,
                saveSettings: saveSettings,
                requestPermission: { isEnabled in
                    requestPermission(isEnabled)
                    Task {
                        // Gives the system question time to be answered.
                        try? await Task.sleep(for: .seconds(1))
                        await refreshPermission()
                    }
                }
            )
        }
        .navigationTitle("Benachrichtigungen")
        #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
        #endif
        .task { await refreshPermission() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await refreshPermission() } }
        }
    }

    private func refreshPermission() async {
        let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        permission = NotificationPermission(status)
    }
}

/// Whether the system lets the app show notifications at all.
enum NotificationPermission: Equatable {
    case unknown
    case notAsked
    case allowed
    case denied

    init(_ status: UNAuthorizationStatus) {
        switch status {
        case .authorized, .provisional, .ephemeral: self = .allowed
        case .denied: self = .denied
        case .notDetermined: self = .notAsked
        @unknown default: self = .unknown
        }
    }

    /// What the settings say about it, nothing while all is well.
    var hint: LocalizedStringKey? {
        switch self {
        case .denied:
            "Benachrichtigungen sind für Elyra Budget in den Systemeinstellungen ausgeschaltet. Die Schalter hier wirken erst, wenn du sie dort erlaubst."
        case .notAsked:
            "Elyra Budget darf dir noch keine Benachrichtigungen senden."
        case .allowed, .unknown:
            nil
        }
    }

    static var settingsURL: URL? {
        #if os(iOS)
        URL(string: UIApplication.openNotificationSettingsURLString)
        #else
        nil
        #endif
    }
}
