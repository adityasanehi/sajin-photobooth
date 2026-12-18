import SwiftUI
import Combine
import UniformTypeIdentifiers

/// Operator console: editorial index on the left, one section at a time on the right.
struct AdminConsole: View {
    enum Section: String, CaseIterable, Identifiable {
        case recent = "Recent", frames = "Frames", capture = "Capture", session = "Session", branding = "Branding",
             delivery = "Delivery", diagnostics = "Diagnostics", security = "Security"
        var id: String { rawValue }
    }

    @EnvironmentObject var app: AppModel
    @State private var section: Section

    init(section: Section = .diagnostics) { _section = State(initialValue: section) }

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                Text("SAJIN / ADMIN").font(Typo.mono(13)).tracking(2).foregroundColor(Palette.inkSoft)
                    .padding(.bottom, Spacing.m)
                ForEach(Array(Section.allCases.enumerated()), id: \.element) { i, s in
                    Button { section = s } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Text(String(format: "%02d", i + 1)).font(Typo.mono(13))
                                .foregroundColor(s == section ? Palette.accent : Palette.inkSoft)
                            Text(s.rawValue).font(Typo.title(26))
                                .foregroundColor(s == section ? Palette.ink : Palette.inkSoft)
                            Spacer()
                        }
                        .frame(minHeight: 56).contentShape(Rectangle())
                    }
                    .buttonStyle(PressFade())
                }
                Spacer()
                Button { app.isAdminPresented = false } label: {
                    Text("Exit admin").font(Typo.label).foregroundColor(Palette.onInk)
                        .frame(maxWidth: .infinity, minHeight: Touch.minimum).background(Palette.ink)
                }
                .buttonStyle(PressFade())
            }
            .padding(Spacing.l)
            .frame(width: 300)

            Rectangle().fill(Palette.rule).frame(width: 1).ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text(section.rawValue).font(Typo.display(56)).foregroundColor(Palette.ink)
                        .padding(.bottom, Spacing.m)
                    content
                }
                .padding(Spacing.l)
                .frame(maxWidth: 760, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .id(section)
        }
        .foregroundColor(Palette.ink)
        .tint(Palette.ink)
    }

    @ViewBuilder private var content: some View {
        switch section {
        case .recent: RecentSection()
        case .frames: FramesSection()
        case .capture: CaptureSection()
        case .session: SessionSection()
        case .branding: BrandingSection()
        case .delivery: DeliverySection()
        case .diagnostics: DiagnosticsSection()
        case .security: SecuritySection()
        }
    }
}

// MARK: - Building blocks

struct AdminGroup<Content: View>: View {
    var title: String
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title.uppercased()).font(Typo.mono(12)).tracking(1.5).foregroundColor(Palette.inkSoft)
                .padding(.top, Spacing.l).padding(.bottom, Spacing.xs)
            Rectangle().fill(Palette.ink).frame(height: 1.5)
            content
        }
    }
}

struct AdminRow<Trailing: View>: View {
    var label: String
    var detail: String? = nil
    @ViewBuilder var trailing: Trailing
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Spacing.s) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(label).font(Typo.body(18))
                    if let detail { Text(detail).font(Typo.body(14)).foregroundColor(Palette.inkSoft) }
                }
                Spacer(minLength: Spacing.s)
                trailing
            }
            .frame(minHeight: 60)
            Rectangle().fill(Palette.rule).frame(height: 1)
        }
    }
}

extension AdminRow where Trailing == Text {
    init(_ label: String, value: String, detail: String? = nil) {
        self.init(label: label, detail: detail) {
            Text(value).font(Typo.mono(15)).foregroundColor(Palette.ink)
        }
    }
}

struct AdminStepper: View {
    var label: String
    var detail: String? = nil
    @Binding var value: Int
    var range: ClosedRange<Int>
    var step = 1
    var unit = ""
    var body: some View {
        AdminRow(label: label, detail: detail) {
            HStack(spacing: 0) {
                stepButton("−", enabled: value - step >= range.lowerBound) { value -= step }
                Text("\(value)\(unit)").font(Typo.mono(17)).monospacedDigit().frame(minWidth: 84)
                stepButton("+", enabled: value + step <= range.upperBound) { value += step }
            }
        }
    }
    private func stepButton(_ s: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(s).font(Typo.title(24)).frame(width: 52, height: 44)
                .overlay(Rectangle().strokeBorder(Palette.ink.opacity(enabled ? 1 : 0.2), lineWidth: 1))
        }
        .buttonStyle(PressFade()).disabled(!enabled)
    }
}

