import SwiftUI

@main
struct DuoGlowApp: App {
    var body: some Scene {
        WindowGroup { HomeView() }
    }
}

struct HomeView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 12) {
                    Text("DuoGlow").font(.system(size: 46, weight: .heavy, design: .rounded))
                    Text("Your keyboard. Your rules.").font(.title3).foregroundStyle(.secondary)
                    HStack(spacing: 5) {
                        ForEach(Array("GLOW").indices, id: \.self) { index in
                            Text(String(Array("GLOW")[index]))
                                .font(.system(size: 25, weight: .semibold, design: .rounded))
                                .frame(maxWidth: .infinity).frame(height: 54)
                                .background(RoundedRectangle(cornerRadius: 12).fill(Color(hue: Double(index) / 4, saturation: 0.75, brightness: 0.85).opacity(0.24)))
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 12) {
                    Text("Set up your keyboard").font(.title2.bold())
                    Label("Open Settings → General → Keyboard → Keyboards.", systemImage: "1.circle")
                    Label("Tap Add New Keyboard, then DuoGlow.", systemImage: "2.circle")
                    Label("In any text field, hold the globe and choose DuoGlow.", systemImage: "3.circle")
                    Label("Tap the gear on DuoGlow to adjust size, keys and lighting.", systemImage: "4.circle")
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text("Built for both screens").font(.headline)
                    Text("English + العربية • customizable spacebar and key widths • automatic wide-screen split • animated or static RGB.")
                    Text("No Full Access needed. All settings are stored inside the keyboard extension.").font(.footnote).foregroundStyle(.secondary)
                    Text("Some secure fields and apps use the system keyboard instead.").font(.footnote).foregroundStyle(.secondary)
                }
            }.padding(24)
        }
    }
}
