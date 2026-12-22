import SwiftUI

@main
struct MikeyApp: App {
    var body: some Scene { WindowGroup { HomeView() } }
}
struct HomeView: View {
    @State private var practice = ""
    @Environment(\.horizontalSizeClass) private var sizeClass
    var body: some View {
        GeometryReader { geo in
            ScrollView {
                VStack(alignment:.leading,spacing:24) {
                    HStack(alignment:.center,spacing:12) {
                        Image(systemName:"keyboard.fill")
                            .font(.system(size:28,weight:.semibold))
                            .foregroundStyle(.white).frame(width:58,height:58)
                            .background(LinearGradient(colors:[.purple,.cyan],startPoint:.topLeading,endPoint:.bottomTrailing),in:RoundedRectangle(cornerRadius:17))
                        VStack(alignment:.leading,spacing:3) {
                            Text("Mikey").font(.system(size:34,weight:.bold,design:.rounded))
                            Text("Version 2.4.1 · English + العربية").font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    let wide=geo.size.width>620
                    if wide {
                        HStack(alignment:.top,spacing:20) { practiceCard.frame(maxWidth:.infinity); setupCard.frame(maxWidth:.infinity) }
                    } else { practiceCard; setupCard }
                    VStack(alignment:.leading,spacing:8){
                        Text("Clipboard privacy").font(.headline)
                        Text("Full Access is optional and only needed to read copied text. Mikey has no network code. Saved clips remain on your device; use the clipboard panel to delete them.")
                        Text("iOS may reserve screen edges or replace custom keyboards in protected fields.").foregroundStyle(.secondary)
                    }.font(.subheadline)
                }.padding(24).frame(maxWidth:1100,alignment:.leading).frame(maxWidth:.infinity)
            }
        }.background(Color(uiColor:.systemGroupedBackground))
        .scrollDismissesKeyboard(.never)
    }
    private var practiceCard: some View {
        VStack(alignment:.leading,spacing:12){
            Label("Live preview & setup",systemImage:"slider.horizontal.3").font(.title2.bold())
            Text("Tap below, switch to Mikey, then tap Settings (the gear). Open Resize, adjust Height or Width, or tap any key and drag it horizontally. Reset all restores the standard full-width geometry and neutral system-adaptive colors on every display; your saved items and typing preferences stay intact. Swipe across letters to enter a word. In Arabic, hold a letter for related forms, or hold the diacritic key beside Space and slide to a mark. Hold Space to enter cursor trackpad mode. Slide from Shift to a letter for a capital. Conservative English autocorrection and live bilingual suggestions are available in Typing options. In Clipboard, choose Save typed email after entering or selecting your address; saved emails appear in email fields. Apple password AutoFill remains in the system keyboard. Tap the smiley beside the globe for emoji search and tones; tap ABC or أبج in that same bottom-row position to return, or Themes for Kaneki artwork and your own copied photo.").foregroundStyle(.secondary)
            TextEditor(text:$practice).frame(minHeight:100).padding(5).background(Color(uiColor:.secondarySystemBackground),in:RoundedRectangle(cornerRadius:12)).overlay(RoundedRectangle(cornerRadius:12).stroke(.secondary.opacity(0.25)))
            Button("Clear practice text"){practice=""}.font(.subheadline)
        }.padding(18).frame(maxWidth:.infinity,alignment:.leading).background(Color(uiColor:.secondarySystemGroupedBackground),in:RoundedRectangle(cornerRadius:20))
    }
    private var setupCard: some View {
        VStack(alignment:.leading,spacing:12){
            Label("Enable Mikey",systemImage:"keyboard").font(.title2.bold())
            Text("1. Settings → General → Keyboard → Keyboards.")
            Text("2. Add New Keyboard → Mikey English and Mikey العربية. Enable both.")
            Text("3. Use the system globe to select the two separate Mikey entries. Tap the Mikey globe to switch to the next enabled keyboard; hold for more options.")
            Text("4. For clipboard only, tap Mikey in Settings and enable Allow Full Access.")
            Text("Unfold your Duo and use the toolbar layout button to switch between full width and split. Each display and landscape orientation has independent sizing; both split spacebars and other keys can be adjusted in Settings.").font(.footnote).foregroundStyle(.secondary)
        }.padding(18).frame(maxWidth:.infinity,alignment:.leading).background(Color(uiColor:.secondarySystemGroupedBackground),in:RoundedRectangle(cornerRadius:20))
    }
}
