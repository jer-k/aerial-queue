import SwiftUI
import AVFoundation

struct AerialQueueApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene { QueueScenes(delegate: delegate) }
}

private struct QueueScenes: Scene {
    @ObservedObject var delegate: AppDelegate
    @Environment(\.openWindow) private var openWindow
    @StateObject private var model = Model()
    @StateObject private var login = LoginItem()
    @AppStorage("showMenuBar") private var showMenuBar = true
    @AppStorage("showDock") private var showDock = false
    @State private var showingSettings = false

    private func showDashboard() {
        openWindow(id: "queue")
        NSApp.activate(ignoringOtherApps: true)
    }

    var body: some Scene {
        Window("Aerial Queue", id: "queue") {
            Dashboard(model: model)
                .frame(minWidth: 770, minHeight: 560)
                .toolbar {
                    ToolbarItem {
                        Button("Refresh", systemImage: "arrow.clockwise") { model.run(.refresh) }
                            .keyboardShortcut("r").disabled(model.busy || model.confirmAuto)
                    }
                    ToolbarItem {
                        Button("Settings", systemImage: "gearshape") { showingSettings.toggle() }
                            .popover(isPresented: $showingSettings) {
                                AppSettings(login: login, showMenuBar: $showMenuBar, showDock: $showDock)
                            }
                    }
                }
        }
        .defaultSize(width: 840, height: 624)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)
        .onChange(of: showDock, initial: true) {
            let policy: NSApplication.ActivationPolicy = showDock ? .regular : .accessory
            if NSApp.activationPolicy() != policy { NSApp.setActivationPolicy(policy) }
        }
        .onChange(of: delegate.dashboardRequest, initial: true) {
            if delegate.dashboardRequest > 0 { showDashboard() }
        }
        .onChange(of: delegate.settingsReturn) {
            login.refresh()
            model.returnedFromSettings()
        }

        MenuBarExtra(isInserted: Binding(
            get: { showMenuBar || model.needsAttention },
            // SwiftUI writes back automatic insertions too. Only a user
            // removing the item should change the saved preference here.
            set: { inserted in if !inserted && showMenuBar { showMenuBar = false } }
        )) {
            QueueMenu(model: model, login: login, showDashboard: showDashboard)
        } label: {
            Label("Aerial Queue", systemImage: model.menuSymbol)
        }
    }
}

struct QueueMenu: View {
    @ObservedObject var model: Model
    @ObservedObject var login: LoginItem
    let showDashboard: () -> Void