/// Bridges a Double-seconds config value to an Int stepper.
private func seconds(_ b: Binding<Double>) -> Binding<Int> {
    Binding(get: { Int(b.wrappedValue) }, set: { b.wrappedValue = Double($0) })
}

struct AdminToggle: View {
    var label: String
    var detail: String? = nil
    @Binding var isOn: Bool
    var body: some View {
        AdminRow(label: label, detail: detail) { Toggle("", isOn: $isOn).labelsHidden() }
    }
}

struct AdminButton: View {
    var title: String
    var filled = false
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title).font(Typo.label)
                .foregroundColor(filled ? Palette.onInk : Palette.ink)
                .padding(.horizontal, Spacing.m).frame(minHeight: 52)
                .background(filled ? Palette.ink : Color.clear)
                .overlay(Rectangle().strokeBorder(Palette.ink, lineWidth: 1.5))
        }
        .buttonStyle(PressFade())
    }
}

struct AdminField: View {
    var label: String
    var prompt: String
    @Binding var text: String
    var secure = false
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(Typo.body(15)).foregroundColor(Palette.inkSoft)
            Group {
                if secure { SecureField(prompt, text: $text) } else { TextField(prompt, text: $text) }
            }
            .font(Typo.body(19))
            .textInputAutocapitalization(.never)
            .disableAutocorrection(true)
            .padding(.horizontal, 14).frame(minHeight: 52)
            .background(Palette.paperDeep)
        }
        .padding(.vertical, Spacing.xs)
    }
}

// MARK: - Sections

struct FramesSection: View {
    @EnvironmentObject var app: AppModel
    @State private var picking = false
    @State private var message: String?

    private var collections: [(String, [FrameDefinition])] {
        Dictionary(grouping: app.frames.frames, by: \.collection).sorted { $0.key < $1.key }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Guests see enabled frames that need at most \(app.config.selectionCount) photos.")
                .font(Typo.body(17)).foregroundColor(Palette.inkSoft)
            HStack(spacing: Spacing.s) {
                AdminButton(title: "Import frame (folder or PNG)…", filled: true) { picking = true }
                if let message { Text(message).font(Typo.body(15)).foregroundColor(Palette.inkSoft) }
            }
            .padding(.top, Spacing.m)

            ForEach(collections, id: \.0) { name, frames in
                AdminGroup(title: name) {
                    LazyVStack(spacing: 0) { ForEach(frames) { FrameAdminRow(frame: $0, message: $message) } }
                }
            }
        }
        .sheet(isPresented: $picking) {
            FolderPicker { url in
                picking = false
                guard let url else { return }
                importPack(url)
            }
        }
    }

    private func importPack(_ url: URL) {
        do {
            let frame = try app.frames.install(from: url)
            message = "Imported “\(frame.name)”."
        } catch {
            message = "Not a valid frame pack (needs frame.json): \(error.localizedDescription)"
        }
    }
}

private struct FrameAdminRow: View {
    @EnvironmentObject var app: AppModel
    let frame: FrameDefinition
    @Binding var message: String?

    private var isRuntime: Bool { app.frames.isRuntimeInstalled(frame) }
    private var enabled: Binding<Bool> {
        Binding(get: { !app.config.disabledFrameIDs.contains(frame.id) },
                set: { on in
                    if on { app.config.disabledFrameIDs.removeAll { $0 == frame.id } }
                    else if !app.config.disabledFrameIDs.contains(frame.id) { app.config.disabledFrameIDs.append(frame.id) }
                })
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Spacing.s) {
                Group {
                    if let image = app.frames.previewImage(for: frame) {
                        Image(uiImage: image).resizable().scaledToFit()
                    } else {
                        Palette.paperDeep
                    }
                }
                .frame(width: 72, height: 96)
                VStack(alignment: .leading, spacing: 4) {
                    Text(frame.name).font(Typo.title(19))
                    Text("\(frame.id) · v\(frame.version) · \(frame.requiredPhotos) photo\(frame.requiredPhotos == 1 ? "" : "s") · \(isRuntime ? "installed" : "built-in")")
                        .font(Typo.mono(12)).foregroundColor(Palette.inkSoft)
                    if frame.requiredPhotos > app.config.selectionCount {
                        Text("Hidden: needs more photos than guests select").font(Typo.body(13)).foregroundColor(Palette.accent)
                    }
                }
                Spacer()
                if isRuntime {
                    Button("Remove") { remove() }.font(Typo.body(15)).foregroundColor(Palette.accent)
                        .frame(minHeight: 44)
                }
                Toggle("", isOn: enabled).labelsHidden()
            }
            .padding(.vertical, 10)
            Rectangle().fill(Palette.rule).frame(height: 1)
        }
    }

    private func remove() {
        do {
            try app.frames.remove(id: frame.id)
            message = "Removed “\(frame.name)”."
        } catch {
            message = error.localizedDescription
        }
    }
}

