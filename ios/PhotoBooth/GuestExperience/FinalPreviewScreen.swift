import SwiftUI

struct FinalPreviewScreen: View {
    @EnvironmentObject var app: AppModel
    var body: some View { Text("FinalPreviewScreen").font(Typo.display(48)).foregroundColor(Palette.ink) }
}
