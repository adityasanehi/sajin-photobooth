import SwiftUI
import Combine

/// Hidden entry: long-press the top-right corner for 3 s.
struct AdminEntryHotspot: View {
    @EnvironmentObject var app: AppModel
    var body: some View {
        Color.clear.frame(width: 88, height: 88).contentShape(Rectangle())
            .onLongPressGesture(minimumDuration: 3) { app.isAdminPresented = true }
            .accessibilityHidden(true)
    }
}

/// PIN gate, then the console. A fresh instance (locked) every time the cover is presented.
struct AdminRootView: View {
    @EnvironmentObject var app: AppModel
    @State private var unlocked = false
    @State private var mustChangePIN = AdminPIN.isDefault

    var body: some View {
        ZStack {
            Palette.paper.ignoresSafeArea()
            if unlocked && mustChangePIN {
                // The shipped default is public knowledge: require a new PIN before anything else.
                VStack(alignment: .leading, spacing: 0) {
                    Text("Set an admin PIN").font(Typo.display(56))
                    SecuritySection(onChanged: { mustChangePIN = false })
                    Button("Cancel") { app.isAdminPresented = false }
                        .font(Typo.title(17)).frame(minHeight: 44).padding(.top, Spacing.m)
                }
                .frame(maxWidth: 560).padding(Spacing.l)
            } else if unlocked {
                AdminConsole()
            } else {
                PINPad(onUnlock: { unlocked = true }, onCancel: { app.isAdminPresented = false })
            }
        }
        .statusBarHidden(true)
    }
}

struct PINPad: View {
    var onUnlock: () -> Void
    var onCancel: () -> Void

    @State private var entry = ""
    @State private var message = "Enter admin PIN"
    @State private var lockedUntil: Date?
    @State private var now = Date()
    @State private var shake = false
    private let tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    private var lockRemaining: Int {
        guard let lockedUntil else { return 0 }
        return max(0, Int(lockedUntil.timeIntervalSince(now).rounded(.up)))
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("SAJIN / ADMIN").font(Typo.mono(13)).tracking(2).foregroundColor(Palette.inkSoft)
                Spacer()
                Button("Cancel", action: onCancel).font(Typo.title(17)).foregroundColor(Palette.ink)
                    .frame(minWidth: 88, minHeight: 44)
            }
            .padding(.horizontal, 40).padding(.top, 28)

            Spacer()
            Text(lockRemaining > 0 ? "Locked — try again in \(lockRemaining) s" : message)
                .font(Typo.body(19)).foregroundColor(lockRemaining > 0 ? Palette.accent : Palette.inkSoft)
                .padding(.bottom, 24)
            HStack(spacing: 18) {
                ForEach(0..<max(4, entry.count), id: \.self) { i in
                    Circle()
                        .strokeBorder(Palette.ink, lineWidth: 1.5)
                        .background(Circle().fill(i < entry.count ? Palette.ink : Color.clear))
                        .frame(width: 16, height: 16)
                }
            }
            .offset(x: shake ? -10 : 0)
            .padding(.bottom, 44)

            VStack(spacing: 0) {
                ForEach([["1", "2", "3"], ["4", "5", "6"], ["7", "8", "9"], ["⌫", "0", "OK"]], id: \.self) { row in
                    HStack(spacing: 0) {
                        ForEach(row, id: \.self) { key in
                            Button { press(key) } label: {
                                Text(key)
                                    .font(key.count == 1 && key != "⌫" ? Typo.display(40) : Typo.title(22))
                                    .monospacedDigit()
                                    .foregroundColor(Palette.ink)
                                    .frame(width: 112, height: 88)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(PressFade())
                            .accessibilityLabel(key == "⌫" ? "Delete" : key)
                        }
                    }
                }
            }
            .disabled(lockRemaining > 0)
            .opacity(lockRemaining > 0 ? 0.3 : 1)
            Spacer()
        }
        .onReceive(tick) { now = $0 }
        .onAppear {
            let r = AdminPIN.lockout.remaining(now: Date())
            if r > 0 { lockedUntil = Date().addingTimeInterval(r) }
        }
    }

    private func press(_ key: String) {
        switch key {
        case "⌫": if !entry.isEmpty { entry.removeLast() }
        case "OK": submit()
        default:
            guard entry.count < 8 else { return }
            entry.append(key)
        }
    }

    private func submit() {
        guard entry.count >= 4 else { return }
        let result = AdminPIN.verify(entry)
        entry = ""
        switch result {
        case .ok: onUnlock()
        case .wrong(let left):
            message = "Wrong PIN — \(left) attempt\(left == 1 ? "" : "s") left"
            wiggle()
        case .locked(let s):
            lockedUntil = Date().addingTimeInterval(TimeInterval(s))
            now = Date()
            wiggle()
        }
    }

    private func wiggle() {
        withAnimation(.default.repeatCount(3, autoreverses: true).speed(4)) { shake = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { shake = false }
        UINotificationFeedbackGenerator().notificationOccurred(.error)
    }
}

/// Plain press feedback without the default blue highlight.
struct PressFade: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.35 : 1)
    }
}
