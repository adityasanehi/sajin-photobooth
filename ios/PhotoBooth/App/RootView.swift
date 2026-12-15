import SwiftUI

struct RootView: View {
    @EnvironmentObject var app: AppModel

    var body: some View {
        ZStack {
            Palette.paper.ignoresSafeArea()
            screen
                .transition(Motion.screenTransition)
                .id(app.screen)
        }
        .statusBarHidden(true)
        .overlay(AdminEntryHotspot(), alignment: .topTrailing)
        .fullScreenCover(isPresented: $app.isAdminPresented) {
            AdminRootView().environmentObject(app)
        }
    }

    @ViewBuilder private var screen: some View {
        switch app.screen {
        case .welcome: WelcomeScreen()
        case .frames: FrameGalleryScreen()
        case .camera: CameraScreen()
        case .select: PhotoSelectScreen()
        case .preview: FinalPreviewScreen()
        case .delivery: DeliveryScreen()
        }
    }
}