struct FolderPicker: UIViewControllerRepresentable {
    var done: (URL?) -> Void
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder, .png])
        picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ vc: UIDocumentPickerViewController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(done: done) }
    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let done: (URL?) -> Void
        init(done: @escaping (URL?) -> Void) { self.done = done }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { done(urls.first) }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { done(nil) }
    }
}

struct CaptureSection: View {
    @EnvironmentObject var app: AppModel
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            AdminGroup(title: "Sequence") {
                AdminStepper(label: "Photos taken", value: Binding(
                    get: { app.config.captureCount },
                    set: { app.config.captureCount = $0; app.config.selectionCount = min(app.config.selectionCount, $0) }),
                    range: 1...10)
                AdminStepper(label: "Photos guests keep", detail: "Frames needing more are hidden. Smaller frames take fewer shots, with the same spares",
                             value: $app.config.selectionCount, range: 1...app.config.captureCount)
                AdminStepper(label: "Countdown", value: $app.config.countdownSeconds, range: 1...10, unit: " s")
            }
            AdminGroup(title: "Camera") {
                AdminRow(label: "Camera") {
                    Picker("", selection: $app.config.cameraPosition) {
                        Text("Front").tag(CameraPositionSetting.front)
                        Text("Back").tag(CameraPositionSetting.back)
                    }
                    .pickerStyle(.segmented).frame(width: 200)
                }
                AdminStepper(label: "Max photo size", detail: "Long edge. Keep ≤ 2048 on iPad Air 2",
                             value: $app.config.captureMaxDimension, range: 1024...4096, step: 256, unit: " px")
                AdminRow(label: "JPEG quality") {
                    HStack {
                        Slider(value: $app.config.jpegQuality, in: 0.6...1, step: 0.05).frame(width: 200)
                        Text("\(Int(app.config.jpegQuality * 100))").font(Typo.mono(15)).frame(width: 40)
                    }
                }
                AdminToggle(label: "Shutter sound", isOn: $app.config.shutterSound)
                AdminToggle(label: "Screen flash", detail: "White flash lights faces for the front camera", isOn: $app.config.screenFlash)
                AdminToggle(label: "Filters", detail: "Let guests pick Mono, Film, Soft", isOn: $app.config.filtersEnabled)
            }
        }
    }
}

struct SessionSection: View {
    @EnvironmentObject var app: AppModel
    @State private var lockBrightness = AppModel.shared.kiosk.brightness != nil
    @State private var brightness = AppModel.shared.kiosk.brightness ?? Double(UIScreen.main.brightness)

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            AdminGroup(title: "Timeouts") {
                AdminStepper(label: "Idle reset", detail: "Abandon a guest session after no touches",
                             value: seconds($app.config.sessionTimeout), range: 30...600, step: 15, unit: " s")
                AdminStepper(label: "QR screen", detail: "Return to welcome after showing the QR",
                             value: seconds($app.config.qrTimeout), range: 15...300, step: 15, unit: " s")
            }
            AdminGroup(title: "Display") {
                AdminToggle(label: "Lock screen brightness", isOn: $lockBrightness)
                if lockBrightness {
                    AdminRow(label: "Brightness") {
                        Slider(value: $brightness, in: 0.1...1).frame(width: 260)
                    }
                }
            }
        }
        .onChange(of: lockBrightness) { app.kiosk.brightness = $0 ? brightness : nil }
        .onChange(of: brightness) { if lockBrightness { app.kiosk.brightness = $0 } }
    }
}

