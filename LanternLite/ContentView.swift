import SwiftUI

struct ContentView: View {
    var body: some View {
        ZStack {
            Color(red: 0.06, green: 0.06, blue: 0.09).ignoresSafeArea()
            VStack(spacing: 18) {
                Image(systemName: "sparkles")
                    .font(.system(size: 54, weight: .semibold))
                    .foregroundStyle(Color(red: 0.94, green: 0.65, blue: 0.35))
                Text("Lantern Lite")
                    .font(.largeTitle.weight(.bold))
                    .foregroundStyle(.white)
                Text("Build pipeline works.\nThis is the iOS proof of concept.")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.white.opacity(0.7))
                Text("v0.1 \u{00B7} \(ProcessInfo.processInfo.operatingSystemVersionString)")
                    .font(.footnote.monospaced())
                    .foregroundStyle(.white.opacity(0.4))
                    .padding(.top, 8)
            }
            .padding(28)
        }
    }
}

#Preview {
    ContentView()
}
