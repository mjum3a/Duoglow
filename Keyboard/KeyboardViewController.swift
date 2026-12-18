import UIKit

final class KeyboardViewController: UIInputViewController {
    private struct Profile: Codable {
        var height: Double = 285
        var horizontalInset: Double = 3
        var gap: Double = 4
        var font: Double = 22
        var space: Double = 5.0
        var mode: Int = 0 // automatic, full, split
        var keyWidths: [String: Double] = [:]
    }
    private enum Page: Equatable { case letters, numbers, symbols }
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
    private var keyFill: UIColor { darkMode ? UIColor(white: 0.20, alpha: 1) : .white }
    private var ink: UIColor { darkMode ? .white : UIColor(white: 0.10, alpha: 1) }

    override func viewDidLoad() {
        super.viewDidLoad()
        if let data = prefs.data(forKey: "compact"), let value = try? JSONDecoder().decode(Profile.self, from: data) { compact = value }
        if let data = prefs.data(forKey: "wide"), let value = try? JSONDecoder().decode(Profile.self, from: data) { wide = value }
        rgb = prefs.integer(forKey: "rgb")
        speed = prefs.object(forKey: "speed") as? Double ?? 0.35
        haptic = prefs.bool(forKey: "haptic")
        dark = prefs.integer(forKey: "dark")
        arabic = prefs.bool(forKey: "arabic")
        isWide = view.bounds.width >= 640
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
        let next = width >= 640
        if next != isWide { isWide = next; updateHeight(); rebuild() }
    }
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if !settingsOpen { startRGB() }
    }
    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        stopRGB(); deleteTimer?.invalidate(); deleteTimer = nil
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
    }
    private func updateHeight() { heightConstraint?.constant = settingsOpen ? 385 : CGFloat(profile.height) }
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
        rgbKeys.removeAll()
        view.backgroundColor = darkMode ? UIColor(white: 0.09, alpha: 1) : UIColor(white: 0.86, alpha: 1)
        updateHeight()
        if settingsOpen { makeSettings(); return }
        let p = profile
        let root = UIStackView()
        root.axis = .vertical; root.spacing = CGFloat(p.gap); root.distribution = .fillEqually
        root.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(root); stack = root
        NSLayoutConstraint.activate([
            root.topAnchor.constraint(equalTo: view.topAnchor, constant: 5),
            root.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -4),
            root.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: CGFloat(p.horizontalInset)),
            root.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -CGFloat(p.horizontalInset))
        ])
        let split = isWide && p.mode != 1 || p.mode == 2 && view.bounds.width >= 500
        for (index, letters) in rows.enumerated() {
            var keys = letters.map { ($0, $0, p.keyWidths[$0] ?? 1) }
            if index == 2 {
                if !arabic || page != .letters { keys.insert(("shift", page == .letters ? (shifted || caps ? "⬆" : "⇧") : (page == .numbers ? "#+=" : "123"), 1.2), at: 0) }
                keys.append(("delete","⌫",1.2))
            }
            root.addArrangedSubview(makeRow(keys, split: split))
        }
        let lang = arabic ? "EN" : "عربي"
        let bottom: [(String,String,Double)] = [
            ("page", page == .letters ? "123" : (arabic ? "أبج" : "ABC"),1.3),
            ("globe","🌐",1.0),("lang",lang,1.3),("settings","⚙",0.9),
            ("space",arabic ? "مسافة" : "space",p.space),("period",arabic ? "،" : ".",0.8),("return","↵",1.5)
        ]
        root.addArrangedSubview(makeRow(bottom, split: false))
        startRGB()
    }
    private func makeRow(_ entries: [(String,String,Double)], split: Bool) -> UIView {
        let row = UIStackView(); row.semanticContentAttribute = .forceLeftToRight; row.axis = .horizontal; row.spacing = CGFloat(profile.gap); row.alignment = .fill
        var weighted: [(UIView,CGFloat)] = []
        for (i, entry) in entries.enumerated() {
            if split && i == entries.count / 2 {
                let spacer = UIView(); row.addArrangedSubview(spacer); weighted.append((spacer, 2.5))
            }
            let btn = makeKey(id: entry.0, label: entry.1)
            row.addArrangedSubview(btn); weighted.append((btn, CGFloat(max(0.4, entry.2))))
        }
        if let first = weighted.first {
            for item in weighted.dropFirst() {
                let c = item.0.widthAnchor.constraint(equalTo: first.0.widthAnchor, multiplier: item.1 / first.1)
                c.priority = UILayoutPriority(999); c.isActive = true
            }
        }
        return row
    }
    private func makeKey(id: String, label: String) -> UIButton {
        let btn = UIButton(type: .system)
        btn.accessibilityIdentifier = id
        let displayed = (!arabic && page == .letters && (shifted || caps) && id.count == 1) ? label.uppercased() : label
        btn.setTitle(displayed, for: .normal); btn.setTitleColor(ink, for: .normal)
        btn.titleLabel?.font = .systemFont(ofSize: CGFloat(profile.font) * (id.count > 1 ? 0.75 : 1), weight: .medium)
        btn.titleLabel?.adjustsFontSizeToFitWidth = true
        btn.titleLabel?.minimumScaleFactor = 0.5
        btn.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        btn.setContentHuggingPriority(.defaultLow, for: .horizontal)
        btn.backgroundColor = keyFill; btn.layer.cornerRadius = 8; btn.layer.borderWidth = 0.5
        btn.layer.borderColor = UIColor.black.withAlphaComponent(0.16).cgColor
        btn.addAction(UIAction { [weak self] _ in self?.press(id) }, for: .touchUpInside)
        if id == "delete" {
            let hold = UILongPressGestureRecognizer(target: self, action: #selector(holdDelete(_:)))
            hold.minimumPressDuration = 0.4; btn.addGestureRecognizer(hold)
        }
        rgbKeys.append(btn)
        return btn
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
        case "settings": settingsOpen = true; selectedKey = arabic ? "ا" : "a"; rebuild()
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
    }

    private func stopRGB() { timer?.invalidate(); timer = nil }
    private func startRGB() {
        stopRGB()
        guard rgb > 0, !rgbKeys.isEmpty, !settingsOpen else { return }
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
            key.backgroundColor = keyFill
            key.layer.borderColor = color.cgColor; key.layer.borderWidth = 1.8
        }
    }
    private func makeSettings() {
        let outer = UIStackView(); outer.axis = .vertical; outer.spacing = 6
        outer.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(outer)
        NSLayoutConstraint.activate([outer.topAnchor.constraint(equalTo: view.topAnchor, constant: 5),outer.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12),outer.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -12),outer.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -5)])
        let header = UIStackView(); header.axis = .horizontal; header.alignment = .center
        let title = UILabel(); title.text = isWide ? "Wide screen settings" : "Cover screen settings"; title.font = .boldSystemFont(ofSize: 17); title.textColor = ink
        let done = UIButton(type: .system); done.setTitle("Done", for: .normal); done.addAction(UIAction { [weak self] _ in self?.settingsOpen = false; self?.rebuild() }, for: .touchUpInside)
        header.addArrangedSubview(title); header.addArrangedSubview(done); outer.addArrangedSubview(header)
        let scroll = UIScrollView(); outer.addArrangedSubview(scroll)
        let content = UIStackView(); content.axis = .vertical; content.spacing = 10; content.translatesAutoresizingMaskIntoConstraints = false; scroll.addSubview(content)
        NSLayoutConstraint.activate([content.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),content.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),content.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),content.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),content.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor)])
        func label(_ text: String) -> UILabel { let l=UILabel(); l.text=text; l.textColor=ink; l.font = .systemFont(ofSize: 14, weight: .medium); return l }
        func slider(_ name: String, _ range: ClosedRange<Float>, _ current: Double, _ changed: @escaping (Double)->Void) {
            let line = UIStackView(); line.axis = .vertical; line.spacing = 2
            let caption = label("\(name): \(String(format: "%.1f",current))")
            let slide = UISlider(); slide.minimumValue=range.lowerBound; slide.maximumValue=range.upperBound; slide.value=Float(current)
            slide.addAction(UIAction { [weak slide] _ in guard let slide = slide else { return }; caption.text="\(name): \(String(format: "%.1f",slide.value))"; changed(Double(slide.value)) }, for:.valueChanged)
            line.addArrangedSubview(caption); line.addArrangedSubview(slide); content.addArrangedSubview(line)
        }
        func segment(_ name: String, _ labels: [String], _ index: Int, _ changed: @escaping (Int)->Void) {
            content.addArrangedSubview(label(name))
            let control=UISegmentedControl(items:labels); control.selectedSegmentIndex=index
            control.addAction(UIAction { [weak control] _ in guard let control=control else { return }; changed(control.selectedSegmentIndex) },for:.valueChanged)
            content.addArrangedSubview(control)
        }
        segment("RGB lighting", ["Off","Static rainbow","Animated"],rgb) { [weak self] in self?.rgb=$0; self?.persist() }
        slider("Animation speed",0.1...1,speed){ [weak self] in self?.speed=$0; self?.persist() }
        segment("Theme",["System","Light","Dark"],dark){ [weak self] in self?.dark=$0; self?.persist() }
        segment("Haptics",["Off","On"],haptic ? 1:0){ [weak self] in self?.haptic=$0==1; self?.persist() }
        segment("Layout",["Auto","Full","Split"],profile.mode){ [weak self] in self?.profile.mode=$0 }
        slider("Keyboard height",200...400,profile.height){ [weak self] in self?.profile.height=$0 }
        slider("Outer margin",0...24,profile.horizontalInset){ [weak self] in self?.profile.horizontalInset=$0 }
        slider("Key spacing",1...10,profile.gap){ [weak self] in self?.profile.gap=$0 }
        slider("Letter size",14...34,profile.font){ [weak self] in self?.profile.font=$0 }
        slider("Spacebar width",2...9,profile.space){ [weak self] in self?.profile.space=$0 }
        content.addArrangedSubview(label("Individual key widths"))
        let choices = letterRows.flatMap{$0}
        let keyButton=UIButton(type:.system); keyButton.setTitle("Choose key: \(selectedKey)",for:.normal)
        keyButton.menu=UIMenu(children:choices.map{ key in UIAction(title:key){ [weak self] _ in self?.selectedKey=key; self?.makeSettingsRefresh() } }); keyButton.showsMenuAsPrimaryAction=true
        content.addArrangedSubview(keyButton)
        slider("Relative width of \(selectedKey)",0.6...2.0,profile.keyWidths[selectedKey] ?? 1){ [weak self] value in guard let self=self else{return}; self.profile.keyWidths[self.selectedKey]=value }
        let reset=UIButton(type:.system); reset.setTitle("Reset this screen layout",for:.normal); reset.addAction(UIAction{ [weak self] _ in guard let self=self else{return}; self.profile=Profile(); self.rebuild() },for:.touchUpInside); content.addArrangedSubview(reset)
        let note = label("Animated lighting is paused when the keyboard is hidden or Low Power Mode is enabled. Static mode uses no animation."); note.numberOfLines=0; content.addArrangedSubview(note)
    }
    private func makeSettingsRefresh() { rebuild() }
}
