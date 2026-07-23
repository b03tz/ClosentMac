import AppKit
import SwiftUI

struct PinsWindow: View {
    @Bindable var state: AppState
    @State private var selection: UUID?
    @State private var showingPicker = false

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                ForEach(state.store.config.pins) { pin in
                    PinRow(pin: pin, monitor: state.monitor)
                        .tag(pin.id)
                }
            }
            .navigationSplitViewColumnWidth(min: 240, ideal: 280)
            .safeAreaInset(edge: .bottom) {
                HStack(spacing: 4) {
                    Button {
                        showingPicker = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    .help("Pin an app")

                    Button {
                        if let selection { state.store.remove(selection) }
                        selection = nil
                    } label: {
                        Image(systemName: "minus")
                    }
                    .disabled(selection == nil)
                    .help("Unpin")

                    Spacer()
                }
                .buttonStyle(.borderless)
                .padding(8)
                .background(.bar)
            }
        } detail: {
            if let selection, let pin = state.store.pin(selection) {
                PinDetail(pin: pin, state: state)
                    .id(pin.id)
            } else {
                ContentUnavailableView(
                    "Nothing selected",
                    systemImage: "pin",
                    description: Text("Pick a pinned app, or press + to add one.")
                )
            }
        }
        .sheet(isPresented: $showingPicker) {
            AppPickerSheet(state: state)
        }
        .onAppear { state.monitor.sweep() }
    }
}

private struct PinRow: View {
    let pin: PinnedApp
    let monitor: AppMonitor

    var body: some View {
        HStack(spacing: 8) {
            if let icon = AppCatalog.icon(for: pin) {
                Image(nsImage: icon)
                    .resizable()
                    .frame(width: 26, height: 26)
            } else {
                Image(systemName: pin.kind.symbol)
                    .frame(width: 26, height: 26)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(pin.name)
                Text(monitor.summary(for: pin))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: monitor.symbol(for: pin))
                .foregroundStyle(monitor.status[pin.id]?.gaveUpReason != nil ? .orange : .secondary)
        }
        .padding(.vertical, 2)
    }
}

private struct PinDetail: View {
    let pin: PinnedApp
    @Bindable var state: AppState

    var body: some View {
        Form {
            Section {
                LabeledContent("Status", value: state.monitor.summary(for: pin))
                if let bundleID = pin.bundleIdentifier {
                    LabeledContent("Bundle ID") {
                        Text(bundleID)
                            .textSelection(.enabled)
                            .font(.caption.monospaced())
                    }
                }
                LabeledContent("Location") {
                    Text(pin.bundlePath)
                        .textSelection(.enabled)
                        .font(.caption)
                        .lineLimit(2)
                        .truncationMode(.middle)
                }
                if pin.kind == .webApp {
                    Label("Browser web app", systemImage: "globe")
                        .foregroundStyle(.secondary)
                        .font(.caption)
                }
            }

            Section("Behaviour") {
                Toggle("Watch this app", isOn: binding(\.enabled))
                Toggle("Relaunch in the background", isOn: binding(\.launchInBackground))
                    .help("Bring the app back without stealing focus.")

                LabeledContent("Relaunch after") {
                    Stepper(
                        value: binding(\.relaunchDelay),
                        in: 0...120,
                        step: 1
                    ) {
                        Text("\(Int(pin.relaunchDelay)) s")
                            .monospacedDigit()
                    }
                }

                LabeledContent("Give up after") {
                    Stepper(
                        value: binding(\.maxRetries),
                        in: 0...50
                    ) {
                        Text(pin.maxRetries == 0 ? "Never" : "\(pin.maxRetries) rapid quits")
                            .monospacedDigit()
                    }
                }
                .help("Each failed relaunch doubles the delay, so a crash loop backs off instead of spinning.")
            }

            Section {
                HStack {
                    Button("Launch Now") { state.monitor.launchNow(pin.id) }
                    if pin.isPaused {
                        Button("Resume") { state.monitor.resume(pin.id) }
                    } else {
                        Button("Pause 1 Hour") { state.monitor.pause(pin.id, for: 3600) }
                    }
                    Spacer()
                    Button("Unpin", role: .destructive) { state.store.remove(pin.id) }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(pin.name)
    }

    private func binding<Value>(_ keyPath: WritableKeyPath<PinnedApp, Value>) -> Binding<Value> {
        Binding(
            get: { state.store.pin(pin.id)?[keyPath: keyPath] ?? pin[keyPath: keyPath] },
            set: { value in
                state.store.update(pin.id) { $0[keyPath: keyPath] = value }
                state.monitor.sweep()
            }
        )
    }
}

// MARK: - Picker

private struct AppPickerSheet: View {
    @Bindable var state: AppState
    @Environment(\.dismiss) private var dismiss

    @State private var source: Source = .running
    @State private var query = ""
    @State private var installed: [DiscoveredApp] = []
    @State private var loading = false
    @State private var selection: Set<String> = []

    enum Source: String, CaseIterable, Identifiable {
        case running = "Running"
        case webApps = "Web Apps"
        case installed = "All Apps"
        var id: String { rawValue }
    }

    private var candidates: [DiscoveredApp] {
        let base: [DiscoveredApp]
        switch source {
        case .running: base = AppCatalog.running()
        case .webApps: base = installed.filter { $0.kind == .webApp }
        case .installed: base = installed
        }
        guard !query.isEmpty else { return base }
        return base.filter {
            $0.name.localizedCaseInsensitiveContains(query)
                || ($0.bundleIdentifier ?? "").localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $source) {
                ForEach(Source.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding()

            if loading && source != .running {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(candidates, selection: $selection) { app in
                    HStack(spacing: 8) {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: app.bundlePath))
                            .resizable()
                            .frame(width: 24, height: 24)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(app.name)
                            if let bundleID = app.bundleIdentifier {
                                Text(bundleID)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                        }
                        Spacer()
                        if app.kind == .webApp {
                            Image(systemName: "globe").foregroundStyle(.secondary)
                        }
                        if alreadyPinned(app) {
                            Text("Pinned").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .tag(app.id)
                }
                .searchable(text: $query, placement: .toolbar, prompt: "Search apps")
            }

            Divider()

            HStack {
                Text("\(selection.count) selected")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Pin") { pinSelected() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(selection.isEmpty)
            }
            .padding()
        }
        .frame(width: 520, height: 480)
        .task {
            loading = true
            let found = await Task.detached { AppCatalog.installed() }.value
            installed = found
            loading = false
        }
    }

    private func alreadyPinned(_ app: DiscoveredApp) -> Bool {
        state.store.config.pins.contains { pin in
            if let a = pin.bundleIdentifier, let b = app.bundleIdentifier { return a == b }
            return pin.bundlePath == app.bundlePath
        }
    }

    private func pinSelected() {
        let all = AppCatalog.running() + installed
        for id in selection {
            guard let app = all.first(where: { $0.id == id }) else { continue }
            state.store.add(app.asPin())
        }
        state.monitor.sweep()
        dismiss()
    }
}
