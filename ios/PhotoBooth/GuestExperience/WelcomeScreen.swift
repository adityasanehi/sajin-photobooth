import SwiftUI

struct WelcomeScreen: View {
    @EnvironmentObject var app: AppModel
    var body: some View { Text("WelcomeScreen").font(Typo.display(48)).foregroundColor(Palette.ink) }
}