    var body: some View {
        if let s = model.state {
            Text(s.label(s.shuffle.current))
            Text("\(s.plan.movies.count - s.plan.missing.count) of \(s.count) ready · \(s.frequency)")
            Text("\(gb(s.total)) on disk · \(gb(s.outside)) outside queue")
        }
        if model.confirmAuto {
            Button("Review Automatic Maintenance…", action: showDashboard)
        } else if let status = model.progress ?? model.problem {
            Text(status)
        }
        if let next = model.nextCheck, !model.busy {
            Text("\(model.problem == nil || (!model.automatic && model.state != nil) ? "Backup check" : "Retry") \(next.formatted(date: .abbreviated, time: .shortened))")
        }
        Divider()
        Button("Refresh Queue", systemImage: "arrow.clockwise") { model.run(.refresh) }
            .keyboardShortcut("r").disabled(model.busy || model.confirmAuto)
        if let s = model.state, !model.automatic, !s.plan.missing.isEmpty {
            Button("Download Missing Videos (\(s.plan.missing.count))", systemImage: "arrow.down.circle") {
                model.run(.fill)
            }.disabled(model.busy || model.confirmAuto)
        } else if model.state == nil && !model.busy {
            Button("Open Wallpaper Settings…", action: openWallpaperSettings)
        }
        Toggle("Maintain Automatically", isOn: Binding(get: { model.automatic }, set: { enabled in
            if enabled { showDashboard() }
            model.requestAutomatic(enabled)
        }))
        .disabled(model.busy || model.confirmAuto || (!model.automatic && model.state == nil))
        Divider()
        LoginControl(login: login)
        Button("Show Aerial Queue…", action: showDashboard).keyboardShortcut(",")
        Button("About Aerial Queue") {
            NSApp.orderFrontStandardAboutPanel(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
        Button("Quit Aerial Queue") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }
}

struct Hero: View {
    let state: Snapshot
    @State private var image: NSImage?
    var body: some View {
        let id = state.shuffle.current
        ZStack(alignment: .bottomLeading) {
            GeometryReader { box in
                if let photo = image ?? NSImage(contentsOf: state.paths.thumbnail(id)) {
                    Image(nsImage: photo).resizable().scaledToFill()
                        .frame(width: box.size.width, height: box.size.height).clipped()
                }
            }
            LinearGradient(colors: [.clear, .black.opacity(0.78)], startPoint: .center, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 4) {
                Label("CURRENT AERIAL", systemImage: "waveform.path").font(.caption.bold()).tracking(1.1)
                Text(state.label(id)).font(.title2.bold()).lineLimit(2)
            }.foregroundStyle(.white).padding(16).shadow(radius: 3)
        }
        .background(.indigo.gradient)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .task(id: id) {
            image = nil
            let url = state.builtIn.contains(id) ? URL(fileURLWithPath: tahoeFile) : state.paths.video(id)
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            generator.maximumSize = CGSize(width: 900, height: 550)
            generator.appliesPreferredTrackTransform = true
            if let pair = try? await generator.image(at: .zero), !Task.isCancelled {
                image = NSImage(cgImage: pair.image, size: .zero)
            }
        }
    }
}

struct Dashboard: View {
    @ObservedObject var model: Model
    @State private var cleanupRequest: Snapshot?
    var body: some View {
        VStack(spacing: 0) {
            if let s = model.state {
                HStack(spacing: 0) {
                    controls(s).frame(width: 342)
                    Divider()
                    VStack(spacing: 0) {
                        QueueList(state: s)
                        if !model.automatic, let request = cleanupRequest, request.checked == s.checked, !model.busy {
                            Divider()
                            cleanupConfirmation(request)
                        }
                    }
                }
                .onChange(of: model.busy) { cleanupRequest = nil }
                .onChange(of: model.cleanup) { cleanupRequest = nil }
                .onChange(of: model.confirmAuto) { cleanupRequest = nil }
                .onDisappear { cleanupRequest = nil }
            } else {
                if model.busy {
                    ProgressView("Reading the native shuffle queue…").frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ContentUnavailableView {
                        Label("Aerials unavailable", systemImage: "mountain.2")
                    } description: {
                        Text(model.problem ?? "Waiting for the current movie.").frame(maxWidth: 420)
                        Text("Use Shuffle All on all Spaces with the Automatic screen saver and Every 12 Hours or Continuously.")
                            .frame(maxWidth: 430)
                    } actions: {
                        Button("Open Wallpaper Settings…", action: openWallpaperSettings)
                        Button("Check Again") { model.run(.refresh) }
                        if model.count != 14 { Button("Reset to 14") { model.setCount(14) } }
                    }
                }
            }
            Divider()
            HStack {
                if let progress = model.progress {
                    ProgressView().controlSize(.small)
                    Text(progress)
                    Spacer()
                    Button("Stop") { model.stop() }.controlSize(.small)
                } else if let s = model.state {
                    let warning = model.problem != nil || s.plan.movies.count < s.count
                    Image(systemName: warning ? "exclamationmark.triangle" : "clock")
                        .foregroundStyle(warning ? Color.orange : .secondary)
                    if let issue = model.problem { Text(issue).textSelection(.enabled) }
                    else if s.plan.movies.count < s.count { Text("End of this shuffle. Cleanup will wait for the next order.") }
                    else if let note = model.note { Text(note) }
                    else { Text("Checked \(s.checked.formatted(date: .omitted, time: .standard))") }
                    Spacer()
                    Text("Shuffle All  ·  \(s.frequency)")
                        .help("Aerial Queue watches for macOS shuffle changes. " + (model.nextCheck.map { "Next scheduled check \($0.formatted(date: .abbreviated, time: .shortened))." } ?? ""))
                } else {
                    if model.automatic {
                        Text("Automatic maintenance paused")
                        Button("Turn Off") { model.setAuto(false) }.disabled(model.busy)
                    } else {
                        Text("Manual mode").foregroundStyle(.secondary)
                    }
                    Spacer()
                }
            }
            .font(.callout).foregroundStyle(.secondary).padding(.horizontal, 18).padding(.vertical, 10)
        }
        .alert("Maintain this queue automatically?", isPresented: $model.confirmAuto) {
            Button("Cancel", role: .cancel) { model.setAuto(false) }
            if model.cleanup == .permanent {
                Button("Enable Automatic Deletion", role: .destructive) { model.setAuto(true) }
            } else {
                Button("Enable") { model.setAuto(true) }
            }
        } message: {
            if let state = model.state {
                Text(state.maintenanceMessage(using: model.cleanup))
            }
        }
    }

    func controls(_ s: Snapshot) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Hero(state: s).frame(minHeight: 136, idealHeight: 176, maxHeight: 216)
            VideoCountControl(model: model, state: s)
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Text("On this Mac").font(.headline)
                    Spacer()
                    Text(gb(s.total)).fontWeight(.medium)
                }
                GeometryReader { g in
                    Capsule().fill(Color.teal.opacity(0.18))
                        .overlay(alignment: .leading) {
                            Capsule().fill(Color.teal)
                                .frame(width: g.size.width * CGFloat(s.selected) / CGFloat(max(1,s.total)))
                        }
                }.frame(height: 8)
                HStack {
                    Text("\(gb(s.selected)) in queue")
                    Spacer()
                    Text("\(gb(s.outside)) outside")
                }.font(.caption).foregroundStyle(.secondary)
            }
            Divider()
            VStack(alignment: .leading, spacing: 9) {
                Toggle(isOn: Binding(get: { model.automatic }, set: { enabled in
                    cleanupRequest = nil
                    model.requestAutomatic(enabled)
                })) {
                    Text("Maintain automatically").font(.headline).frame(maxWidth: .infinity, alignment: .leading)
                }.toggleStyle(.switch)
                Text(model.cleanup == .permanent
                     ? "Aerial Queue fills your queue, then permanently deletes all other downloaded Aerials."
                     : "Aerial Queue fills your queue, then moves all other downloaded Aerials to Trash.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Text("Removal method")
                    Spacer()
                    Picker("Removal method", selection: Binding(get: { model.cleanup }, set: { model.setCleanup($0) })) {
                        Text("Move to Trash").tag(Cleanup.trash)
                        Text("Delete permanently").tag(Cleanup.permanent)
                    }.labelsHidden().fixedSize()
                }
            }
            .disabled(model.busy)
            if !s.plan.missing.isEmpty {
                Button { model.run(.fill) } label: {
                    Text("Download missing (\(s.plan.missing.count))").frame(maxWidth: .infinity)
                }.buttonStyle(.borderedProminent).disabled(model.busy)
            } else if !model.automatic && s.canTrim {
                let extras = s.extras.count == 1 ? "1 extra video" : "\(s.extras.count) extra videos"
                Button { cleanupRequest = s } label: {
                    Text(model.cleanup == .permanent ? "Delete \(extras)…" : "Move \(extras) to Trash…")
                        .frame(maxWidth: .infinity)
                }
                .controlSize(.large)
                .disabled(model.busy || cleanupRequest?.checked == s.checked)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .padding(20).background(.regularMaterial)
    }

