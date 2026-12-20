import SwiftUI
@main
struct ProbeApp: App {
    var body: some Scene {
        WindowGroup { ProbeView() }
    }
}
struct ProbeView:View {
    private let cases=Array("ضصثقفغعهخحجشسيبلاتنمكةءظطذدزروى").map(String.init)+["MARKS"]
    @State private var index=0
    @State private var editor=""
    @FocusState private var focused:Bool
    var body: some View {
        VStack(spacing:16){
            Text(String(format:"%02d",index+1)+" · "+cases[index]).font(.largeTitle.bold()).accessibilityIdentifier("probe-status")
            Button("Next key"){index=min(index+1,cases.count-1);editor="";focused=true}.accessibilityIdentifier("next-key")
            TextField("Probe",text:$editor).textFieldStyle(.roundedBorder).font(.title).focused($focused)
                .autocorrectionDisabled().textInputAutocapitalization(.never).accessibilityIdentifier("probe-editor")
            Spacer()
        }.padding().onAppear{focused=true}
    }
}
