import SwiftUI

struct FrameGalleryScreen: View {
    @EnvironmentObject var app: AppModel
    var body: some View { Text("FrameGalleryScreen").font(Typo.display(48)).foregroundColor(Palette.ink) }
}
