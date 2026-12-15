import SwiftUI

struct PhotoSelectScreen: View {
    @EnvironmentObject var app: AppModel
    var body: some View { Text("PhotoSelectScreen").font(Typo.display(48)).foregroundColor(Palette.ink) }
}
