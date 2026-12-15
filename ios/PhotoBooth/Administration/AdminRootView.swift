import SwiftUI

/// Hidden entry: long-press the top-right corner. Stub: admin agent adds PIN gate and settings.
struct AdminEntryHotspot: View {
    @EnvironmentObject var app: AppModel
    var body: some View {
        Color.clear.frame(width: 88, height: 88).contentShape(Rectangle())
            .onLongPressGesture(minimumDuration: 3) { app.isAdminPresented = true }
    }
}

struct AdminRootView: View {
    @EnvironmentObject var app: AppModel
    var body: some View { Button("Close") { app.isAdminPresented = false } }
}
