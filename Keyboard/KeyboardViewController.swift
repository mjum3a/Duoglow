import UIKit

final class KeyboardViewController: UIInputViewController {
    private struct Profile: Codable {
        var height: Double = 285
        var horizontalInset: Double = 0
        var gap: Double = 4
        var font: Double = 22
        var space: Double = 5.0
        var mode: Int = 1 // automatic, full, split
        var keyWidths: [String: Double] = [:]
    }
    private enum Page: Equatable { case letters, numbers, symbols }
    private enum Panel: Equatable { case typing, clipboard, emoji }
    private struct Clip: Codable { var text: String; var pinned: Bool = false }
    private var panel: Panel = .typing
    private var clips: [Clip] = []
    private var clipMessage = ""
    private var emojiCategory = 0
    private var theme = 0
    private var suggestionsEnabled = true
    private var suggestions: [UIButton] = []
    private let checker = UITextChecker()
    private var suggestionTimer: Timer?
    private var previewHolder: UIView?
    private var previewHeight: NSLayoutConstraint?
    
    private var settingsTab = 0
    private var widthPercent: Double {
        get { prefs.object(forKey: isWide ? "wideWidth" : "coverWidth") as? Double ?? 100 }
        set { prefs.set(newValue, forKey: isWide ? "wideWidth" : "coverWidth") }
    }
    private let themeNames = ["Automatic", "Frost", "Graphite", "Kaneki • Crimson", "Night Circuit", "Aurora", "Ocean", "Sakura", "Ember", "Gold"]
    private struct Palette {
        let bg: UInt32; let keys: UInt32; let special: UInt32; let text: UInt32; let accent: UInt32
    }
    private func hex(_ n: UInt32) -> UIColor {
        UIColor(red: CGFloat((n >> 16) & 255)/255, green: CGFloat((n >> 8) & 255)/255, blue: CGFloat(n & 255)/255, alpha: 1)
    }
    private var palette: Palette {
        switch theme {
        case 1: return Palette(bg:0xDEE2E8, keys:0xFFFFFF, special:0xBCC5D2,text:0x18202D,accent:0x536D9D)
        case 2: return Palette(bg:0x202228, keys:0x41444C,special:0x30333C,text:0xF5F6FA,accent:0xA5B2CD)
        case 3: return Palette(bg:0x101015,keys:0x26252C,special:0x9C1633,text:0xF5F2F2,accent:0xEF344E)
        case 4: return Palette(bg:0x080E1C,keys:0x14243A,special:0x233C67,text:0xE4F9FF,accent:0x39E8F5)
        case 5: return Palette(bg:0x14212E,keys:0x243B4A,special:0x345263,text:0xEDF8FF,accent:0x66EAC6)
        case 6: return Palette(bg:0x12293A,keys:0x20526C,special:0x316A86,text:0xE3F5FF,accent:0x84D9FF)
        case 7: return Palette(bg:0x3D253D,keys:0x68435C,special:0x905B78,text:0xFFF1F6,accent:0xFFB5CD)
        case 8: return Palette(bg:0x231712,keys:0x442920,special:0x7E3825,text:0xFFE4D0,accent:0xFF864B)
        case 9: return Palette(bg:0x171712,keys:0x303023,special:0x615331,text:0xFCF1CB,accent:0xE5BA61)
        default: return darkMode ? Palette(bg:0x25262B,keys:0x41434A,special:0x33353B,text:0xF5F5F7,accent:0xA6B7D7) : Palette(bg:0xD5D9E1,keys:0xFFFFFF,special:0xBBC2CE,text:0x151822,accent:0x416AA0)
        }
    }
    private var prefs = UserDefaults.standard
    private var compact = Profile()
    private var wide = Profile(height: 300)
    private var isWide = false
    private var rgb = 0
    private var speed: Double = 0.35
    private var haptic = false
    private var dark = 0 // system, light, dark
    private var arabic = false
    private var shifted = false
    private var caps = false
    private var lastShift: Date?
    private var page: Page = .letters
    private var settingsOpen = false
    private var lastWidth: CGFloat = 0
    private var heightConstraint: NSLayoutConstraint?
    private var stack: UIStackView?
    private var rgbKeys: [UIButton] = []
    private var timer: Timer?
    private var deleteTimer: Timer?
    private var phase: CGFloat = 0
    private var selectedKey = "a"
    private var profile: Profile {
        get { isWide ? wide : compact }
        set { if isWide { wide = newValue } else { compact = newValue }; persist() }
    }
    private var darkMode: Bool { dark == 2 || (dark == 0 && traitCollection.userInterfaceStyle == .dark) }
    private var keyFill: UIColor { hex(palette.keys) }
    private var ink: UIColor { hex(palette.text) }