struct BrandingSection: View {
    @EnvironmentObject var app: AppModel
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            AdminGroup(title: "Welcome screen") {
                AdminField(label: "Venue name", prompt: "e.g. Sajin House, Seongsu", text: $app.config.venueName)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Headline (line breaks allowed)").font(Typo.body(15)).foregroundColor(Palette.inkSoft)
                    TextEditor(text: $app.config.headline)
                        .font(Typo.title(24)).frame(height: 110).padding(8).background(Palette.paperDeep)
                }
                .padding(.vertical, Spacing.xs)
                AdminField(label: "Subline", prompt: "Tap anywhere to begin", text: $app.config.welcomeSubline)
            }
        }
    }
}

struct DeliverySection: View {
    @EnvironmentObject var app: AppModel
    @ObservedObject private var uploads = AppModel.shared.uploads
    @State private var url = AppModel.shared.config.backendURL
    @State private var key = Keychain.deviceKey
    @State private var status: String?
    @State private var testing = false
    @State private var testSession: UUID?
    @State private var testState: DeliveryState = .idle

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            AdminGroup(title: "Backend") {
                AdminField(label: "Server URL", prompt: "https://booth.example.com", text: $url)
                    .keyboardType(.URL)
                AdminField(label: "Device key", prompt: "From DEVICE_KEYS on the server", text: $key, secure: true)
                HStack(spacing: Spacing.s) {
                    AdminButton(title: "Save", filled: true) { save() }
                    AdminButton(title: testing ? "Testing…" : "Test connection") { test() }.disabled(testing)
                }
                .padding(.vertical, Spacing.s)
                if let status { Text(status).font(Typo.body(16)).padding(.bottom, Spacing.s) }
            }
            AdminGroup(title: "Retention") {
                AdminStepper(label: "Download link lifetime", detail: "Server deletes photos after this",
                             value: $app.config.retentionHours, range: 1...168, unit: " h")
                AdminStepper(label: "Keep on this iPad", detail: "After a confirmed upload",
                             value: $app.config.localRetentionHours, range: 1...168, unit: " h")
            }
            AdminGroup(title: "Test QR delivery") {
                Text("Uploads a generated test strip through the real queue and shows the real QR once the server confirms it.")
                    .font(Typo.body(16)).foregroundColor(Palette.inkSoft).padding(.vertical, Spacing.s)
                HStack(alignment: .top, spacing: Spacing.l) {
                    AdminButton(title: "Send test strip", filled: true) { sendTest() }
                    testResult
                }
                .padding(.bottom, Spacing.s)
            }
        }
    }

    @ViewBuilder private var testResult: some View {
        switch testState {
        case .idle: EmptyView()
        case .uploading: Text("Uploading…").font(Typo.body(17))
        case .queued(let reason): Text("Queued — \(reason)\n\(uploads.lastError ?? "")").font(Typo.body(16)).foregroundColor(Palette.accent)
        case .ready(let link):
            VStack(alignment: .leading, spacing: Spacing.xs) {
                if let qr = QRCode.image(for: link.absoluteString, size: 200) {
                    Image(uiImage: qr).interpolation(.none).resizable().frame(width: 200, height: 200)
                }
                Text(link.absoluteString).font(Typo.mono(12)).foregroundColor(Palette.inkSoft).textSelection(.enabled)
            }
        }
    }

    private func save() {
        app.config.backendURL = url.trimmingCharacters(in: .whitespacesAndNewlines)
        Keychain.deviceKey = key
        status = UploadQueue.endpoint(app.config.backendURL) == nil && !app.config.backendURL.isEmpty
            ? "That URL doesn't look right — use https://host" : "Saved."
        app.uploads.retryNow()
        RemoteSync.shared.syncNow()
    }

    private func test() {
        save()
        testing = true
        Task {
            status = await RemoteSync.shared.testConnection()
            testing = false
        }
    }

    private func sendTest() {
        save()
        do {
            let id = try TestStrip.makeSession(store: app.sessions, venue: app.config.venueName)
            testSession = id
            app.uploads.enqueue(sessionID: id) { state in testState = state }
        } catch {
            testState = .queued(reason: error.localizedDescription)
        }
    }
}

