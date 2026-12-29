import SwiftUI
import ServiceManagement
import Carbon.HIToolbox

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, ObservableObject {
    @Published private(set) var dashboardRequest = 0
    @Published private(set) var settingsReturn = 0

    func applicationDidFinishLaunching(_ notification: Notification) {
        // The launch event is available only while macOS dispatches it.
        if !Self.isLoginLaunch(NSAppleEventManager.shared().currentAppleEvent) {
            dashboardRequest += 1
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(applicationDeactivated),
            name: NSWorkspace.didDeactivateApplicationNotification, object: nil)
    }

    static func isLoginLaunch(_ event: NSAppleEventDescriptor?) -> Bool {
        guard let event, event.eventID == kAEOpenApplication else { return false }
        return event.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        dashboardRequest += 1
        return false
    }

    @objc private func applicationDeactivated(_ notification: Notification) {
        let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        if app?.bundleIdentifier == "com.apple.systempreferences" { settingsReturn += 1 }
    }
}

@MainActor
final class LoginItem: ObservableObject {
    @Published private(set) var status = SMAppService.mainApp.status
    @Published private(set) var errorMessage: String?

    func refresh() {
        status = SMAppService.mainApp.status
    }

    func setEnabled(_ enabled: Bool) {
        errorMessage = nil
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            errorMessage = "Couldn’t change Launch at Login. \(error.localizedDescription)"
        }
        refresh()
    }
}

struct LoginControl: View {
    @ObservedObject var login: LoginItem

    var body: some View {
        Toggle("Launch at Login", isOn: Binding(
            get: { login.status == .enabled || login.status == .requiresApproval },
            set: { login.setEnabled($0) }))
        if login.status == .requiresApproval {
            Button("Approve in Login Items…") { SMAppService.openSystemSettingsLoginItems() }
        } else if let message = login.errorMessage {
            Text(message).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct SettingsSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Toggle(isOn: configuration.$isOn) {
            configuration.label.font(.body).frame(maxWidth: .infinity, alignment: .leading)
        }
        .toggleStyle(.switch)
        .controlSize(.small)
    }
}

struct AppSettings: View {
    @ObservedObject var login: LoginItem
    @Binding var showMenuBar: Bool
    @Binding var showDock: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            LoginControl(login: login)
            Toggle("Show in Menu Bar", isOn: $showMenuBar)
            Toggle("Show in Dock", isOn: $showDock)
            Text(showMenuBar
                 ? "Show in Dock also controls whether Aerial Queue appears in Command-Tab."
                 : "Reopen Aerial Queue from Spotlight or Finder. The menu bar icon returns if something needs your attention.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Divider()
            Button("Quit Aerial Queue") { NSApp.terminate(nil) }.keyboardShortcut("q")
        }
        .toggleStyle(SettingsSwitchStyle())
        .padding(16).frame(width: 290)
        .onAppear { login.refresh() }
    }
}

func openWallpaperSettings() {
    let workspace = NSWorkspace.shared
    if !workspace.open(URL(string: "x-apple.systempreferences:com.apple.Wallpaper-Settings.extension")!),
       let settings = workspace.urlForApplication(withBundleIdentifier: "com.apple.systempreferences") {
        workspace.open(settings)
    }
}