    private func cleanupConfirmation(_ request: Snapshot) -> some View {
        let permanent = model.cleanup == .permanent
        let extras = request.extras.count == 1 ? "1 video" : "\(request.extras.count) videos"
        return VStack(alignment: .leading, spacing: 6) {
            Text("\(extras) outside your queue · \(gb(request.outside))").font(.headline)
            Text(permanent
                 ? "Your queue stays intact. Deleting these videos skips Trash and can’t be undone."
                 : "Your queue stays intact. These videos will still use space until you remove them from Trash.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel") { cleanupRequest = nil }.keyboardShortcut(.cancelAction)
                Button(permanent ? "Delete Permanently" : "Move to Trash", role: .destructive) {
                    cleanupRequest = nil
                    model.run(.trim(request, model.cleanup))
                }
                .buttonStyle(.borderedProminent)
                .tint(permanent ? .red : .accentColor)
            }.padding(.top, 6)
        }
        .padding(.horizontal, 20).padding(.vertical, 16)
        .background(.regularMaterial)
    }
}

private struct VideoCountControl: View {
    @ObservedObject var model: Model
    let state: Snapshot

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Videos to keep").font(.headline)
                Spacer()
                Text("\(model.count)").monospacedDigit().font(.headline)
                Stepper("Videos to keep", value: Binding(get: { model.count }, set: { model.setCount($0) }),
                        in: 1...max(1, state.maximum)).labelsHidden()
            }
            if let coverage = state.mode.coverage, coverage.week <= state.maximum {
                Text("Your Aerial changes every \(coverage.hours) hours.\nWe suggest keeping **\(coverage.week) videos** for a week.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    preset("1 day · \(coverage.day) videos", count: coverage.day)
                    preset("1 week · \(coverage.week) videos", count: coverage.week)
                }
            } else if state.mode == .continuous {
                Text("Continuous shuffle has no fixed interval. Choose how many videos to keep on hand.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    preset("14 videos", count: 14)
                    preset("All videos", count: state.maximum)
                }
            }
        }
        .disabled(model.busy)
        .contextMenu {
            Button("Keep All \(state.maximum) Videos") { model.setCount(state.maximum) }
                .disabled(model.busy || model.count == state.maximum)
        }
    }

    private func preset(_ title: String, count: Int) -> some View {
        let selected = model.count == count
        return Button { model.setCount(count) } label: {
            Text(title).font(.callout.weight(.medium)).frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
        .foregroundStyle(selected ? Color.teal : .primary)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .disabled(count > state.maximum)
    }
}