/// A generated, clearly-labelled strip for "Test QR delivery". Goes through the real session + upload path.
enum TestStrip {
    @MainActor
    static func makeSession(store: SessionStore, venue: String) throws -> UUID {
        let id = UUID()
        let folder = store.makeFolder(for: id)
        let size = CGSize(width: 600, height: 1800)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            UIColor(red: 0.96, green: 0.945, blue: 0.91, alpha: 1).setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            let ink = UIColor(red: 0.07, green: 0.067, blue: 0.06, alpha: 1)
            for i in 0..<4 {
                UIColor(red: 0.92, green: 0.894, blue: 0.843, alpha: 1).setFill()
                ctx.fill(CGRect(x: 36, y: 40 + CGFloat(i) * 380, width: 528, height: 350))
                ("0\(i + 1)" as NSString).draw(at: CGPoint(x: 56, y: 56 + CGFloat(i) * 380),
                    withAttributes: [.font: UIFont.monospacedSystemFont(ofSize: 22, weight: .medium), .foregroundColor: ink])
            }
            let stamp = DateFormatter.localizedString(from: Date(), dateStyle: .medium, timeStyle: .short)
            ("SAJIN — DELIVERY TEST\n\(venue.isEmpty ? "" : venue + "\n")\(stamp)" as NSString)
                .draw(in: CGRect(x: 36, y: 1580, width: 528, height: 200),
                      withAttributes: [.font: UIFont.systemFont(ofSize: 28, weight: .black), .foregroundColor: ink])
        }
        guard let jpeg = image.jpegData(compressionQuality: 0.85) else { throw CocoaError(.fileWriteUnknown) }
        try jpeg.write(to: folder.appendingPathComponent("strip.jpg"))
        try jpeg.write(to: folder.appendingPathComponent("photo-1.jpg"))
        guard var m = SessionStore.manifest(id) else { throw CocoaError(.fileWriteUnknown) }
        m.status = .complete
        m.frameID = "test"
        m.strip = "strip.jpg"
        m.photos = ["photo-1.jpg"]
        SessionStore.save(m)
        return id
    }
}

struct DiagnosticsSection: View {
    @EnvironmentObject var app: AppModel
    @ObservedObject private var uploads = AppModel.shared.uploads
    @ObservedObject private var kiosk = AppModel.shared.kiosk
    @ObservedObject private var sync = RemoteSync.shared
    @ObservedObject private var tether = TetheredCamera.shared
    @State private var testingCamera = false
    @State private var now = Date()
    private let tick = Timer.publish(every: 5, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            AdminGroup(title: "Sessions") {
                AdminRow("Completed", value: "\(StatsStore.completed)")
                AdminRow("Abandoned", value: "\(StatsStore.abandoned)")
            }
            AdminGroup(title: "Upload queue") {
                AdminRow("Waiting to upload", value: "\(uploads.queueLength)\(uploads.isUploading ? " · uploading" : "")")
                AdminRow("Network", value: uploads.isOnline ? "Online" : "Offline")
                AdminRow("Last upload", value: uploads.lastSuccess.map(Self.ago) ?? "—")
                AdminRow("Last error", value: uploads.lastError ?? "—")
                AdminRow("Last sync", value: sync.lastSync.map(Self.ago) ?? "—", detail: sync.lastError)
                HStack { AdminButton(title: "Retry uploads now") { app.uploads.retryNow(); RemoteSync.shared.syncNow() } }
                    .padding(.vertical, Spacing.s)
            }
            AdminGroup(title: "Device") {
                AdminRow("Free disk", value: ByteCountFormatter.string(fromByteCount: Paths.freeDiskBytes, countStyle: .file),
                         detail: app.sessions.isDiskCritical ? "Critically low — new sessions may fail" : nil)
                AdminRow("Battery", value: Self.battery)
                AdminRow("Guided Access", value: kiosk.isGuidedAccessEnabled ? "On" : "Off",
                         detail: kiosk.isGuidedAccessEnabled ? nil : "Triple-click the side button to lock the iPad to Sajin")
                AdminRow("Unclean shutdowns", value: "\(kiosk.uncleanShutdowns)")
                AdminRow("Memory warnings", value: "\(kiosk.memoryWarnings)")
                AdminRow("Uptime", value: Self.duration(now.timeIntervalSince(kiosk.launchedAt)))
                AdminRow("App", value: RemoteSync.appVersion, detail: "\(RemoteSync.hardwareModel) · iPadOS \(UIDevice.current.systemVersion)")
            }
            #if TROLLSTORE
            TrollStoreDiagnostics()
            #endif
            AdminGroup(title: "Camera") {
                AdminRow("USB camera", value: Self.tetherStatus(tether.state),
                         detail: tether.state == .none ? "Canon EOS over a Lightning–USB adapter replaces the iPad camera"
                                                       : "Use MF, or live-view AF set to Quick mode; live AF can take 10 s")
                HStack { AdminButton(title: testingCamera ? "Stop camera test" : "Test camera") { testingCamera.toggle() } }
                    .padding(.vertical, Spacing.s)
                if testingCamera {
                    CameraLivePreview(position: app.config.cameraPosition)
                        .aspectRatio(4 / 3, contentMode: .fit)
                        .frame(maxWidth: 560)
                }
            }
        }
        .onReceive(tick) { now = $0 }
        .onAppear { UIDevice.current.isBatteryMonitoringEnabled = true }
    }

    static func tetherStatus(_ state: TetheredCamera.State) -> String {
        switch state {
        case .none: return "None"
        case .connecting(let name): return "\(name) · reading card…"
        case .ready(let name): return "\(name) · ready"
        }
    }

    static func ago(_ d: Date) -> String {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .short
        return f.localizedString(for: d, relativeTo: Date())
    }

    static func duration(_ t: TimeInterval) -> String {
        let f = DateComponentsFormatter()
        f.allowedUnits = [.day, .hour, .minute]
        f.unitsStyle = .abbreviated
        return f.string(from: t) ?? "—"
    }

    static var battery: String {
        let d = UIDevice.current
        guard d.batteryLevel >= 0 else { return "Unknown" }
        let state: String
        switch d.batteryState {
        case .charging: state = "charging"
        case .full: state = "full"
        case .unplugged: state = "on battery"
        default: state = ""
        }
        return "\(Int(d.batteryLevel * 100))% \(state)"
    }
}