    override func viewDidLoad() {
        super.viewDidLoad()
        if let data = prefs.data(forKey: "compact"), let value = try? JSONDecoder().decode(Profile.self, from: data) { compact = value }
        if let data = prefs.data(forKey: "wide"), let value = try? JSONDecoder().decode(Profile.self, from: data) { wide = value }
        if !prefs.bool(forKey: "v2FullWidthMigration") {
            compact.mode = 1; wide.mode = 1; compact.horizontalInset = 0; wide.horizontalInset = 0
            prefs.set(true, forKey: "v2FullWidthMigration")
        }
        theme = prefs.integer(forKey: "themeV2")
        suggestionsEnabled = prefs.object(forKey: "suggestionsEnabled") as? Bool ?? true
        if let data = prefs.data(forKey: "savedClipsV2"), let saved = try? JSONDecoder().decode([Clip].self, from: data) { clips = saved }
        rgb = prefs.integer(forKey: "rgb")
        speed = prefs.object(forKey: "speed") as? Double ?? 0.35
        haptic = prefs.bool(forKey: "haptic")
        dark = prefs.integer(forKey: "dark")
        arabic = prefs.bool(forKey: "arabic")
        persist()
        isWide = view.bounds.width >= 560
        heightConstraint = view.heightAnchor.constraint(equalToConstant: CGFloat(profile.height))
        heightConstraint?.priority = UILayoutPriority(999)
        heightConstraint?.isActive = true
        rebuild()
    }
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let width = view.bounds.width
        guard width > 0, abs(width - lastWidth) > 12 else { return }
        lastWidth = width
        let next = width >= 560
        if next != isWide { isWide = next; updateHeight(); rebuild() }
        else if settingsOpen { refreshPreview() }
    }
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        startRGB()
    }
    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        stopRGB(); deleteTimer?.invalidate(); deleteTimer = nil; suggestionTimer?.invalidate(); suggestionTimer = nil
    }
    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if previousTraitCollection?.userInterfaceStyle != traitCollection.userInterfaceStyle { rebuild() }
    }
    private func persist() {
        if let d = try? JSONEncoder().encode(compact) { prefs.set(d, forKey: "compact") }
        if let d = try? JSONEncoder().encode(wide) { prefs.set(d, forKey: "wide") }
        prefs.set(rgb, forKey: "rgb"); prefs.set(speed, forKey: "speed")
        prefs.set(haptic, forKey: "haptic"); prefs.set(dark, forKey: "dark"); prefs.set(arabic, forKey: "arabic")
        prefs.set(theme, forKey: "themeV2"); prefs.set(suggestionsEnabled, forKey: "suggestionsEnabled")
    }
    private func updateHeight() { heightConstraint?.constant = settingsOpen ? 440 : CGFloat(profile.height) }
    private var letterRows: [[String]] {
        if arabic { return [["ض","ص","ث","ق","ف","غ","ع","ه","خ","ح","ج"],["ش","س","ي","ب","ل","ا","ت","ن","م","ك","ط"],["ئ","ء","ؤ","ر","لا","ى","ة","و","ز","ظ","د","ذ"]] }
        return [Array("qwertyuiop").map(String.init), Array("asdfghjkl").map(String.init), Array("zxcvbnm").map(String.init)]
    }
    private var rows: [[String]] {
        let nums = arabic ? Array("١٢٣٤٥٦٧٨٩٠").map(String.init) : Array("1234567890").map(String.init)
        switch page {
        case .letters: return letterRows
        case .numbers: return [nums, ["-","/",":",";","(",")","$","&","@","\""], [".",",","?","!","'","%","+","="]]
        case .symbols: return [["[","]","{","}","#","%","^","*","+","="],["_","\\","|","~","<",">","€","£","¥","•"],[".","،","؟","!","’","÷","×","₿"]]
        }
    }
    private func rebuild() {
        stopRGB()
        view.subviews.forEach { $0.removeFromSuperview() }
        rgbKeys.removeAll(); suggestions.removeAll(); previewHolder = nil
        view.backgroundColor = hex(palette.bg)
        updateHeight()
        if settingsOpen { makeSettings(); return }
        if panel == .clipboard { makeClipboard(); return }
        if panel == .emoji { makeEmoji(); return }
        makeKeyboard(in: view, preview: false)
        startRGB(); scheduleSuggestions()
    }
    private func makeKeyboard(in holder: UIView, preview: Bool) {
        let p = profile
        let root = UIStackView(); root.axis = .vertical; root.spacing = CGFloat(p.gap); root.distribution = .fill
        root.translatesAutoresizingMaskIntoConstraints = false; holder.addSubview(root)
        let ratio = CGFloat(widthPercent / 100)
        NSLayoutConstraint.activate([
            root.topAnchor.constraint(equalTo: holder.topAnchor, constant: 3),
            root.bottomAnchor.constraint(equalTo: holder.bottomAnchor, constant: -4),
            root.centerXAnchor.constraint(equalTo: holder.centerXAnchor),
            root.widthAnchor.constraint(equalTo: holder.widthAnchor, multiplier: ratio, constant: -CGFloat(p.horizontalInset * 2))
        ])
        let toolbar = UIStackView(); toolbar.axis = .horizontal; toolbar.spacing = 5; toolbar.alignment = .fill
        toolbar.heightAnchor.constraint(equalToConstant: preview ? 23 : 34).isActive = true
        for (id, symbol) in [("clipboard","clipboard"),("emoji","face.smiling"),("settings","slider.horizontal.3")] {
            let b = toolButton(symbol, label:id.capitalized) { [weak self] in self?.press(id) }
            b.widthAnchor.constraint(equalToConstant: preview ? 26 : 36).isActive = true
            b.isUserInteractionEnabled = !preview; toolbar.addArrangedSubview(b)
        }
        let suggestionStack=UIStackView(); suggestionStack.axis = .horizontal; suggestionStack.distribution = .fillEqually; suggestionStack.spacing=2
        let samples = arabic ? ["مرحبا","كيف","شكراً"] : ["the","you","and"]
        for sample in samples {
            let b = UIButton(type:.system); b.setTitle(preview ? sample : "",for:.normal); b.setTitleColor(ink,for:.normal)
            b.titleLabel?.font = .systemFont(ofSize:preview ? 12 : 15,weight:.medium)
            b.titleLabel?.adjustsFontSizeToFitWidth=true
            b.addAction(UIAction { [weak self, weak b] _ in if let text=b?.currentTitle, !text.isEmpty { self?.acceptSuggestion(text) } }, for:.touchUpInside)
            b.isUserInteractionEnabled = !preview
            if !preview { suggestions.append(b) }; suggestionStack.addArrangedSubview(b)
        }
        toolbar.addArrangedSubview(suggestionStack)
        let layoutButton=toolButton("arrow.left.and.right",label:"Switch full or split layout"){ [weak self] in
            guard let self=self else{return}; self.profile.mode = self.profile.mode == 2 ? 1 : 2; self.rebuild()
        }; layoutButton.widthAnchor.constraint(equalToConstant:preview ? 26:36).isActive=true; layoutButton.isUserInteractionEnabled = !preview
        toolbar.addArrangedSubview(layoutButton); root.addArrangedSubview(toolbar)
        let keyboard = UIStackView(); keyboard.axis = .vertical; keyboard.spacing = CGFloat(p.gap); keyboard.distribution = .fillEqually
        root.addArrangedSubview(keyboard)
        let split = isWide && (p.mode == 0 || p.mode == 2)
        let activeRows = preview ? letterRows : rows
        for (index, letters) in activeRows.enumerated() {
            var keys = letters.map { ($0, $0, p.keyWidths[$0] ?? 1) }
            if index == 2 {
                if !arabic || (!preview && page != .letters) { keys.insert(("shift", page == .letters || preview ? "⇧" : (page == .numbers ? "#+=" : "123"), 1.35), at: 0) }
                keys.append(("delete","⌫",1.35))
            }
            let stagger = !arabic && (preview || page == .letters) && index == 1 && !split
            keyboard.addArrangedSubview(makeRow(keys, split: split, stagger: stagger, preview: preview))
        }
        let bottom: [(String,String,Double)] = [
            ("page", preview || page == .letters ? "123" : (arabic ? "أبج" : "ABC"),1.35),
            ("globe","",0.9),("lang",arabic ? "EN" : "عربي",1.12),
            ("space",arabic ? "العربية" : "English",p.space),("period",arabic ? "،" : ".",0.78),("return","",1.5)
        ]
        keyboard.addArrangedSubview(makeRow(bottom, split: false, preview: preview))
    }
    private func toolButton(_ symbol: String, label: String, action: @escaping ()->Void) -> UIButton {
        let b=UIButton(type:.system); b.setImage(UIImage(systemName:symbol),for:.normal); b.tintColor=hex(palette.accent)
        b.accessibilityLabel=label; b.backgroundColor=hex(palette.special).withAlphaComponent(0.65); b.layer.cornerRadius=9
        b.addAction(UIAction{ _ in action() },for:.touchUpInside); return b
    }
    private func makeRow(_ entries: [(String,String,Double)], split: Bool, stagger: Bool = false, preview: Bool = false) -> UIView {
        let row = UIStackView(); row.semanticContentAttribute = .forceLeftToRight; row.axis = .horizontal; row.spacing = CGFloat(profile.gap); row.alignment = .fill
        var weighted: [(UIView,CGFloat)] = []
        func addSpacer(_ weight:CGFloat) { let space=UIView(); row.addArrangedSubview(space); weighted.append((space,weight)) }
        if stagger { addSpacer(0.45) }
        for (i, entry) in entries.enumerated() {
            if split && i == entries.count / 2 { addSpacer(1.9) }
            let btn = makeKey(id: entry.0, label: entry.1, preview: preview)
            row.addArrangedSubview(btn); weighted.append((btn, CGFloat(max(0.4, entry.2))))
        }
        if stagger { addSpacer(0.45) }
        if let first = weighted.first {
            for item in weighted.dropFirst() {
                let c = item.0.widthAnchor.constraint(equalTo: first.0.widthAnchor, multiplier: item.1 / first.1)
                c.priority = UILayoutPriority(999); c.isActive = true
            }
        }
        return row
    }
    private func makeKey(id: String, label: String, preview: Bool = false) -> UIButton {
        let btn = UIButton(type: .system); btn.accessibilityIdentifier = id
        let symbols = ["globe":"globe","delete":"delete.left","return":"return","shift": (shifted || caps ? "shift.fill" : "shift")]
        let special = ["page","globe","lang","return","shift","delete"].contains(id)
        let iconAllowed = id != "shift" || page == .letters || preview
        if let name = symbols[id], iconAllowed {
            btn.setImage(UIImage(systemName:name,withConfiguration:UIImage.SymbolConfiguration(pointSize:preview ? 13 : 19,weight:.regular)),for:.normal)
            btn.tintColor=ink
        } else {
            let displayed = (!arabic && (page == .letters || preview) && (shifted || caps) && id.count == 1) ? label.uppercased() : label
            btn.setTitle(displayed, for: .normal)
        }
        btn.accessibilityLabel = ["globe":"Next keyboard","delete":"Delete","return":"Return","shift":"Shift or symbols","space":"Space","lang":"Switch language","page":"Numbers or letters"][id] ?? label
        btn.setTitleColor(ink, for: .normal)
        let size = CGFloat(profile.font) * (preview ? 0.66 : 1)
        btn.titleLabel?.font = .systemFont(ofSize: size * (special || id == "space" ? 0.72 : 1), weight: .regular)
        btn.titleLabel?.adjustsFontSizeToFitWidth = true; btn.titleLabel?.minimumScaleFactor = 0.5
        btn.setContentCompressionResistancePriority(.defaultLow, for: .horizontal); btn.setContentHuggingPriority(.defaultLow, for: .horizontal)
        btn.backgroundColor = special ? hex(palette.special) : keyFill
        btn.layer.cornerRadius = preview ? 6 : 9; btn.layer.borderWidth = theme == 3 || theme >= 4 ? 0.8 : 0
        btn.layer.borderColor = hex(palette.accent).withAlphaComponent(0.5).cgColor
        btn.layer.shadowColor=UIColor.black.cgColor; btn.layer.shadowOpacity=0.18; btn.layer.shadowRadius=0; btn.layer.shadowOffset=CGSize(width:0,height:1)
        btn.isUserInteractionEnabled = !preview
        btn.addAction(UIAction { [weak self] _ in self?.press(id) }, for: .touchUpInside)
        if !preview && id == "delete" {
            let hold = UILongPressGestureRecognizer(target: self, action: #selector(holdDelete(_:)))
            hold.minimumPressDuration = 0.4; btn.addGestureRecognizer(hold)
        }
        if !preview && id == "space" {
            let pan = UIPanGestureRecognizer(target:self,action:#selector(spacePan(_:))); btn.addGestureRecognizer(pan)
        }
        if !preview, let variants = alternates[id] {
            btn.menu=UIMenu(children:variants.map{ value in UIAction(title:value){ [weak self] _ in self?.textDocumentProxy.insertText(value); self?.scheduleSuggestions() } })
        }
        rgbKeys.append(btn); return btn
    }
    private var alternates: [String:[String]] {
        ["ا":["أ","إ","آ","ٱ"],"ي":["ى","ئ"],"ه":["ة"],"و":["ؤ"],"ل":["لا","لأ","لإ"],"a":["á","à","â","ä","æ"],"e":["é","è","ê","ë"],"i":["í","ì","î","ï"],"o":["ó","ò","ô","ö"],"u":["ú","ù","û","ü"],"n":["ñ"],"c":["ç"]]
    }
    @objc private func spacePan(_ g: UIPanGestureRecognizer) {
        let delta=g.translation(in:g.view).x
        let n=Int(delta/14)
        if n != 0 { textDocumentProxy.adjustTextPosition(byCharacterOffset:n); g.setTranslation(.zero,in:g.view) }
    }
    @objc private func holdDelete(_ recognizer: UILongPressGestureRecognizer) {
        if recognizer.state == .began {
            textDocumentProxy.deleteBackward()
            deleteTimer?.invalidate()
            deleteTimer = Timer.scheduledTimer(withTimeInterval: 0.11, repeats: true) { [weak self] _ in self?.textDocumentProxy.deleteBackward() }
        } else if recognizer.state == .ended || recognizer.state == .cancelled || recognizer.state == .failed {
            deleteTimer?.invalidate(); deleteTimer = nil
        }
    }
    private func press(_ id: String) {
        if haptic { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
        switch id {
        case "delete": textDocumentProxy.deleteBackward()
        case "space": textDocumentProxy.insertText(" ")
        case "return": textDocumentProxy.insertText("\n")
        case "period": textDocumentProxy.insertText(arabic ? "،" : ".")
        case "globe": advanceToNextInputMode()
        case "lang": arabic.toggle(); shifted = false; caps = false; page = .letters; persist(); rebuild()
        case "settings": settingsOpen = true; selectedKey = arabic ? "ا" : "a"; settingsTab=0; rebuild()
        case "clipboard": panel = .clipboard; clipMessage=""; rebuild()
        case "emoji": panel = .emoji; rebuild()
        case "page": page = page == .letters ? .numbers : .letters; rebuild()
        case "shift":
            if page != .letters { page = page == .numbers ? .symbols : .numbers }
            else if caps { caps = false; shifted = false }
            else if let last = lastShift, Date().timeIntervalSince(last) < 0.4 { caps = true; shifted = true }
            else { shifted.toggle(); lastShift = Date() }
            rebuild()
        default:
            textDocumentProxy.insertText(!arabic && page == .letters && (caps || shifted) ? id.uppercased() : id)
            if shifted && !caps { shifted = false; rebuild() }
        }
        scheduleSuggestions()
    }

    private func stopRGB() { timer?.invalidate(); timer = nil }
    private func startRGB() {
        stopRGB()
        guard rgb > 0, !rgbKeys.isEmpty else { return }
        paintRGB()
        guard rgb == 2, !UIAccessibility.isReduceMotionEnabled, !ProcessInfo.processInfo.isLowPowerModeEnabled else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 10.0, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            if ProcessInfo.processInfo.isLowPowerModeEnabled { self.stopRGB(); return }
            self.phase = (self.phase + CGFloat(self.speed) / 24).truncatingRemainder(dividingBy: 1)
            self.paintRGB()
        }
    }
    private func paintRGB() {
        for (index, key) in rgbKeys.enumerated() {
            let hue = (CGFloat(index) / CGFloat(max(rgbKeys.count, 1)) + phase).truncatingRemainder(dividingBy: 1)
            let color = UIColor(hue: hue, saturation: 0.85, brightness: darkMode ? 1 : 0.76, alpha: 1)
            key.layer.borderColor = color.cgColor; key.layer.borderWidth = 1.8
        }
    }
    private func activeWord() -> String {
        guard let before=textDocumentProxy.documentContextBeforeInput, before.last?.isLetter == true else{return ""}
        return String(before.suffix(64).split(whereSeparator:{ !$0.isLetter }).last ?? "")
            .trimmingCharacters(in:.whitespacesAndNewlines)
    }
    override func textDidChange(_ textInput: UITextInput?) { super.textDidChange(textInput); scheduleSuggestions() }
    private func scheduleSuggestions() {
        suggestionTimer?.invalidate()
        guard suggestionsEnabled, !settingsOpen, panel == .typing else {return}
        suggestionTimer=Timer.scheduledTimer(withTimeInterval:0.17,repeats:false){ [weak self] _ in self?.refreshSuggestions() }
    }
    private func refreshSuggestions() {
        let word=activeWord(); let prior=textDocumentProxy.documentContextBeforeInput ?? ""
        var words=arabic ? ["أنا","إن شاء الله","شكراً"] : ["I","the","you"]
        let supported=UITextChecker.availableLanguages
        let language = supported.first{ $0.lowercased().hasPrefix(arabic ? "ar" : "en") }
        if !word.isEmpty, let end=prior.last, end.isLetter, let lang=language {
            let range=NSRange(location:0,length:(word as NSString).length)
            let options=(checker.completions(forPartialWordRange:range,in:word,language:lang) ?? []) + (checker.guesses(forWordRange:range,in:word,language:lang) ?? [])
            var seen=Set<String>(); words=Array(([word]+options).filter{seen.insert($0).inserted}.prefix(3))
        }
        for (i,b) in suggestions.enumerated(){ b.setTitle(i<words.count ? words[i] : "",for:.normal) }
    }
    private func acceptSuggestion(_ text:String) {
        if let end=textDocumentProxy.documentContextBeforeInput?.last, end.isLetter { for _ in activeWord() { textDocumentProxy.deleteBackward() } }
        textDocumentProxy.insertText(text+" "); scheduleSuggestions()
    }
    private func panelStack(_ title:String) -> UIStackView {
        let root=UIStackView(); root.axis = .vertical; root.spacing=7; root.translatesAutoresizingMaskIntoConstraints=false; view.addSubview(root)
        NSLayoutConstraint.activate([root.topAnchor.constraint(equalTo:view.topAnchor,constant:5),root.bottomAnchor.constraint(equalTo:view.bottomAnchor,constant:-6),root.leadingAnchor.constraint(equalTo:view.leadingAnchor,constant:8),root.trailingAnchor.constraint(equalTo:view.trailingAnchor,constant:-8)])
        let header=UIStackView(); header.axis = .horizontal; header.spacing=8
        let back=toolButton("chevron.left",label:"Back to typing"){ [weak self] in self?.panel = .typing; self?.rebuild() }; back.widthAnchor.constraint(equalToConstant:36).isActive=true
        let label=UILabel(); label.text=title; label.textColor=ink; label.font = .boldSystemFont(ofSize:17)
        header.addArrangedSubview(back); header.addArrangedSubview(label); root.addArrangedSubview(header)
        header.heightAnchor.constraint(equalToConstant:32).isActive=true; return root
    }
    private func scrollColumn(in root:UIStackView) -> UIStackView {
        let scroll=UIScrollView(); root.addArrangedSubview(scroll)
        let content=UIStackView(); content.axis = .vertical; content.spacing=8; content.translatesAutoresizingMaskIntoConstraints=false; scroll.addSubview(content)
        NSLayoutConstraint.activate([content.topAnchor.constraint(equalTo:scroll.contentLayoutGuide.topAnchor),content.bottomAnchor.constraint(equalTo:scroll.contentLayoutGuide.bottomAnchor),content.leadingAnchor.constraint(equalTo:scroll.contentLayoutGuide.leadingAnchor),content.trailingAnchor.constraint(equalTo:scroll.contentLayoutGuide.trailingAnchor),content.widthAnchor.constraint(equalTo:scroll.frameLayoutGuide.widthAnchor)])
        return content
    }
    private func actionButton(_ title:String, _ handler:@escaping ()->Void) -> UIButton {
        let b=UIButton(type:.system); b.setTitle(title,for:.normal); b.setTitleColor(ink,for:.normal); b.backgroundColor=hex(palette.special); b.layer.cornerRadius=9; b.titleLabel?.font = .systemFont(ofSize:14,weight:.semibold)
        b.heightAnchor.constraint(greaterThanOrEqualToConstant:36).isActive=true; b.addAction(UIAction{ _ in handler() },for:.touchUpInside); return b
    }
    private func saveClips() { if let d=try? JSONEncoder().encode(clips){prefs.set(d,forKey:"savedClipsV2")} }
    private func importClipboard(paste:Bool) {
        guard hasFullAccess else { clipMessage="Enable Allow Full Access for DuoGlow in iOS keyboard settings to read the clipboard."; rebuild(); return }
        guard let text=UIPasteboard.general.string,!text.isEmpty else{clipMessage="No copied text found."; rebuild(); return}
        if paste { textDocumentProxy.insertText(text); panel = .typing; rebuild(); return }
        guard text.count <= 12000 else {clipMessage="Copied text is too long to save. Use Paste latest instead."; rebuild(); return}
        if let i=clips.firstIndex(where:{$0.text==text}) { let c=clips.remove(at:i); clips.insert(c,at:0) }
        else {
            if clips.count >= 40 && clips.allSatisfy({$0.pinned}) {clipMessage="All 40 slots are pinned. Unpin or delete one first.";rebuild();return}
            clips.insert(Clip(text:text),at:0)
        }
        if clips.count>40,let i=clips.lastIndex(where:{!$0.pinned}){ clips.remove(at:i) }
        saveClips(); clipMessage="Saved on this device."; rebuild()
    }
    private func makeClipboard() {
        let root=panelStack("Clipboard")
        let actions=UIStackView(); actions.axis = .horizontal; actions.distribution = .fillEqually; actions.spacing=6
        actions.addArrangedSubview(actionButton("Paste latest"){[weak self] in self?.importClipboard(paste:true)})
        actions.addArrangedSubview(actionButton("Save copied text"){[weak self] in self?.importClipboard(paste:false)})
        root.addArrangedSubview(actions)
        let message=UILabel(); message.text=clipMessage.isEmpty ? "Only text you explicitly save is kept locally. Tap a clip to paste." : clipMessage; message.font = .systemFont(ofSize:12); message.textColor=ink; message.numberOfLines=2; root.addArrangedSubview(message)
        let list=scrollColumn(in:root)
        for i in clips.indices.sorted(by:{ clips[$0].pinned && !clips[$1].pinned }) {
            let row=UIStackView(); row.axis = .horizontal; row.spacing=5
            let clip=clips[i]
            let b=actionButton(String(clip.text.prefix(90))){[weak self] in self?.textDocumentProxy.insertText(clip.text); self?.panel = .typing; self?.rebuild()}
            b.contentHorizontalAlignment = .leading; b.titleLabel?.lineBreakMode = .byTruncatingTail; row.addArrangedSubview(b)
            let pin=toolButton(clip.pinned ? "pin.fill":"pin",label:clip.pinned ? "Unpin":"Pin"){[weak self] in guard let self=self,self.clips.indices.contains(i) else{return}; self.clips[i].pinned.toggle(); self.saveClips(); self.rebuild()}
            let del=toolButton("trash",label:"Delete clip"){[weak self] in guard let self=self,self.clips.indices.contains(i) else{return}; self.clips.remove(at:i); self.saveClips(); self.rebuild()}
            for tool in [pin,del]{tool.widthAnchor.constraint(equalToConstant:38).isActive=true;row.addArrangedSubview(tool)}
            list.addArrangedSubview(row)
        }
        if clips.isEmpty { let empty=UILabel();empty.text="No saved clips";empty.textColor=ink;empty.font = .systemFont(ofSize:14);list.addArrangedSubview(empty) }
        else {let clear=actionButton("Clear unpinned clips"){[weak self] in self?.clips.removeAll(where:{!$0.pinned});self?.saveClips();self?.rebuild()};list.addArrangedSubview(clear)}
    }
    private let emojiGroups = [
        ["😂","🤣","❤️","😍","🥹","😭","😊","😅","😎","🤔","😐","😬","😮","🥺","😴","😡","👍","🙏","🙌","👏","🔥","💀","✨","💯","🫶","🤍","🖤","💔","🥰","😁","😏","🙂"],
        ["👋","✌️","🤝","🤟","👌","🤌","👀","💪","🤞","✊","🫡","🤷","🙋","🤦","🫂","🫰"],
        ["🐱","🐶","🦊","🐺","🦉","🐉","🌸","🌹","🌙","☀️","⭐","🌈","🍃","🌊","❄️","🌋"],
        ["⚽","🎮","🎧","🎸","📱","💻","🚗","🏎️","🏆","🎯","✈️","☕","🍕","🍔","🎁","🎉"],
        ["✅","❌","⚠️","❗","❓","💬","🔴","🔵","🟢","🟣","🇧🇭","🇸🇦","🇦🇪","🇰🇼","🇶🇦","🇴🇲"]
    ]
    private func makeEmoji() {
        let root=panelStack("Emoji")
        let tabs=UISegmentedControl(items:["😊","👋","🌙","🎮","❤️"]);tabs.selectedSegmentIndex=emojiCategory
        tabs.addAction(UIAction{[weak self,weak tabs] _ in self?.emojiCategory=tabs?.selectedSegmentIndex ?? 0; self?.rebuild()},for:.valueChanged);root.addArrangedSubview(tabs)
        let content=scrollColumn(in:root)
        let group=emojiGroups[emojiCategory], columns=isWide ? 12:8
        for start in stride(from:0,to:group.count,by:columns){
            let row=UIStackView();row.axis = .horizontal;row.distribution = .fillEqually;row.spacing=3
            for e in group[start..<min(start+columns,group.count)] {
                let b=actionButton(e){[weak self] in self?.textDocumentProxy.insertText(e)}
                b.titleLabel?.font = .systemFont(ofSize:25); row.addArrangedSubview(b)
            };content.addArrangedSubview(row)
        }
    }
    private func refreshPreview() {
        guard let holder=previewHolder else{return}
        stopRGB(); rgbKeys.removeAll(); holder.subviews.forEach{$0.removeFromSuperview()}
        holder.backgroundColor=hex(palette.bg); previewHeight?.constant=CGFloat(profile.height)*0.50
        makeKeyboard(in:holder,preview:true); startRGB()
    }
    private func makeSettings() {
        let outer=panelStack(isWide ? "Wide display · Customize" : "Cover display · Customize")
        // Replace the standard back button with a clearly identified Done action.
        if let header=outer.arrangedSubviews.first as? UIStackView {
            if let back=header.arrangedSubviews.first { header.removeArrangedSubview(back); back.removeFromSuperview() }
            let done=actionButton("Done"){[weak self] in self?.settingsOpen=false;self?.panel = .typing;self?.rebuild()}
            done.widthAnchor.constraint(equalToConstant:65).isActive=true; header.addArrangedSubview(done)
        }
        let preview=UIView(); preview.layer.cornerRadius=12;preview.clipsToBounds=true;outer.addArrangedSubview(preview);previewHolder=preview
        previewHeight=preview.heightAnchor.constraint(equalToConstant:CGFloat(profile.height)*0.50);previewHeight?.priority = .defaultHigh;previewHeight?.isActive=true
        refreshPreview()
        let tabs=UISegmentedControl(items:["Size","Keys","Themes","Typing"]);tabs.selectedSegmentIndex=settingsTab
        tabs.addAction(UIAction{[weak self,weak tabs] _ in self?.settingsTab=tabs?.selectedSegmentIndex ?? 0;self?.rebuild()},for:.valueChanged);outer.addArrangedSubview(tabs)
        let content=scrollColumn(in:outer)
        func label(_ title:String)->UILabel { let l=UILabel();l.text=title;l.textColor=ink;l.font = .systemFont(ofSize:13,weight:.medium);l.numberOfLines=0;return l }
        func slider(_ name:String,_ range:ClosedRange<Float>,_ current:Double,_ changed:@escaping(Double)->Void){
            let row=UIStackView();row.axis = .vertical;row.spacing=1
            let caption=label(name+" · "+String(format:"%.1f",current));let slide=UISlider();slide.minimumValue=range.lowerBound;slide.maximumValue=range.upperBound;slide.value=Float(current)
            slide.addAction(UIAction{[weak self,weak slide] _ in guard let slide=slide else{return};caption.text=name+" · "+String(format:"%.1f",slide.value);changed(Double(slide.value));self?.refreshPreview()},for:.valueChanged)
            row.addArrangedSubview(caption);row.addArrangedSubview(slide);content.addArrangedSubview(row)
        }
        func segment(_ name:String,_ labels:[String],_ index:Int,_ changed:@escaping(Int)->Void){
            content.addArrangedSubview(label(name));let control=UISegmentedControl(items:labels);control.selectedSegmentIndex=index
            control.addAction(UIAction{[weak self,weak control] _ in if let control=control{changed(control.selectedSegmentIndex);self?.refreshPreview()}},for:.valueChanged);content.addArrangedSubview(control)
        }
        switch settingsTab {
        case 0:
            segment("Layout",["Auto","Full width","Split"],profile.mode){[weak self] in self?.profile.mode=$0}
            slider("Keyboard width %",60...100,widthPercent){[weak self] in self?.widthPercent=$0}
            slider("Height",200...400,profile.height){[weak self] in self?.profile.height=$0}
            slider("Side margin",0...18,profile.horizontalInset){[weak self] in self?.profile.horizontalInset=$0}
            slider("Key spacing",1...10,profile.gap){[weak self] in self?.profile.gap=$0}
            content.addArrangedSubview(actionButton("Reset this display"){[weak self] in guard let self=self else{return};self.profile=Profile();self.widthPercent=100;self.rebuild()})
        case 1:
            slider("Font size",14...34,profile.font){[weak self] in self?.profile.font=$0}
            slider("Spacebar width",2...9,profile.space){[weak self] in self?.profile.space=$0}
            let key=actionButton("Choose key: "+selectedKey){}
            key.menu=UIMenu(children:letterRows.flatMap{$0}.map{ k in UIAction(title:k){[weak self] _ in self?.selectedKey=k;self?.rebuild()} });key.showsMenuAsPrimaryAction=true;content.addArrangedSubview(key)
            slider("Width of "+selectedKey,0.6...2,profile.keyWidths[selectedKey] ?? 1){[weak self] v in guard let self=self else{return};self.profile.keyWidths[self.selectedKey]=v}
            segment("Preview language",["English","العربية"],arabic ? 1:0){[weak self] v in self?.arabic=v==1;self?.selectedKey=v==1 ? "ا":"a";self?.persist();self?.rebuild()}
        case 2:
            let choose=actionButton("Theme: "+themeNames[min(max(theme,0),themeNames.count-1)]){}
            choose.menu=UIMenu(children:themeNames.enumerated().map{ i,name in UIAction(title:name,state:i==theme ? .on:.off){[weak self] _ in self?.theme=i;self?.persist();self?.rebuild()} });choose.showsMenuAsPrimaryAction=true;content.addArrangedSubview(choose)
            segment("RGB",["Off","Static","Animated"],rgb){[weak self] in self?.rgb=$0;self?.persist()}
            slider("RGB speed",0.1...1,speed){[weak self] in self?.speed=$0;self?.persist()}
            content.addArrangedSubview(label("Animated RGB pauses when hidden, in Low Power Mode or with Reduce Motion."))
        default:
            segment("Haptics",["Off","On"],haptic ? 1:0){[weak self] in self?.haptic=$0==1;self?.persist()}
            segment("Word suggestions",["Off","On"],suggestionsEnabled ? 1:0){[weak self] in self?.suggestionsEnabled=$0==1;self?.persist()}
            content.addArrangedSubview(label("Drag on the spacebar to move the cursor. Hold delete to erase repeatedly. Hold supported letters for accented forms."))
        }
    }
}