struct QueueList: View {
    let state: Snapshot
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(state.count == state.maximum ? "All Aerials" : "Aerial queue").font(.title2.bold())
                Spacer()
                let complete = state.plan.missing.isEmpty && state.plan.movies.count == state.count
                Label("\(state.plan.movies.count - state.plan.missing.count) of \(state.count) ready",
                      systemImage: complete ? "checkmark.circle.fill" : "icloud.and.arrow.down")
                    .foregroundStyle(complete ? Color.teal : .orange).font(.callout.weight(.medium))
            }.padding(.horizontal, 20).padding(.vertical, 16)
            Divider()
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(state.plan.window.enumerated()), id: \.element) { i, id in
                        HStack(spacing: 12) {
                            Text(i == 0 ? "Now" : state.count == state.maximum ? "–" : "+\(i)").font(.caption.weight(.medium))
                                .monospacedDigit().frame(width: 30).foregroundStyle(i == 0 ? Color.teal : .secondary)
                            if let photo = NSImage(contentsOf: state.paths.thumbnail(id)) {
                                Image(nsImage: photo).resizable().scaledToFill().frame(width: 76, height: 46)
                                    .clipShape(RoundedRectangle(cornerRadius: 7))
                            }
                            Text(state.label(id)).fontWeight(.medium).lineLimit(2)
                            Spacer()
                            if let movie = state.files[id] {
                                Text(gb(movie.bytes)).monospacedDigit().foregroundStyle(.secondary)
                            } else if state.builtIn.contains(id) {
                                Text("Built in").foregroundStyle(.secondary)
                            } else {
                                Text("Missing").foregroundStyle(.orange)
                            }
                        }.frame(minHeight: 64).padding(.horizontal, 16)
                        Divider().padding(.leading, 16)
                    }
                }
            }
        }
    }
}