struct SecuritySection: View {
    var onChanged: () -> Void = {}
    @State private var newPIN = ""
    @State private var confirm = ""
    @State private var message: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            AdminGroup(title: "Admin PIN") {
                if AdminPIN.isDefault {
                    Text("The default PIN is still set. Choose your own to continue.")
                        .font(Typo.body(16)).foregroundColor(Palette.accent).padding(.top, Spacing.s)
                }
                AdminField(label: "New PIN (4–8 digits)", prompt: "••••", text: $newPIN, secure: true).keyboardType(.numberPad)
                AdminField(label: "Repeat new PIN", prompt: "••••", text: $confirm, secure: true).keyboardType(.numberPad)
                HStack(spacing: Spacing.s) {
                    AdminButton(title: "Change PIN", filled: true) { change() }
                    if let message { Text(message).font(Typo.body(16)) }
                }
                .padding(.vertical, Spacing.s)
                Text("\(AdminPIN.maxFailures) wrong attempts lock the keypad for \(Int(AdminPIN.lockoutSeconds)) s.")
                    .font(Typo.body(14)).foregroundColor(Palette.inkSoft)
            }
        }
    }

    private func change() {
        guard (4...8).contains(newPIN.count), newPIN.allSatisfy(\.isNumber) else { message = "Use 4–8 digits."; return }
        guard newPIN == confirm else { message = "PINs don't match."; return }
        guard newPIN != AdminPIN.defaultPIN else { message = "Choose a PIN other than the default."; return }
        AdminPIN.change(to: newPIN)
        newPIN = ""; confirm = ""
        message = "PIN changed."
        onChanged()
    }
}

#if TROLLSTORE
/// TIPA builds only. The standard build never references TrollStoreSupport.
private struct TrollStoreDiagnostics: View {
    @State private var enabled = TrollStoreSupport.batteryHealthEnabled
    var body: some View {
        AdminGroup(title: "TrollStore") {
            AdminRow("Installed via TrollStore", value: TrollStoreSupport.isInstalledViaTrollStore ? "Yes" : "No")
            AdminToggle(label: "Battery health (TrollStore, untested)", isOn: $enabled)
            if enabled {
                let h = TrollStoreSupport.batteryHealth()
                AdminRow("Battery temperature", value: h?.temperatureCelsius.map { String(format: "%.1f °C", $0) } ?? "—")
                AdminRow("Charge cycles", value: h?.cycleCount.map(String.init) ?? "—")
                AdminRow("Capacity", value: h?.capacityPercent.map { "\($0)%" } ?? "—")
            }
        }
        .onChange(of: enabled) { TrollStoreSupport.batteryHealthEnabled = $0 }
    }
}
#endif
