import UIKit

// Immediate visual response without implicit UIButton tint animations.
private final class DuoKey: UIButton {
    var restingColor: UIColor = .clear
    var downColor: UIColor = .clear
    var touchSlop: CGFloat = 2
    override func point(inside point:CGPoint,with event:UIEvent?)->Bool {bounds.insetBy(dx:-touchSlop,dy:-touchSlop).contains(point)}
    override var isHighlighted: Bool {
        didSet {
            UIView.performWithoutAnimation { backgroundColor = isHighlighted ? downColor : restingColor }
        }
    }
}
// Map tiny gaps to the nearest key, never the empty space between split banks.
private final class DuoKeyRow: UIStackView {
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        bounds.insetBy(dx: 0, dy: -spacing/2).contains(point)
    }
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard isUserInteractionEnabled, !isHidden, alpha > 0.01, self.point(inside:point,with:event) else { return nil }
        let keys = arrangedSubviews.compactMap { $0 as? DuoKey }.filter { $0.isUserInteractionEnabled }
        if let key = keys.first(where: { $0.frame.contains(point) }) { return key }
        return keys.filter { $0.frame.insetBy(dx:-spacing/2,dy:-spacing/2).contains(point) }
            .min { abs($0.center.x-point.x) < abs($1.center.x-point.x) }
    }
}
private final class DuoEmojiCell: UICollectionViewCell {
    let glyph = UILabel()
    override init(frame: CGRect) {
        super.init(frame:frame)
        glyph.translatesAutoresizingMaskIntoConstraints=false; glyph.textAlignment = .center
        glyph.font = .systemFont(ofSize:32); glyph.adjustsFontSizeToFitWidth=true
        contentView.addSubview(glyph)
        NSLayoutConstraint.activate([glyph.topAnchor.constraint(equalTo:contentView.topAnchor),glyph.bottomAnchor.constraint(equalTo:contentView.bottomAnchor),glyph.leftAnchor.constraint(equalTo:contentView.leftAnchor),glyph.rightAnchor.constraint(equalTo:contentView.rightAnchor)])
        isAccessibilityElement=true
    }
    required init?(coder:NSCoder){fatalError("init(coder:) has not been implemented")}
}
final class KeyboardViewController: UIInputViewController, UICollectionViewDataSource, UICollectionViewDelegateFlowLayout, UIGestureRecognizerDelegate {
    private struct Profile: Codable {
        var height: Double = 265
        var horizontalInset: Double = 0
        var gap: Double = 3
        var font: Double = 22
        var space: Double = 6.0
        var mode: Int = 1 // automatic, full, split
        var keyWidths: [String: Double] = [:]
    }
    private enum Page: Equatable { case letters, numbers, symbols, marks }
    private enum Panel: Equatable { case typing, clipboard, emoji }
    private struct Clip: Codable { var text: String; var pinned: Bool = false }
    private var panel: Panel = .typing
    private var clips: [Clip] = []
    private var clipMessage = ""
    private var emojiCategory = 0
    private var emojiQuery=""
    private var emojiSearching=false
    private var searchArabic=false
    private weak var emojiGrid:UICollectionView?
    private weak var queryLabel:UILabel?
    private var shownEmoji:[EmojiEntry]=[]
    private var emojiSections:[[EmojiEntry]]=[]
    private var emojiTabs:[UIButton]=[]
    private weak var emojiHeading:UILabel?
    private var emojiSearchTimer:Timer?
    private var emojiIndex:[String:Int]=[:]
    private var groupedEmoji:[[EmojiEntry]] {emojiGroups.map{group in emojiCatalog.filter{$0.group==group}}}
    private func releaseEmojiCachesIfIdle(){
        guard panel != .emoji else{return}
        emojiIndex.removeAll();emojiSections.removeAll();shownEmoji.removeAll();cachedEmojiCatalog=nil
    }
    private var toneCache:[String:String]?
    private var selectedTone:[String:String] {
        get {if let cached=toneCache{return cached};let loaded=prefs.dictionary(forKey:"emojiTones") as? [String:String] ?? [:];toneCache=loaded;return loaded}
        set {toneCache=newValue;prefs.set(newValue,forKey:"emojiTones")}
    }
    private enum LanguageChoice: Int, CaseIterable {case english, arabic, system}
    private var languageOverlay:UIControl?
    private var nativeMenuActive=false
    private var nativeMenuRecovery:DispatchWorkItem?
    private var registeredArabic:Bool {
        let ext=Bundle.main.infoDictionary?["NSExtension"] as? [String:Any]
        let attrs=ext?["NSExtensionAttributes"] as? [String:Any]
        return (attrs?["PrimaryLanguage"] as? String)?.hasPrefix("ar") == true
    }
    private var nativeMenuEnabled:Bool {get{prefs.bool(forKey:"nativeGlobeMenu")} set{prefs.set(newValue,forKey:"nativeGlobeMenu")}}
    private var swipeEnabled:Bool {get{prefs.object(forKey:"swipeTyping") as? Bool ?? true} set{prefs.set(newValue,forKey:"swipeTyping")}}
    private var popupEnabled:Bool {get{prefs.object(forKey:"keyPopups") as? Bool ?? true} set{prefs.set(newValue,forKey:"keyPopups")}}
    private var swipePan:UIPanGestureRecognizer?
    private var swipeKeys:[UIButton]=[]
    private var swipeLetters:[String]=[]
    private var swipePoints:[CGPoint]=[]
    private var swipeTrail:CAShapeLayer?
    private var lexiconCache:[String:[(String,[Character],Int)]]=[:]
    private weak var keyPopup:UILabel?
    private var popupRemoval:DispatchWorkItem?
    private enum ResizeTarget { case height, width, leftBank, rightBank, key(String,Bool) }
    private weak var resizeCanvas:UIView?
    private var resizeKeys:[UIButton]=[]
    private var resizeTarget:ResizeTarget?
    private var resizeInitial:Double=0
    private var resizeSign:Double=1
    private weak var resizeReadout:UILabel?
    private var resizeGrips:[UILabel]=[]
    private var pinchStart:CGFloat=1
    private var pinching=false
    private weak var languageMenu:UIStackView?
    private var languageRows:[UIButton]=[]
    private var languageHighlight:LanguageChoice?
    private var languageTransitionPending=false
    private var switchingSystemKeyboard=false
    private var handoffRecovery:DispatchWorkItem?
    private var needsRebuildOnAppear=false
    private var alternativeView:UIView?
    private var alternativeButtons:[UIButton]=[]
    private var alternativeValues:[String]=[]
    private var alternativeSelection:Int?
    private var letterButtons:[UIButton]=[]
    private var shiftButtons:[UIButton]=[]
    private let feedback = UIImpactFeedbackGenerator(style:.light)
    private var lastSuggestionWord:String?
    private var lastSpaceTime:TimeInterval = 0
    private var previewUpdate:DispatchWorkItem?
    private var persistUpdate:DispatchWorkItem?
    private var autoCaps:Bool {get{prefs.object(forKey:"autoCaps") as? Bool ?? true} set{prefs.set(newValue,forKey:"autoCaps")}}
    private var doubleSpacePeriod:Bool {get{prefs.bool(forKey:"doubleSpacePeriod")} set{prefs.set(newValue,forKey:"doubleSpacePeriod")}}

    private struct EmojiEntry: Codable {
        var emoji:String;var name:String;var group:String;var keywords:String;var variants:[String]
    }
    private let emojiGroups=["Smileys & Emotion","People & Body","Animals & Nature","Food & Drink","Travel & Places","Activities","Objects","Symbols","Flags"]
    private var cachedEmojiCatalog:[EmojiEntry]?
    private var emojiCatalog:[EmojiEntry] {
        if let result=cachedEmojiCatalog{return result}
        let result=loadEmojiCatalog();cachedEmojiCatalog=result;return result
    }
    private func loadEmojiCatalog()->[EmojiEntry] {
        if let url=Bundle.main.url(forResource:"EmojiCatalog",withExtension:"json"),let data=try? Data(contentsOf:url),let records=try? JSONDecoder().decode([EmojiEntry].self,from:data),!records.isEmpty{return records}
        return ["😀","😂","❤️","👍","😭","🥹","🔥","🇧🇭"].map{EmojiEntry(emoji:$0,name:$0,group:"Smileys & Emotion",keywords:"",variants:[])}
    }
    private var emojiRecents:[String] { get { prefs.stringArray(forKey:"emojiRecentV3") ?? ["😂","❤️","👍","😭","🔥","🇧🇭"] } set {prefs.set(newValue,forKey:"emojiRecentV3")} }
    private var customWall:UIImage?
    private var kanekiCached:UIImage?
    private var artwork:UIImage? {
        if theme==3 {
            if kanekiCached==nil,let url=Bundle.main.url(forResource:"Kaneki",withExtension:"jpg"){kanekiCached=UIImage(contentsOfFile:url.path)}
            return kanekiCached
        }
        if theme==10 {
            if customWall==nil,let data=prefs.data(forKey:"customWallpaperV3"){customWall=UIImage(data:data)}
            return customWall
        }
        return nil
    }
    private var artOpacity:Double {get{prefs.object(forKey:"artOpacity") as? Double ?? 0.75} set{prefs.set(newValue,forKey:"artOpacity")}}
    private var keyOpacity:Double {get{prefs.object(forKey:"keyOpacity") as? Double ?? 0.58} set{prefs.set(newValue,forKey:"keyOpacity")}}
    private var arabicDigits:Bool {get{prefs.object(forKey:"arabicDigits") as? Bool ?? true} set{prefs.set(newValue,forKey:"arabicDigits")}}

    private var theme = 0
    private var suggestionsEnabled = true
    private var suggestions: [UIButton] = []
    private var checker:UITextChecker?
    private var suggestionTimer: Timer?
    private var previewHolder: UIView?
    private var previewHeight: NSLayoutConstraint?
    
    private var settingsTab = 0
    private var widthPercent: Double {
        get { bounded(prefs.object(forKey: landscape ? "landscapeWidth" : (isWide ? "wideWidth" : "coverWidth")) as? Double ?? 100,60,100,100) }
        set { prefs.set(newValue, forKey: landscape ? "landscapeWidth" : (isWide ? "wideWidth" : "coverWidth")) }
    }
    private func splitValue(_ name: String, fallback: Double) -> Double {
        prefs.object(forKey: (landscape ? "landscape." : (isWide ? "wide." : "cover.")) + name) as? Double ?? fallback
    }
    private func setSplitValue(_ name: String, _ value: Double) {
        prefs.set(value, forKey: (landscape ? "landscape." : (isWide ? "wide." : "cover.")) + name)
    }
    private var leftWidth: Double { get { bounded(splitValue("leftWidth", fallback:94),48,100,94) } set { setSplitValue("leftWidth",newValue) } }
    private var rightWidth: Double { get { bounded(splitValue("rightWidth", fallback:94),48,100,94) } set { setSplitValue("rightWidth",newValue) } }
    private var leftSpace: Double { get { bounded(splitValue("leftSpace", fallback:5.0),1,9,5.0) } set { setSplitValue("leftSpace",newValue) } }
    private var rightSpace: Double { get { bounded(splitValue("rightSpace", fallback:5.0),1,9,5.0) } set { setSplitValue("rightSpace",newValue) } }
    private let themeNames = ["Automatic", "Frost", "Graphite", "Kaneki • Rooftop", "Night Circuit", "Aurora", "Ocean", "Sakura", "Ember", "Gold","My photo"]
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
        case 3: return Palette(bg:0x101015,keys:0x26252C,special:0x34343D,text:0xF5F2F2,accent:0xB8BBC6)
        case 4: return Palette(bg:0x080E1C,keys:0x14243A,special:0x233C67,text:0xE4F9FF,accent:0x39E8F5)
        case 5: return Palette(bg:0x14212E,keys:0x243B4A,special:0x345263,text:0xEDF8FF,accent:0x66EAC6)
        case 6: return Palette(bg:0x12293A,keys:0x20526C,special:0x316A86,text:0xE3F5FF,accent:0x84D9FF)
        case 7: return Palette(bg:0x3D253D,keys:0x68435C,special:0x905B78,text:0xFFF1F6,accent:0xFFB5CD)
        case 8: return Palette(bg:0x231712,keys:0x442920,special:0x7E3825,text:0xFFE4D0,accent:0xFF864B)
        case 9: return Palette(bg:0x171712,keys:0x303023,special:0x615331,text:0xFCF1CB,accent:0xE5BA61)
        case 10: return Palette(bg:0x101115,keys:0x252830,special:0x333744,text:0xFFFFFF,accent:0xB7C9EC)
        default: return darkMode ? Palette(bg:0x25262B,keys:0x41434A,special:0x33353B,text:0xF5F5F7,accent:0xA6B7D7) : Palette(bg:0xD5D9E1,keys:0xFFFFFF,special:0xBBC2CE,text:0x151822,accent:0x416AA0)
        }
    }
    private var prefs = UserDefaults.standard
    private var compact = Profile()
    private var wide = Profile(height: 285, mode: 0)
    private var landscape = false
    private var landscapeProfile = Profile(height: 225, mode: 0)
    private var isWide = false
    private var rgb = 0
    private var speed: Double = 0.35
    private var haptic = false
    private var dark = 0 // system, light, dark
    private var arabic = false
    private var shifted = false
    private var caps = false
    private var lastShift: Date?
    private var manuallyShifted = false
    private var page: Page = .letters
    private var settingsOpen = false
    private var lastWidth: CGFloat = 0
    private var heightConstraint: NSLayoutConstraint?
    private let surface=UIView()
    private var keyboardVisible=false
    private var rebuilding=false
    private var layoutRefresh:DispatchWorkItem?
    private var caseRefresh:DispatchWorkItem?
    private var insertingText=false
    private var stack: UIStackView?
    private var rgbKeys: [UIButton] = []
    private var timer: Timer?
    private var deleteTimer: Timer?
    private var phase: CGFloat = 0
    private var selectedKey = "a"
    private var profile: Profile {
        get { landscape ? landscapeProfile : (isWide ? wide : compact) }
        set { if landscape { landscapeProfile = newValue } else if isWide { wide = newValue } else { compact = newValue }; queuePersist() }
    }
    private func bounded(_ value:Double,_ low:Double,_ high:Double,_ fallback:Double)->Double {
        value.isFinite ? min(high,max(low,value)):fallback
    }
    private func validated(_ p:Profile)->Profile {
        var v=p
        v.height=bounded(v.height,200,400,285);v.horizontalInset=bounded(v.horizontalInset,0,18,0)
        v.gap=bounded(v.gap,1,10,4);v.font=bounded(v.font,14,34,22);v.space=bounded(v.space,2,9,5)
        v.mode=min(2,max(0,v.mode));v.keyWidths=v.keyWidths.mapValues{bounded($0,0.6,2,1)}
        return v
    }
    private var darkMode: Bool { dark == 2 || (dark == 0 && traitCollection.userInterfaceStyle == .dark) }
    private var keyFill: UIColor { hex(palette.keys) }
    private var ink: UIColor { hex(palette.text) }

    override func viewDidLoad() {
        super.viewDidLoad()
        if let data = prefs.data(forKey: "compact"), let value = try? JSONDecoder().decode(Profile.self, from: data) { compact = validated(value) }
        if let data = prefs.data(forKey: "wide"), let value = try? JSONDecoder().decode(Profile.self, from: data) { wide = validated(value) }
        if let data = prefs.data(forKey: "landscape"), let value = try? JSONDecoder().decode(Profile.self, from: data) { landscapeProfile = validated(value) }
        // Repair reduced geometry once, retaining themes, language, clips and letter-size overrides.
        if !prefs.bool(forKey: "v225GeometryMigration") {
            compact.horizontalInset=0;wide.horizontalInset=0;landscapeProfile.horizontalInset=0
            compact.height=min(compact.height,265);wide.height=min(wide.height,285)
            compact.gap=min(compact.gap,4);wide.gap=min(wide.gap,4)
            compact.space=max(compact.space,6);wide.space=max(wide.space,6)
            for prefix in ["wide.","landscape.","cover."] {
                prefs.set(94.0,forKey:prefix+"leftWidth");prefs.set(94.0,forKey:prefix+"rightWidth")
                prefs.set(5.0,forKey:prefix+"leftSpace");prefs.set(5.0,forKey:prefix+"rightSpace")
            }
            for key in ["wideWidth","coverWidth","landscapeWidth"] {prefs.set(100.0,forKey:key)}
            prefs.set(true,forKey:"v225GeometryMigration")
            prefs.set(true,forKey:"v2FullWidthMigration")
        }
        theme = min(10,max(0,prefs.integer(forKey: "themeV2")))
        suggestionsEnabled = prefs.object(forKey: "suggestionsEnabled") as? Bool ?? true
        if let data = prefs.data(forKey: "savedClipsV2"), let saved = try? JSONDecoder().decode([Clip].self, from: data) { clips = saved }
        rgb = min(2,max(0,prefs.integer(forKey: "rgb")))
        speed = bounded(prefs.object(forKey: "speed") as? Double ?? 0.35,0.1,1,0.35)
        haptic = prefs.bool(forKey: "haptic")
        dark = prefs.integer(forKey: "dark")
        arabic = registeredArabic
        primaryLanguage=arabic ? "ar":"en-US"
        persist()
        // The extension fills its actual assigned view; iOS owns any surrounding container.
        viewRespectsSystemMinimumLayoutMargins=false
        view.insetsLayoutMarginsFromSafeArea=false
        view.directionalLayoutMargins = .zero
        view.backgroundColor=hex(palette.bg)
        if let input=inputView {input.allowsSelfSizing=true}
        surface.translatesAutoresizingMaskIntoConstraints=false
        surface.clipsToBounds=true
        view.addSubview(surface)
        let swipe=UIPanGestureRecognizer(target:self,action:#selector(trackSwipe(_:)))
        swipe.maximumNumberOfTouches=1;swipe.cancelsTouchesInView=true;swipe.delegate=self
        surface.addGestureRecognizer(swipe);swipePan=swipe
        let pinch=UIPinchGestureRecognizer(target:self,action:#selector(changeSplitGesture(_:)))
        pinch.delegate=self;surface.addGestureRecognizer(pinch)
        NSLayoutConstraint.activate([surface.topAnchor.constraint(equalTo:view.topAnchor),surface.bottomAnchor.constraint(equalTo:view.bottomAnchor),surface.leftAnchor.constraint(equalTo:view.leftAnchor),surface.rightAnchor.constraint(equalTo:view.rightAnchor)])
        isWide = view.bounds.width >= 560
        landscape = view.window?.windowScene?.interfaceOrientation.isLandscape == true || view.bounds.width >= 800
        heightConstraint = view.heightAnchor.constraint(equalToConstant: CGFloat(profile.height))
        heightConstraint?.priority = UILayoutPriority(999)
        heightConstraint?.isActive = true
        rebuild()
    }
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let width = view.bounds.width
        guard width > 0 else{return}
        if settingsOpen,resizeTarget==nil,resizeGrips.isEmpty,let canvas=resizeCanvas,canvas.bounds.height>40 {queuePreview()}
        let nextLandscape = view.window?.windowScene?.interfaceOrientation.isLandscape == true || width >= 800
        let next = width >= 560
        let changed = next != isWide || nextLandscape != landscape
        if changed {isWide=next;landscape=nextLandscape;lastWidth=width;updateHeight();queueLayoutRefresh()}
        else if abs(width-lastWidth)>8 {lastWidth=width;if settingsOpen && resizeTarget==nil {queuePreview()}}
    }
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        keyboardVisible=true
        if arabic != registeredArabic {arabic=registeredArabic;page = .letters;panel = .typing;needsRebuildOnAppear=true}
        switchingSystemKeyboard=false;handoffRecovery?.cancel();handoffRecovery=nil
        if needsRebuildOnAppear || languageTransitionPending {needsRebuildOnAppear=false;primaryLanguage=arabic ? "ar":"en-US";rebuild()}
        startRGB();updateAutomaticCase();scheduleSuggestions();if haptic {feedback.prepare()}
    }
    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        keyboardVisible=false
        nativeMenuActive=false;nativeMenuRecovery?.cancel();nativeMenuRecovery=nil;closeKeyPopup();clearSwipe()
        handoffRecovery?.cancel();handoffRecovery=nil
        switchingSystemKeyboard=false
        if languageTransitionPending || layoutRefresh != nil {needsRebuildOnAppear=true}
        closeLanguageMenu()
        persistUpdate?.cancel();persistUpdate=nil
        cancelInputWork()
        layoutRefresh?.cancel();layoutRefresh=nil
        previewUpdate?.cancel();previewUpdate=nil
        stopRGB();persist();closeAlternates()
        releaseEmojiCachesIfIdle()
    }
    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if isViewLoaded && previousTraitCollection?.userInterfaceStyle != traitCollection.userInterfaceStyle {queueLayoutRefresh()}
    }
    private func queueLayoutRefresh() {
        guard layoutRefresh == nil else{return}
        let work=DispatchWorkItem{[weak self] in
            guard let self=self else{return};self.layoutRefresh=nil
            guard self.isViewLoaded,self.keyboardVisible,!self.switchingSystemKeyboard,!self.nativeMenuActive else{self.needsRebuildOnAppear=true;return}
            self.rebuild()
        }
        layoutRefresh=work;DispatchQueue.main.async(execute:work)
    }
    private func cancelInputWork(){
        deleteTimer?.invalidate();deleteTimer=nil
        suggestionTimer?.invalidate();suggestionTimer=nil
        emojiSearchTimer?.invalidate();emojiSearchTimer=nil
        caseRefresh?.cancel();caseRefresh=nil
    }
    override func didReceiveMemoryWarning() {
        super.didReceiveMemoryWarning()
        releaseEmojiCachesIfIdle()
        if theme != 10 {customWall=nil}
        if theme != 3 {kanekiCached=nil}
        checker=nil;lexiconCache.removeAll();closeKeyPopup();clearSwipe()
    }
    private func persist() {
        if let d = try? JSONEncoder().encode(compact) { prefs.set(d, forKey: "compact") }
        if let d = try? JSONEncoder().encode(wide) { prefs.set(d, forKey: "wide") }
        if let d = try? JSONEncoder().encode(landscapeProfile) { prefs.set(d, forKey: "landscape") }
        prefs.set(rgb, forKey: "rgb"); prefs.set(speed, forKey: "speed")
        prefs.set(haptic, forKey: "haptic"); prefs.set(dark, forKey: "dark"); prefs.set(arabic, forKey: "arabic")
        prefs.set(theme, forKey: "themeV2"); prefs.set(suggestionsEnabled, forKey: "suggestionsEnabled")
    }
    private func queuePersist() {
        persistUpdate?.cancel()
        let work=DispatchWorkItem{[weak self] in self?.persist()}
        persistUpdate=work
        DispatchQueue.main.asyncAfter(deadline:.now()+0.25,execute:work)
    }
    private func queuePreview() {
        guard previewUpdate == nil else{return}
        let work=DispatchWorkItem{[weak self] in
            guard let self=self else{return};self.previewUpdate=nil;self.refreshPreview()
        }
        previewUpdate=work
        DispatchQueue.main.asyncAfter(deadline:.now()+0.045,execute:work)
    }
    private func updateHeight() {
        let desired:CGFloat = settingsOpen ? (landscape ? 245 : (isWide ? 315 : 275)) : CGFloat(profile.height)
        guard let heightConstraint=heightConstraint,abs(heightConstraint.constant-desired)>0.5 else{return}
        heightConstraint.constant=desired
        view.setNeedsLayout()
        inputView?.invalidateIntrinsicContentSize()
    }
    private var splitActive:Bool {isWide && (profile.mode == 0 || profile.mode == 2)}
    private var toolbarHeight:CGFloat {landscape ? 30 : 34}
    private func pinRoot(_ root:UIStackView,to holder:UIView) {
        // Use physical edges rather than safe-area or readable-content layout guides.
        NSLayoutConstraint.activate([
            root.topAnchor.constraint(equalTo:holder.topAnchor,constant:2),
            root.bottomAnchor.constraint(equalTo:holder.bottomAnchor,constant:-2),
            root.centerXAnchor.constraint(equalTo:holder.centerXAnchor),
            root.widthAnchor.constraint(equalTo:holder.widthAnchor,multiplier:CGFloat(widthPercent/100),constant:-CGFloat(profile.horizontalInset*2))
        ])
    }
    private func updateCase() {
        for button in letterButtons {
            guard let id=button.accessibilityIdentifier else{continue}
            button.setTitle((shifted || caps) ? id.uppercased():id,for:.normal)
        }
        for button in shiftButtons {
            button.setImage(UIImage(systemName:caps ? "capslock.fill" : (shifted ? "shift.fill":"shift"),withConfiguration:UIImage.SymbolConfiguration(pointSize:19,weight:.regular)),for:.normal)
            button.accessibilityValue=caps ? "Caps lock":(shifted ? "On":"Off")
        }
    }
    private func updateAutomaticCase() {
        guard autoCaps,!arabic,page == .letters,!caps,!manuallyShifted else{return}
        let context=textDocumentProxy.documentContextBeforeInput
        let trimmed=context?.trimmingCharacters(in:.whitespaces)
        let enabled = textDocumentProxy.autocapitalizationType != UITextAutocapitalizationType.none
        let next=enabled && (trimmed?.isEmpty == true || trimmed?.last.map{".!?\n".contains($0)} == true)
        if next != shifted {shifted=next;updateCase()}
    }
    private var letterRows: [[String]] {
        if arabic { return [["ض","ص","ث","ق","ف","غ","ع","ه","خ","ح","ج"],["ش","س","ي","ب","ل","ا","ت","ن","م","ك","ة"],["ء","ظ","ط","ذ","د","ز","ر","و","ى"]] }
        return [Array("qwertyuiop").map(String.init), Array("asdfghjkl").map(String.init), Array("zxcvbnm").map(String.init)]
    }
    private var rows: [[String]] {
        let nums = arabic && arabicDigits ? Array("١٢٣٤٥٦٧٨٩٠").map(String.init) : Array("1234567890").map(String.init)
        switch page {
        case .letters: return letterRows
        case .numbers: return [nums, ["-","/",":",arabic ? "؛":";","(",")","$","&","@","\""], [".",arabic ? "،":",",arabic ? "؟":"?","!","'"]]
        case .symbols: return [["[","]","{","}","#","%","^","*","+","="],["_","\\","|","~","<",">","€","£","¥","•"],[".",arabic ? "،":",",arabic ? "؟":"?","!","’","÷","×","₿"]]
        case .marks: return [["َ","ُ","ِ","ْ","ّ","ً","ٌ","ٍ"],["آ","أ","إ","ٱ","ء","ئ","ؤ","ة"],["ى","ـ","ٰ","،","؛","؟"]]
        }
    }
    private func rebuild() {
        guard isViewLoaded,!rebuilding else{return}
        rebuilding=true
        defer{rebuilding=false}
        cancelInputWork()
        stopRGB();closeAlternates();closeLanguageMenu();closeKeyPopup();clearSwipe();swipeKeys.removeAll();resizeKeys.removeAll();resizeGrips.removeAll();resizeCanvas=nil;previewUpdate?.cancel(); previewUpdate=nil
        languageTransitionPending=false
        if let grid=emojiGrid {grid.delegate=nil;grid.dataSource=nil;emojiGrid=nil}
        emojiTabs.removeAll()
        surface.subviews.forEach { $0.removeFromSuperview() }
        releaseEmojiCachesIfIdle()
        if theme != 3 {kanekiCached=nil};if theme != 10 {customWall=nil}
        rgbKeys.removeAll(); suggestions.removeAll(); letterButtons.removeAll(); shiftButtons.removeAll(); lastSuggestionWord=nil; previewHolder = nil;resizeReadout=nil;previewHeight=nil
        surface.backgroundColor = hex(palette.bg);view.backgroundColor=surface.backgroundColor
        updateHeight()
        if settingsOpen { makeSettings(); return }
        if panel == .clipboard { makeClipboard(); return }
        if panel == .emoji { makeEmoji(); return }
        makeKeyboard(in: surface, preview: false)
        startRGB(); scheduleSuggestions()
    }
    private func makeKeyboard(in holder: UIView, preview: Bool) {
        if let art=artwork {
            let wallpaper=UIImageView(image:art);wallpaper.contentMode = .scaleAspectFill;wallpaper.clipsToBounds=true;wallpaper.alpha=CGFloat(artOpacity)
            wallpaper.isUserInteractionEnabled=false;wallpaper.translatesAutoresizingMaskIntoConstraints=false
            holder.addSubview(wallpaper)
            NSLayoutConstraint.activate([wallpaper.topAnchor.constraint(equalTo:holder.topAnchor),wallpaper.bottomAnchor.constraint(equalTo:holder.bottomAnchor),wallpaper.leftAnchor.constraint(equalTo:holder.leftAnchor),wallpaper.rightAnchor.constraint(equalTo:holder.rightAnchor)])
        }
        let p = profile
        let root = UIStackView(); root.axis = .vertical; root.spacing = CGFloat(p.gap); root.distribution = .fill
        root.translatesAutoresizingMaskIntoConstraints = false; holder.addSubview(root)
        pinRoot(root,to:holder)
        let toolbar = UIStackView(); toolbar.axis = .horizontal; toolbar.spacing = 5; toolbar.alignment = .fill
        toolbar.heightAnchor.constraint(equalToConstant: preview ? 23 : toolbarHeight).isActive = true
        let toolbarItems=[("clipboard","clipboard","Clips"),("settings","gearshape","Settings")]
        
        for (id, symbol, title) in toolbarItems {
            let b = toolButton(symbol, label:title) { [weak self] in self?.press(id) }
            b.widthAnchor.constraint(equalToConstant: preview ? 25 : (isWide ? 66 : 34)).isActive = true
            if !preview && isWide {
                var config=UIButton.Configuration.plain();config.image=UIImage(systemName:symbol)
                config.title=title;config.imagePadding=3;config.imagePlacement = .leading;config.baseForegroundColor=ink;config.preferredSymbolConfigurationForImage=UIImage.SymbolConfiguration(pointSize:15)
                config.contentInsets=NSDirectionalEdgeInsets(top:0,leading:2,bottom:0,trailing:2)
                config.titleTextAttributesTransformer=UIConfigurationTextAttributesTransformer{incoming in var result=incoming;result.font = .systemFont(ofSize:10,weight:.medium);return result}
                b.configuration=config
            }
            b.isUserInteractionEnabled = !preview; toolbar.addArrangedSubview(b)
        }
        let suggestionStack=UIStackView(); suggestionStack.axis = .horizontal; suggestionStack.distribution = .fillEqually; suggestionStack.spacing=2
        let samples = arabic ? ["مرحبا","كيف","شكراً"] : ["the","you","and"]
        for sample in samples {
            let b = UIButton(type:.system); b.setTitle(preview ? sample : "",for:.normal); b.setTitleColor(ink,for:.normal)
            b.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
            b.titleLabel?.font = .systemFont(ofSize:preview ? 12 : 15,weight:.medium)
            b.titleLabel?.adjustsFontSizeToFitWidth=true
            b.addAction(UIAction { [weak self, weak b] _ in if let text=b?.currentTitle, !text.isEmpty { self?.acceptSuggestion(text) } }, for:.touchUpInside)
            b.isUserInteractionEnabled = !preview
            if !preview { suggestions.append(b) }; suggestionStack.addArrangedSubview(b)
        }
        toolbar.addArrangedSubview(suggestionStack)
        if isWide && !preview {
            let splitButton=toolButton(splitActive ? "keyboard" : "rectangle.split.2x1",label:splitActive ? "Full keyboard":"Split keyboard"){[weak self] in
                guard let self=self else{return};self.profile.mode=self.splitActive ? 1:2;self.persist();self.rebuild()
            }
            splitButton.widthAnchor.constraint(equalToConstant:32).isActive=true
            toolbar.addArrangedSubview(splitButton)
        }
        root.addArrangedSubview(toolbar)
        if splitActive {
            root.addArrangedSubview(makeSplitKeyboard(preview:preview))
            return
        }
        let keyboard = UIStackView(); keyboard.axis = .vertical; keyboard.spacing = CGFloat(p.gap); keyboard.distribution = .fillEqually
        root.addArrangedSubview(keyboard)
        let activeRows = preview ? letterRows : rows
        for (index, letters) in activeRows.enumerated() {
            var keys = letters.map { ($0, $0, p.keyWidths[$0] ?? 1) }
            if index == 2 {
                if !arabic || (!preview && page != .letters) { keys.insert(("shift", page == .letters || preview ? "⇧" : (page == .numbers ? "#+=" : "123"), 1.35*(p.keyWidths["shift"] ?? 1)), at: 0) }
                if arabic && (preview || page == .letters) {keys.append(("spacer","",0.55))}
                keys.append(("delete","⌫",1.35*(p.keyWidths["delete"] ?? 1)))
            }
            let stagger = !arabic && (preview || page == .letters) && index == 1
            keyboard.addArrangedSubview(makeRow(keys, split: false, stagger: stagger, preview: preview))
        }
        keyboard.addArrangedSubview(makeRow(fullBottom(preview:preview),split:false,preview:preview))
    }
    private typealias KeyEntry = (String,String,Double)
    private func pageEntry(preview:Bool) -> KeyEntry {
        ("page",preview || page == .letters || panel == .emoji ? (arabic && arabicDigits ? "١٢٣":"123"):(arabic ? "أبج":"ABC"),1.15)
    }
    private func emojiEntry(preview:Bool) -> KeyEntry {
        ("emoji",!preview && panel == .emoji ? (arabic ? "أبج":"ABC"):"",1.15)
    }
    private func bottomSideKeys(preview:Bool) -> ([KeyEntry],[KeyEntry]) {
        let left:[KeyEntry]=[pageEntry(preview:preview),("globe","",0.95),emojiEntry(preview:preview)]
        let punctuation:KeyEntry=arabic ? ("marks","◌َ",0.9):("period",".",0.9)
        let right:[KeyEntry]=[punctuation,("lang",arabic ? "EN":"عربي",1.1),("return","",1.45)]
        func weighted(_ list:[KeyEntry])->[KeyEntry] {
            list.map{entry in (entry.0,entry.1,(profile.keyWidths[entry.0] ?? 1)*entry.2)}
        }
        return (weighted(left),weighted(right))
    }
    private func fullBottom(preview:Bool) -> [KeyEntry] {
        let (left,right)=bottomSideKeys(preview:preview)
        // Both groups have three keys and the same total width. Keeping their
        // individual proportions means the spacebar stays centered even when
        // the user changes the size of any key or the overall keyboard.
        let leftTotal=left.reduce(0.0){$0+$1.2}
        let rightTotal=right.reduce(0.0){$0+$1.2}
        let sideTotal=(leftTotal+rightTotal)/2
        func balance(_ list:[KeyEntry],_ total:Double)->[KeyEntry] {
            // Keep a per-key floor before distributing the remaining width;
            // makeRow also applies this floor, so the final totals stay equal.
            let safeFloor=0.4
            let remaining=max(0,sideTotal-safeFloor*Double(list.count))
            return list.map{($0.0,$0.1,safeFloor+remaining*$0.2/total)}
        }
        let space:KeyEntry=("space",arabic ? "العربية":"English",profile.space)
        return balance(left,leftTotal)+[space]+balance(right,rightTotal)
    }
    private func splitBottom(preview:Bool) -> ([KeyEntry],[KeyEntry]) {
        let (left,right)=bottomSideKeys(preview:preview)
        // Keep both spacebars against the fold, with the other controls
        // reachable at the outer edges and independent size adjustment intact.
        let label=arabic ? "العربية":"English"
        return (left+[("space",label,leftSpace)],[("space",label,rightSpace)]+right)
    }
    private func pinBanks(_ left:UIView,_ right:UIView,in holder:UIView) {
        for bank in [left,right] {
            bank.translatesAutoresizingMaskIntoConstraints=false;holder.addSubview(bank)
        }
        NSLayoutConstraint.activate([
            left.leftAnchor.constraint(equalTo:holder.leftAnchor),right.rightAnchor.constraint(equalTo:holder.rightAnchor),
            left.topAnchor.constraint(equalTo:holder.topAnchor),left.bottomAnchor.constraint(equalTo:holder.bottomAnchor),
            right.topAnchor.constraint(equalTo:holder.topAnchor),right.bottomAnchor.constraint(equalTo:holder.bottomAnchor),
            left.widthAnchor.constraint(equalTo:holder.widthAnchor,multiplier:CGFloat(leftWidth/200),constant:-4),
            right.widthAnchor.constraint(equalTo:holder.widthAnchor,multiplier:CGFloat(rightWidth/200),constant:-4),
            right.leftAnchor.constraint(greaterThanOrEqualTo:left.rightAnchor,constant:8)
        ])
    }
    private func bottomBar(preview:Bool) -> UIView {
        if !splitActive {return makeRow(fullBottom(preview:preview),split:false,preview:preview)}
        let wrapper=UIView()
        let (l,r)=splitBottom(preview:preview)
        pinBanks(makeRow(l,split:false,preview:preview),makeRow(r,split:false,preview:preview),in:wrapper)
        return wrapper
    }
    // Independent banks anchored to physical display edges. Neither bank stretches across
    // the center; each has its own four rows and a working space key.
    private func makeSplitKeyboard(preview:Bool) -> UIView {
        let holder=UIView()
        let p=profile
        let left=UIStackView(),right=UIStackView()
        for bank in [left,right] {
            bank.axis = .vertical;bank.distribution = .fillEqually;bank.spacing=CGFloat(p.gap)
            bank.semanticContentAttribute = .forceLeftToRight
        }
        pinBanks(left,right,in:holder)
        let active=preview ? letterRows:rows
        for (index,letters) in active.enumerated(){
            let pivot = !arabic && (preview || page == .letters) && index==2 ? 4 : (letters.count+1)/2
            var l=letters.prefix(pivot).map{($0,$0,p.keyWidths[$0] ?? 1)}
            var r=letters.dropFirst(pivot).map{($0,$0,p.keyWidths[$0] ?? 1)}
            if index==2 {
                if !arabic || (!preview && page != .letters) {
                    l.insert(("shift",page == .letters || preview ? "⇧":(page == .numbers ? "#+=":"123"),1.2*(p.keyWidths["shift"] ?? 1)),at:0)
                }
                r.append(("delete","⌫",1.2*(p.keyWidths["delete"] ?? 1)))
            }
            // Maintain comparable key pitch on shorter rows, instead of inflating the few keys.
            let baseline=arabic ? 6.0:5.0
            let leftUnits=l.reduce(0.0){$0+$1.2},rightUnits=r.reduce(0.0){$0+$1.2}
            let lPad=max(0,baseline-leftUnits)*0.35,rPad=max(0,baseline-rightUnits)*0.35
            // Reclaim the outside edge; any short-row inset is toward the fold.
            left.addArrangedSubview(makeRow(l,split:false,preview:preview,rightPadding:lPad))
            right.addArrangedSubview(makeRow(r,split:false,preview:preview,leftPadding:rPad))
        }
        let (leftBottom,rightBottom)=splitBottom(preview:preview)
        left.addArrangedSubview(makeRow(leftBottom,split:false,preview:preview))
        right.addArrangedSubview(makeRow(rightBottom,split:false,preview:preview))
        return holder
    }
    private func toolButton(_ symbol: String, label: String, action: @escaping ()->Void) -> UIButton {
        let b=UIButton(type:.system); b.setImage(UIImage(systemName:symbol),for:.normal); b.tintColor=hex(palette.accent)
        b.accessibilityLabel=label; b.backgroundColor=hex(palette.special).withAlphaComponent(0.65); b.layer.cornerRadius=9
        b.addAction(UIAction{ _ in action() },for:.touchUpInside); return b
    }
    private func makeRow(_ entries: [(String,String,Double)], split: Bool, stagger: Bool = false, preview: Bool = false, leftPadding: Double = 0, rightPadding: Double = 0) -> UIView {
        let row = DuoKeyRow(); row.semanticContentAttribute = .forceLeftToRight; row.axis = .horizontal; row.spacing = CGFloat(profile.gap); row.alignment = .fill
        var weighted: [(UIView,CGFloat)] = []
        func addSpacer(_ weight:CGFloat) { let space=UIView(); row.addArrangedSubview(space); weighted.append((space,weight)) }
        if stagger { addSpacer(0.45) }; if leftPadding > 0 { addSpacer(CGFloat(leftPadding)) }
        for (i, entry) in entries.enumerated() {
            if split && i == entries.count / 2 { addSpacer(1.9) }
            if entry.0 == "spacer" {addSpacer(CGFloat(entry.2));continue}
            let btn = makeKey(id: entry.0, label: entry.1, preview: preview)
            row.addArrangedSubview(btn); weighted.append((btn, CGFloat(max(0.4, entry.2))))
        }
        if stagger { addSpacer(0.45) }; if rightPadding > 0 { addSpacer(CGFloat(rightPadding)) }
        if let first = weighted.first {
            for item in weighted.dropFirst() {
                let c = item.0.widthAnchor.constraint(equalTo: first.0.widthAnchor, multiplier: item.1 / first.1)
                c.priority = UILayoutPriority(999); c.isActive = true
            }
        }
        return row
    }
    private func makeKey(id: String, label: String, preview: Bool = false) -> UIButton {
        let btn = DuoKey(type: .custom); btn.accessibilityIdentifier = id; btn.touchSlop=CGFloat(profile.gap)/2
        let symbols = ["globe":"globe","emoji":"face.smiling","delete":"delete.left","return":"return","shift": (shifted || caps ? "shift.fill" : "shift")]
        let special = ["page","globe","emoji","lang","return","shift","delete","marks","period"].contains(id)
        let iconAllowed = (id != "shift" || page == .letters || preview) && !(id == "emoji" && !preview && panel == .emoji)
        let returnLabel: String? = {
            guard id == "return",!preview else{return nil}
            switch textDocumentProxy.returnKeyType {
            case .search: return arabic ? "بحث":"search"
            case .send: return arabic ? "إرسال":"send"
            case .go: return arabic ? "انتقال":"go"
            case .done: return arabic ? "تم":"done"
            case .next: return arabic ? "التالي":"next"
            default:return nil
            }
        }()
        if let returnLabel=returnLabel {btn.setTitle(returnLabel,for:.normal)}
        else if let name = symbols[id], iconAllowed {
            btn.setImage(UIImage(systemName:name,withConfiguration:UIImage.SymbolConfiguration(pointSize:preview ? 13 : 19,weight:.regular)),for:.normal)
            btn.tintColor=ink
        } else {
            let displayed = (!arabic && (page == .letters || preview) && (shifted || caps) && id.count == 1) ? label.uppercased() : label
            btn.setTitle(displayed, for: .normal)
        }
        btn.accessibilityLabel = id == "emoji" && !preview && panel == .emoji ? "Back to "+(arabic ? "Arabic":"English") : ["globe":"Next enabled keyboard","emoji":"Emoji keyboard","marks":"Arabic diacritics","period":"Period","delete":"Delete","return":"Return","shift":"Shift or symbols","space":"Space","lang":"Switch Mikey language","page":"Numbers or letters"][id] ?? label
        if id == "globe" {
            btn.accessibilityValue=arabic ? "العربية":"English"
            btn.accessibilityHint="Tap for the next enabled keyboard; hold for keyboard choices."
            if !preview {btn.accessibilityCustomActions=[UIAccessibilityCustomAction(name:"Choose language",target:self,selector:#selector(accessibleLanguageMenu(_:)))]}
        }
        btn.setTitleColor(ink, for: .normal)
        let size = CGFloat(profile.font) * (preview ? 0.66 : 1)
        btn.titleLabel?.font = .systemFont(ofSize: size * (special || id == "space" ? 0.72 : 1), weight: .regular)
        btn.titleLabel?.adjustsFontSizeToFitWidth = true; btn.titleLabel?.minimumScaleFactor = 0.5
        btn.setContentCompressionResistancePriority(.defaultLow, for: .horizontal); btn.setContentHuggingPriority(.defaultLow, for: .horizontal)
        btn.restingColor = (special ? hex(palette.special) : keyFill).withAlphaComponent(artwork == nil ? 1 : CGFloat(keyOpacity))
        btn.downColor = hex(palette.accent).withAlphaComponent(0.68)
        btn.backgroundColor=btn.restingColor
        btn.layer.cornerRadius = preview ? 6 : 9; btn.layer.borderWidth = theme >= 4 && theme < 10 ? 0.7 : 0
        btn.layer.borderColor = hex(palette.accent).withAlphaComponent(0.5).cgColor
        btn.layer.shadowOpacity=0
        btn.isUserInteractionEnabled = !preview
        if !preview {
            if id == "globe" && nativeMenuEnabled {
                // Optional OS picker; keep its anchor alive while iOS owns the gesture.
                btn.addTarget(self,action:#selector(nativeGlobe(_:event:)),for:.allTouchEvents)
            } else {
                btn.addAction(UIAction { [weak self] _ in self?.press(id) }, for: .touchUpInside)
                if id == "globe" {
                    let hold=UILongPressGestureRecognizer(target:self,action:#selector(holdLanguage(_:)))
                    hold.minimumPressDuration=0.38;hold.cancelsTouchesInView=true
                    btn.addGestureRecognizer(hold)
                }
            }
            if page == .letters && !arabic && id.count == 1 && id.first?.isLetter == true {letterButtons.append(btn)}
            if page == .letters && id == "shift" {shiftButtons.append(btn)}
        }
        if !preview && id == "delete" {
            let hold = UILongPressGestureRecognizer(target: self, action: #selector(holdDelete(_:)))
            hold.minimumPressDuration = 0.4; btn.addGestureRecognizer(hold)
        }
        if !preview && id == "space" {
            let pan = UIPanGestureRecognizer(target:self,action:#selector(spacePan(_:))); btn.addGestureRecognizer(pan)
        }
        if !preview, page == .letters, alternates[id] != nil {
            let hold=UILongPressGestureRecognizer(target:self,action:#selector(holdAlternative(_:)))
            hold.minimumPressDuration=0.42
            btn.addGestureRecognizer(hold)
        }
        if preview {
            resizeKeys.append(btn)
        } else if page == .letters && panel == .typing && id.count==1 && id.first?.isLetter==true {
            swipeKeys.append(btn)
            btn.addAction(UIAction{[weak self,weak btn] _ in if let btn=btn{self?.showKeyPopup(btn)}},for:.touchDown)
            btn.addAction(UIAction{[weak self] _ in self?.fadeKeyPopup()},for:[.touchUpInside,.touchUpOutside,.touchCancel])
        }
        rgbKeys.append(btn); return btn
    }
    private var alternates: [String:[String]] {
        ["ا":["أ","إ","آ","ٱ","ٰ"],"ء":["ء","ئ","ؤ","أ","إ"],"ى":["ى","ي","ئ"],"ة":["ة","ه"],"ي":["ى","ئ"],"ه":["ة"],"و":["ؤ"],"ل":["لا","لأ","لإ","لآ"],"د":["ذ"],"ت":["ة"],"ر":["ز"],"س":["ش"],"ص":["ض"],"ط":["ظ"],"ح":["ج","خ"],"ع":["غ"],"a":["á","à","â","ä","æ"],"e":["é","è","ê","ë"],"i":["í","ì","î","ï"],"o":["ó","ò","ô","ö"],"u":["ú","ù","û","ü"],"n":["ñ"],"c":["ç"]]
    }
    // Language chooser is a contained Mikey view, so long-pressing does not invoke
    // a remote iOS popover or tear down the keyboard during a touch sequence.
    @objc private func nativeGlobe(_ sender:UIButton,event:UIEvent) {
        guard keyboardVisible,!switchingSystemKeyboard,!languageTransitionPending else{return}
        if !nativeMenuActive {nativeMenuActive=true;cancelInputWork();stopRGB();closeKeyPopup()}
        handleInputModeList(from:sender,with:event)
        let touches=event.allTouches ?? []
        nativeMenuRecovery?.cancel()
        let ended=touches.contains(where:{$0.phase == .ended || $0.phase == .cancelled})
        let recovery=DispatchWorkItem{[weak self] in
            guard let self=self,self.keyboardVisible else{return}
            self.nativeMenuActive=false;self.nativeMenuRecovery=nil
            if self.needsRebuildOnAppear {self.needsRebuildOnAppear=false;self.queueLayoutRefresh()}
            self.startRGB();self.scheduleSuggestions()
        }
        nativeMenuRecovery=recovery
        DispatchQueue.main.asyncAfter(deadline:.now()+(ended ? 0.25:2.5),execute:recovery)
    }
    private func closeKeyPopup() {
        popupRemoval?.cancel();popupRemoval=nil
        keyPopup?.removeFromSuperview();keyPopup=nil
    }
    private func showKeyPopup(_ key:UIButton) {
        guard popupEnabled,keyboardVisible,!settingsOpen,!nativeMenuActive,swipeTrail==nil,
              let title=key.currentTitle,!title.isEmpty else{return}
        closeKeyPopup()
        let frame=key.convert(key.bounds,to:surface)
        guard frame.width>5,frame.height>5,surface.bounds.width>30 else{return}
        let w=min(surface.bounds.width-4,max(42,frame.width*1.45))
        let h=min(surface.bounds.height-4,max(43,frame.height*1.4))
        let x=max(2,min(frame.midX-w/2,surface.bounds.width-w-2))
        let y=max(2,frame.minY-h+6)
        let bubble=UILabel(frame:CGRect(x:x,y:y,width:w,height:h))
        bubble.text=title;bubble.textAlignment = .center;bubble.font = .systemFont(ofSize:min(42,max(27,CGFloat(profile.font)*1.55)),weight:.medium)
        bubble.adjustsFontSizeToFitWidth=true;bubble.textColor=ink
        bubble.backgroundColor=hex(palette.special);bubble.layer.cornerRadius=12
        bubble.layer.borderWidth=1;bubble.layer.borderColor=hex(palette.accent).withAlphaComponent(0.6).cgColor
        bubble.clipsToBounds=true;bubble.isUserInteractionEnabled=false
        surface.addSubview(bubble);keyPopup=bubble
        if !UIAccessibility.isReduceMotionEnabled{
            bubble.transform=CGAffineTransform(scaleX:0.86,y:0.86)
            UIView.animate(withDuration:0.10,delay:0,options:[.beginFromCurrentState,.allowUserInteraction],animations:{bubble.transform = .identity})
        }
    }
    private func fadeKeyPopup() {
        guard let bubble=keyPopup else{return}
        popupRemoval?.cancel()
        let job=DispatchWorkItem{[weak self,weak bubble] in
            guard let self=self,let bubble=bubble,self.keyPopup === bubble else{return}
            self.closeKeyPopup()
        }
        popupRemoval=job;DispatchQueue.main.asyncAfter(deadline:.now()+0.065,execute:job)
    }
    func gestureRecognizer(_ gestureRecognizer:UIGestureRecognizer,shouldReceive touch:UITouch)->Bool {
        if gestureRecognizer === swipePan {
            guard swipeEnabled,keyboardVisible,!settingsOpen,panel == .typing,page == .letters,!switchingSystemKeyboard,!nativeMenuActive,languageOverlay==nil else{return false}
            guard let key=touch.view as? DuoKey,swipeKeys.contains(where:{$0===key}),let id=key.accessibilityIdentifier else{return false}
            swipeLetters=[id];swipePoints=[touch.location(in:surface)]
            return true
        }
        if gestureRecognizer is UIPinchGestureRecognizer {return isWide && !settingsOpen && panel == .typing && !nativeMenuActive && languageOverlay==nil}
        return true
    }
    @objc private func changeSplitGesture(_ g:UIPinchGestureRecognizer) {
        if g.state == .began {pinchStart=g.scale;pinching=true;clearSwipe();closeKeyPopup()}
        if g.state == .ended {
            pinching=false
            let ratio=g.scale/max(0.1,pinchStart)
            if ratio>1.16 && !splitActive {profile.mode=2;persist();queueLayoutRefresh()}
            else if ratio<0.86 && splitActive {profile.mode=1;persist();queueLayoutRefresh()}
        } else if g.state == .cancelled || g.state == .failed {pinching=false}
    }
    private func clearSwipe() {
        swipeTrail?.removeFromSuperlayer();swipeTrail=nil
        swipeLetters.removeAll(keepingCapacity:true);swipePoints.removeAll(keepingCapacity:true)
    }
    private func sampleSwipe(_ point:CGPoint) {
        if swipePoints.last.map({hypot($0.x-point.x,$0.y-point.y)>3}) ?? true {swipePoints.append(point)}
        if swipePoints.count>180 {swipePoints.remove(at:1)}
        if let key=swipeKeys.min(by:{a,b in
            let p=a.convert(a.bounds,to:surface),q=b.convert(b.bounds,to:surface)
            return hypot(p.midX-point.x,p.midY-point.y)<hypot(q.midX-point.x,q.midY-point.y)
        }),let id=key.accessibilityIdentifier {
            let f=key.convert(key.bounds,to:surface)
            if f.insetBy(dx:-max(4,f.width*0.24),dy:-max(4,f.height*0.24)).contains(point),
              swipeLetters.last != id,swipeLetters.count<36{swipeLetters.append(id)}
        }
        let path=UIBezierPath()
        if let first=swipePoints.first {path.move(to:first);for pt in swipePoints.dropFirst(){path.addLine(to:pt)}}
        swipeTrail?.path=path.cgPath
    }
    @objc private func trackSwipe(_ g:UIPanGestureRecognizer) {
        guard keyboardVisible,!settingsOpen,!pinching,!switchingSystemKeyboard else{clearSwipe();return}
        switch g.state {
        case .began:
            closeKeyPopup();closeAlternates();cancelInputWork()
            let trail=CAShapeLayer();trail.strokeColor=hex(palette.accent).withAlphaComponent(0.8).cgColor
            trail.fillColor=UIColor.clear.cgColor;trail.lineWidth=4;trail.lineCap = .round;trail.lineJoin = .round
            surface.layer.addSublayer(trail);swipeTrail=trail;sampleSwipe(g.location(in:surface))
        case .changed:sampleSwipe(g.location(in:surface))
        case .ended:
            sampleSwipe(g.location(in:surface));let letters=swipeLetters;clearSwipe()
            if letters.count>=2 {
                let result=decodeSwipe(letters)
                if !result.isEmpty {
                    let word=(!arabic && (shifted || caps)) ? (caps ? result.uppercased():result.prefix(1).uppercased()+String(result.dropFirst())):result
                    textDocumentProxy.insertText(word+" ");shifted=false;manuallyShifted=false;updateCase()
                }
            } else if let letter=letters.first {press(letter)}
            scheduleSuggestions()
        case .cancelled,.failed:clearSwipe();scheduleSuggestions()
        default:break
        }
    }
    private func normalizedSwipe(_ word:String)->[Character] {
        let replacements:[Character:Character]=["أ":"ا","إ":"ا","آ":"ا","ٱ":"ا","ؤ":"و","ئ":"ي"]
        var result:[Character]=[]
        for character in word.lowercased() where character.isLetter {
            let c=replacements[character] ?? character
            if result.last != c {result.append(c)}
        }
        return result
    }
    private func swipeLexicon()->[(String,[Character],Int)] {
        let language=arabic ? "ar":"en"
        if let existing=lexiconCache[language]{return existing}
        let fallback=arabic ? "مرحبا السلام عليكم شلونك شخبارك تمام شكرا هلا البحرين اليوم بكره بكرة حبيبي انا انت ابي اريد كيف وين ليش مو احب ممكن صباح الخير مساء النور" : "hello hey hi how are you what where when why thanks thank please good morning night today tomorrow time never always love want need have about this that there their they from with just like really thing people keyboard language world iphone fold typing quick brown fox jumps over lazy dog"
        var words=fallback.split(separator:" ").map(String.init)
        if let url=Bundle.main.url(forResource:"Swipe-"+language,withExtension:"txt"),let data=try? String(contentsOf:url,encoding:.utf8){
            words += data.split(whereSeparator:{$0.isNewline}).prefix(15000).map{String($0.split(separator:" ").first ?? "")}
        }
        var seen=Set<String>(),out:[(String,[Character],Int)]=[]
        for word in words where word.count>=2 && word.count<=24 && word.allSatisfy({$0.isLetter}) && seen.insert(word).inserted {
            let path=normalizedSwipe(word)
            if path.count>=2{out.append((word,path,out.count))}
        }
        lexiconCache=[language:out];return out
    }
    private func decodeSwipe(_ letters:[String])->String {
        let path=normalizedSwipe(letters.joined())
        guard path.count>=2 else{return letters.first ?? ""}
        let candidates=swipeLexicon()
        var best=(word:"",score:Double.infinity)
        // Extra traversed letters are cheap; missing intended letters are more expensive.
        for (word,keys,rank) in candidates where keys.first==path.first && keys.last==path.last && keys.count<=path.count+3 {
            var previous=(0...path.count).map{Double($0)*0.32}
            for ch in keys {
                var row=[previous[0]+1.25]
                for i in 1...path.count {
                    row.append(min(previous[i]+1.25,row[i-1]+0.32,previous[i-1]+(ch==path[i-1] ? 0:1.5)))
                }
                previous=row
            }
            let score=previous[path.count]+log1p(Double(rank))*0.055
            if score<best.score {best=(word,score)}
        }
        return best.score<=max(1.5,Double(path.count)*0.62) ? best.word:letters.joined()
    }
    private func closeLanguageMenu() {
        languageOverlay?.removeFromSuperview();languageOverlay=nil
        languageMenu=nil;languageRows.removeAll();languageHighlight=nil
    }
    private func showLanguageMenu(from anchor:UIView?) {
        guard keyboardVisible,!rebuilding,!switchingSystemKeyboard,!languageTransitionPending,
              surface.bounds.width>100,surface.bounds.height>80 else{return}
        closeLanguageMenu();closeAlternates();cancelInputWork()
        let overlay=UIControl(frame:surface.bounds)
        overlay.autoresizingMask=[.flexibleWidth,.flexibleHeight]
        overlay.backgroundColor=UIColor.black.withAlphaComponent(0.12)
        overlay.addAction(UIAction{[weak self] _ in self?.closeLanguageMenu();self?.scheduleSuggestions()},for:.touchUpInside)
        overlay.accessibilityViewIsModal=true
        surface.addSubview(overlay)
        let anchorRect=anchor.map{$0.convert($0.bounds,to:surface)} ?? CGRect(x:12,y:surface.bounds.height-40,width:36,height:40)
        let menuWidth=min(238,surface.bounds.width-16)
        let rowHeight=min(43,max(28,(surface.bounds.height-26)/3))
        let menuHeight=rowHeight*3+8
        let x=max(8,min(anchorRect.minX-8,surface.bounds.width-menuWidth-8))
        let y=max(4,min(anchorRect.minY-menuHeight-6,surface.bounds.height-menuHeight-4))
        let menu=UIStackView(frame:CGRect(x:x,y:y,width:menuWidth,height:menuHeight))
        menu.axis = .vertical;menu.distribution = .fillEqually;menu.spacing=2
        menu.isLayoutMarginsRelativeArrangement=true
        menu.layoutMargins=UIEdgeInsets(top:3,left:4,bottom:3,right:4)
        menu.backgroundColor=hex(palette.bg);menu.layer.cornerRadius=12
        menu.layer.borderWidth=1;menu.layer.borderColor=hex(palette.accent).withAlphaComponent(0.45).cgColor
        menu.clipsToBounds=true
        let names=["English","العربية","Next iOS keyboard"]
        for choice in LanguageChoice.allCases {
            let index=choice.rawValue
            let selected=choice == (arabic ? .arabic:.english)
            let button=UIButton(type:.system)
            var config=UIButton.Configuration.plain()
            config.title=names[index]
            config.image=UIImage(systemName:selected ? "checkmark.circle.fill" : (choice == .system ? "keyboard":"circle"))
            config.imagePadding=10;config.baseForegroundColor=ink
            config.contentInsets=NSDirectionalEdgeInsets(top:0,leading:10,bottom:0,trailing:6)
            button.configuration=config;button.contentHorizontalAlignment = .leading
            button.backgroundColor=selected ? hex(palette.accent).withAlphaComponent(0.22):hex(palette.special)
            button.layer.cornerRadius=7
            button.accessibilityTraits=selected ? [.button,.selected]:.button
            button.addAction(UIAction{[weak self] _ in self?.chooseLanguage(choice)},for:.touchUpInside)
            menu.addArrangedSubview(button);languageRows.append(button)
        }
        overlay.addSubview(menu);menu.layoutIfNeeded();languageOverlay=overlay;languageMenu=menu
    }
    @objc private func accessibleLanguageMenu(_ action:UIAccessibilityCustomAction)->Bool {
        showLanguageMenu(from:surface.subviews.compactMap{findGlobe(in:$0)}.first)
        return languageOverlay != nil
    }
    private func findGlobe(in item:UIView)->UIView? {
        if item.accessibilityIdentifier == "globe",item.isUserInteractionEnabled{return item}
        for child in item.subviews {if let result=findGlobe(in:child){return result}}
        return nil
    }
    @objc private func holdLanguage(_ gesture:UILongPressGestureRecognizer) {
        switch gesture.state {
        case .began:
            showLanguageMenu(from:gesture.view)
        case .changed:
            guard let menu=languageMenu else{return}
            let point=gesture.location(in:menu)
            let candidate=languageRows.firstIndex(where:{$0.frame.contains(point)})
            languageHighlight=candidate.flatMap{LanguageChoice(rawValue:$0)}
            for (index,row) in languageRows.enumerated() {
                let choice=LanguageChoice(rawValue:index)
                let selected=choice == (arabic ? .arabic:.english)
                row.backgroundColor=choice == languageHighlight ? hex(palette.accent).withAlphaComponent(0.72):(selected ? hex(palette.accent).withAlphaComponent(0.22):hex(palette.special))
            }
        case .ended:
            if let menu=languageMenu {
                let point=gesture.location(in:menu)
                if let index=languageRows.firstIndex(where:{$0.frame.contains(point)}),let selected=LanguageChoice(rawValue:index) {chooseLanguage(selected)}
            }
            // A release on the globe keeps the menu open for a normal tap.
        case .cancelled,.failed:
            closeLanguageMenu();scheduleSuggestions()
        default:break
        }
    }
    private func chooseLanguage(_ choice:LanguageChoice) {
        closeLanguageMenu()
        switch choice {
        case .english: selectLanguage(arabic:false)
        case .arabic: selectLanguage(arabic:true)
        case .system: requestSystemKeyboard()
        }
    }
    private func selectLanguage(arabic target:Bool) {
        guard keyboardVisible,!switchingSystemKeyboard,!languageTransitionPending else{return}
        languageTransitionPending=true
        closeKeyPopup();clearSwipe()
        closeLanguageMenu();closeAlternates();cancelInputWork();stopRGB()
        arabic=target;shifted=false;caps=false;manuallyShifted=false;lastShift=nil;lastSpaceTime=0
        page = .letters;panel = .typing;emojiSearching=false;emojiQuery=""
        checker=nil;lastSuggestionWord=nil
        persist()
        // Update the active locale and replace keys after the touch callback finishes.
        DispatchQueue.main.async{[weak self] in
            guard let self=self else{return}
            guard self.keyboardVisible,!self.switchingSystemKeyboard else{self.needsRebuildOnAppear=true;return}
            self.primaryLanguage=target ? "ar":"en-US"
            guard self.keyboardVisible else{self.needsRebuildOnAppear=true;return}
            self.rebuild();self.updateAutomaticCase()
        }
    }
    private func requestSystemKeyboard() {
        guard keyboardVisible,!switchingSystemKeyboard,!languageTransitionPending else{return}
        switchingSystemKeyboard=true
        closeKeyPopup();clearSwipe()
        closeLanguageMenu();closeAlternates();cancelInputWork();stopRGB()
        layoutRefresh?.cancel();layoutRefresh=nil
        previewUpdate?.cancel();previewUpdate=nil
        persistUpdate?.cancel();persistUpdate=nil
        checker=nil;persist()
        // Use the public one-shot handoff instead of the remote hold-menu path.
        DispatchQueue.main.async{[weak self] in
            guard let self=self,self.keyboardVisible,self.switchingSystemKeyboard else{return}
            self.advanceToNextInputMode()
        }
        let recovery=DispatchWorkItem{[weak self] in
            guard let self=self,self.keyboardVisible,self.switchingSystemKeyboard else{return}
            self.switchingSystemKeyboard=false;self.handoffRecovery=nil
            if self.needsRebuildOnAppear {self.needsRebuildOnAppear=false;self.rebuild()}
            self.startRGB();self.scheduleSuggestions()
        }
        handoffRecovery=recovery
        DispatchQueue.main.asyncAfter(deadline:.now()+0.8,execute:recovery)
    }
    private func closeAlternates() {
        alternativeView?.removeFromSuperview();alternativeView=nil
        alternativeButtons.removeAll();alternativeValues.removeAll();alternativeSelection=nil
    }
    @objc private func holdAlternative(_ g:UILongPressGestureRecognizer) {
        guard let key=g.view as? UIButton,let id=key.accessibilityIdentifier else{return}
        switch g.state {
        case .began:
            closeKeyPopup();closeAlternates()
            guard let variants=alternates[id] else{return}
            alternativeValues=(!arabic && (caps || shifted)) ? variants.map{$0.uppercased()}:variants
            let anchor=key.convert(key.bounds,to:surface)
            guard !alternativeValues.isEmpty,surface.bounds.width>24 else{return}
            let width=min(surface.bounds.width-12,CGFloat(alternativeValues.count)*38)
            let x=max(6,min(anchor.midX-width/2,surface.bounds.width-width-6))
            let y=max(2,anchor.minY-49)
            let popup=UIStackView(frame:CGRect(x:x,y:y,width:width,height:45))
            popup.axis = .horizontal;popup.distribution = .fillEqually;popup.spacing=2
            popup.backgroundColor=hex(palette.special);popup.layer.cornerRadius=9;popup.clipsToBounds=true
            for (i,value) in alternativeValues.enumerated(){
                let b=UIButton(type:.system);b.setTitle(value,for:.normal);b.setTitleColor(ink,for:.normal);b.titleLabel?.font = .systemFont(ofSize:22)
                b.addAction(UIAction{[weak self] _ in self?.commitAlternative(i)},for:.touchUpInside)
                popup.addArrangedSubview(b);alternativeButtons.append(b)
            }
            surface.addSubview(popup);alternativeView=popup
            alternativeSelection=nil
        case .changed:
            guard let popup=alternativeView,!alternativeButtons.isEmpty else{return}
            let point=g.location(in:popup)
            if point.y<=popup.bounds.height+14 && point.y>=(-30) {
                let i=min(alternativeButtons.count-1,max(0,Int(point.x/max(1,popup.bounds.width)*CGFloat(alternativeButtons.count))))
                alternativeSelection=i
                for (index,b) in alternativeButtons.enumerated(){b.backgroundColor=index==i ? hex(palette.accent).withAlphaComponent(0.6):.clear}
            } else {alternativeSelection=nil;alternativeButtons.forEach{$0.backgroundColor = .clear}}
        case .ended:
            if let i=alternativeSelection {commitAlternative(i)}
            else { // Keep the chooser briefly available for a separate tap.
                DispatchQueue.main.asyncAfter(deadline:.now()+2.0){[weak self,weak popup=alternativeView] in if self?.alternativeView === popup {self?.closeAlternates()}}
            }
        case .cancelled,.failed:closeAlternates()
        default:break
        }
    }
    private func commitAlternative(_ index:Int){
        guard alternativeValues.indices.contains(index) else{return}
        let value=alternativeValues[index];closeAlternates();textDocumentProxy.insertText(value)
        if shifted && !caps {shifted=false;manuallyShifted=false;updateCase()}
        scheduleSuggestions()
    }
    @objc private func spacePan(_ g: UIPanGestureRecognizer) {
        guard keyboardVisible,!switchingSystemKeyboard,!settingsOpen else{return}
        let delta=g.translation(in:g.view).x
        let n=Int(delta/14)
        if n != 0 { textDocumentProxy.adjustTextPosition(byCharacterOffset:n); g.setTranslation(.zero,in:g.view) }
    }
    @objc private func holdDelete(_ recognizer: UILongPressGestureRecognizer) {
        if recognizer.state == .began {
            textDocumentProxy.deleteBackward()
            deleteTimer?.invalidate()
            deleteTimer = Timer.scheduledTimer(withTimeInterval: 0.11, repeats: true) { [weak self] _ in guard let self=self,self.keyboardVisible,!self.rebuilding else{return};self.textDocumentProxy.deleteBackward();self.scheduleSuggestions() }
        } else if recognizer.state == .ended || recognizer.state == .cancelled || recognizer.state == .failed {
            deleteTimer?.invalidate(); deleteTimer = nil; scheduleSuggestions(); updateAutomaticCase()
        }
    }
    private func press(_ id: String) {
        guard keyboardVisible,!rebuilding,!insertingText,!switchingSystemKeyboard,!languageTransitionPending,!nativeMenuActive else{return}
        insertingText=true
        defer{insertingText=false}
        caseRefresh?.cancel();caseRefresh=nil
        closeAlternates()
        if haptic { feedback.impactOccurred(); feedback.prepare() }
        let now=ProcessInfo.processInfo.systemUptime
        if id != "space" {lastSpaceTime=0}; if id != "shift" {lastShift=nil}
        switch id {
        case "delete": textDocumentProxy.deleteBackward(); updateAutomaticCase()
        case "space":
            if doubleSpacePeriod, now-lastSpaceTime<0.45, let before=textDocumentProxy.documentContextBeforeInput,before.hasSuffix(" "),before.dropLast().last?.isLetter == true {
                textDocumentProxy.deleteBackward();textDocumentProxy.insertText(". ");lastSpaceTime=0
            } else {textDocumentProxy.insertText(" ");lastSpaceTime=now}
            manuallyShifted=false;updateAutomaticCase()
        case "return": textDocumentProxy.insertText("\n");manuallyShifted=false;updateAutomaticCase()
        case "period": textDocumentProxy.insertText(arabic ? "،" : ".")
        case "globe": requestSystemKeyboard();return
        case "lang": selectLanguage(arabic:!arabic);return
        case "settings": settingsOpen = true; selectedKey = arabic ? "ا" : "a"; settingsTab=0; rebuild()
        case "clipboard": panel = .clipboard; clipMessage=""; rebuild()
        case "emoji":
            if panel == .emoji {panel = .typing;page = .letters}
            else {panel = .emoji;searchArabic=arabic}
            emojiSearching=false;emojiQuery="";rebuild()
        case "marks": page = page == .marks ? .letters:.marks; panel = .typing; rebuild()
        case "page": page = panel == .emoji || page == .letters ? .numbers : .letters; panel = .typing; rebuild()
        case "shift":
            manuallyShifted = true
            if page == .marks { page = .letters; rebuild(); return }
            else if page != .letters { page = page == .numbers ? .symbols : .numbers }
            else if caps { caps = false; shifted = false }
            else if let last = lastShift, Date().timeIntervalSince(last) < 0.4 { caps = true; shifted = true }
            else { shifted.toggle(); lastShift = Date() }
            if page == .letters {updateCase()} else {rebuild()}
        default:
            let consumeShift=shifted && !caps
            textDocumentProxy.insertText(!arabic && page == .letters && (caps || shifted) ? id.uppercased() : id)
            if consumeShift { shifted = false; manuallyShifted=false; updateCase() }
        }
        scheduleSuggestions()
    }

    private func stopRGB() { timer?.invalidate(); timer = nil }
    private func startRGB() {
        stopRGB()
        guard keyboardVisible,!switchingSystemKeyboard,!languageTransitionPending,!nativeMenuActive,rgb > 0, !rgbKeys.isEmpty else { return }
        paintRGB()
        guard rgb == 2, !UIAccessibility.isReduceMotionEnabled, !ProcessInfo.processInfo.isLowPowerModeEnabled else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 6.0, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            if ProcessInfo.processInfo.isLowPowerModeEnabled { self.stopRGB(); return }
            self.phase = (self.phase + CGFloat(self.speed) / 14).truncatingRemainder(dividingBy: 1)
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
    private func activeWord(_ context:String? = nil) -> String {
        guard let before=context ?? textDocumentProxy.documentContextBeforeInput, before.last?.isLetter == true else{return ""}
        return String(before.suffix(64).split(whereSeparator:{ !$0.isLetter }).last ?? "")
            .trimmingCharacters(in:.whitespacesAndNewlines)
    }
    override func textDidChange(_ textInput: UITextInput?) {
        super.textDidChange(textInput)
        guard keyboardVisible,!insertingText,!rebuilding,!switchingSystemKeyboard,!languageTransitionPending,panel == .typing,!settingsOpen else{return}
        caseRefresh?.cancel()
        let work=DispatchWorkItem{[weak self] in
            guard let self=self,self.keyboardVisible,!self.insertingText,!self.rebuilding,!self.switchingSystemKeyboard,!self.languageTransitionPending else{return}
            self.caseRefresh=nil;self.updateAutomaticCase()
        }
        caseRefresh=work;DispatchQueue.main.asyncAfter(deadline:.now()+0.08,execute:work)
        scheduleSuggestions()
    }
    private func scheduleSuggestions() {
        suggestionTimer?.invalidate()
        guard keyboardVisible,suggestionsEnabled,!switchingSystemKeyboard,!languageTransitionPending,!nativeMenuActive,languageOverlay==nil,!settingsOpen,panel == .typing else{return}
        suggestionTimer=Timer.scheduledTimer(withTimeInterval:0.45,repeats:false){ [weak self] _ in self?.refreshSuggestions() }
    }
    private func refreshSuggestions() {
        guard keyboardVisible,!rebuilding,!switchingSystemKeyboard,!languageTransitionPending,!nativeMenuActive,languageOverlay==nil,panel == .typing,!settingsOpen else{return}
        let prior=textDocumentProxy.documentContextBeforeInput ?? "";let word=activeWord(prior); guard word != lastSuggestionWord else{return};lastSuggestionWord=word
        var words=arabic ? ["أنا","إن شاء الله","شكراً"] : ["I","the","you"]
        let supported=UITextChecker.availableLanguages
        let language = supported.first{ $0.lowercased().hasPrefix(arabic ? "ar" : "en") }
        if !word.isEmpty, let end=prior.last, end.isLetter {
            let range=NSRange(location:0,length:(word as NSString).length)
            var options:[String]=[]
            if let lang=language, word.count>=2, word.count<=24 {
                if checker==nil {checker=UITextChecker()}
                options=Array((checker?.completions(forPartialWordRange:range,in:word,language:lang) ?? []).prefix(12))
            }
            if arabic {
                let common=["مرحبا","السلام","عليكم","وعليكم","هلا","شلونك","شلون","شخبارك","الحمدلله","الحمد","تمام","زين","أخبار","شكرا","شكراً","العفو","حياك","الله","إن شاء الله","ما شاء الله","إن شاء","صباح","مساء","الخير","النور","تصبح","بخير","ممكن","أكيد","اي","إي","نعم","لا","مو","ليش","شنو","وين","متى","ابي","أبي","أبغي","ابغي","عادي","وايد","واجد","خلاص","الحين","باجر","أمس","اليوم","توني","عندي","عندك","جديد","جميل","ممتاز","مشكور","مشكورة","يعطيك","العافية","الله يعافيك","مع السلامة","أحبك","أحب","أقدر","أعتقد","آسف","آسفة","لو سمحت","مبروك","تفضل","تفضلي","أنا","أنت","انتي","انت","كيف","ليش","هذي","هذا","هاذي","هاذا","هناك","هني","هنا","إلى","على","مع","عشان","لأن","لكن","يعني","صدق","والله","حلو","حلوة","حبيبي","حبيبتي","بالتوفيق","البحرين","رفاع","الرفاع","المحرق","المنامة"]
                options += common.filter{$0.hasPrefix(word) && $0 != word}
            }
            var seen=Set<String>(); words=Array(([word]+options).filter{seen.insert($0).inserted}.prefix(3))
        }
        for (i,b) in suggestions.enumerated(){ b.setTitle(i<words.count ? words[i] : "",for:.normal) }
    }
    private func acceptSuggestion(_ text:String) {
        if let end=textDocumentProxy.documentContextBeforeInput?.last, end.isLetter { for _ in activeWord() { textDocumentProxy.deleteBackward() } }
        textDocumentProxy.insertText(text+" "); scheduleSuggestions()
    }
    private func panelStack(_ title:String) -> UIStackView {
        let root=UIStackView(); root.axis = .vertical; root.spacing=7; root.translatesAutoresizingMaskIntoConstraints=false; surface.addSubview(root)
        NSLayoutConstraint.activate([root.topAnchor.constraint(equalTo:surface.topAnchor,constant:5),root.bottomAnchor.constraint(equalTo:surface.bottomAnchor,constant:-6),root.leadingAnchor.constraint(equalTo:surface.leadingAnchor,constant:8),root.trailingAnchor.constraint(equalTo:surface.trailingAnchor,constant:-8)])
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
        guard hasFullAccess else { clipMessage="Enable Allow Full Access for Mikey in iOS keyboard settings to read the clipboard."; rebuild(); return }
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
    private func emojiByString(_ value:String)->EmojiEntry {
        let catalog=emojiCatalog
        if emojiIndex.isEmpty {
            for (index,entry) in catalog.enumerated(){
                emojiIndex[entry.emoji]=index
                for variant in entry.variants{emojiIndex[variant]=index}
            }
        }
        if let index=emojiIndex[value],catalog.indices.contains(index){
            let entry=catalog[index]
            if value==entry.emoji{return entry}
            return EmojiEntry(emoji:value,name:entry.name,group:entry.group,keywords:entry.keywords,variants:[entry.emoji]+entry.variants.filter{$0 != value})
        }
        return EmojiEntry(emoji:value,name:value,group:"Recent",keywords:value,variants:[])
    }
    private func insertEmoji(_ value:String) {
        textDocumentProxy.insertText(value)
        if haptic {feedback.impactOccurred()}
        var recent=emojiRecents.filter{$0 != value};recent.insert(value,at:0);emojiRecents=Array(recent.prefix(80))
        // Do not reorder under the user's finger; refresh next time the picker opens.
    }
    private var isEmojiFiltering:Bool {!emojiQuery.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty}
    private func queueEmojiSearch(){
        queryLabel?.text=emojiQuery.isEmpty ? (searchArabic ? "ابحث عن الرموز":"Search emojis") : emojiQuery
        emojiSearchTimer?.invalidate()
        emojiSearchTimer=Timer.scheduledTimer(withTimeInterval:0.12,repeats:false){[weak self] _ in self?.reloadEmoji()}
    }
    private func updateEmojiCategory(_ category:Int) {
        guard (0...emojiGroups.count).contains(category) else{return}
        emojiCategory=category
        emojiHeading?.text=category==0 ? "Recently used":emojiGroups[category-1]
        for (i,b) in emojiTabs.enumerated(){
            b.backgroundColor=i==category ? hex(palette.accent).withAlphaComponent(0.26):.clear
            b.tintColor=i==category ? hex(palette.accent):ink
            b.accessibilityTraits=i==category ? [.button,.selected]:.button
        }
    }
    private func jumpToEmojiCategory(_ index:Int,animated:Bool=false) {
        guard let grid=emojiGrid,!isEmojiFiltering,emojiSections.indices.contains(index),!emojiSections[index].isEmpty else{return}
        surface.layoutIfNeeded()
        guard grid.bounds.width>1,grid.bounds.height>1 else{return}
        grid.layoutIfNeeded()
        guard grid.numberOfSections>index,grid.numberOfItems(inSection:index)>0,
              let attributes=grid.layoutAttributesForItem(at:IndexPath(item:0,section:index)) else{return}
        let maximum=max(0,grid.contentSize.width-grid.bounds.width)
        grid.setContentOffset(CGPoint(x:min(maximum,max(0,attributes.frame.minX-3)),y:0),animated:animated)
        updateEmojiCategory(index)
    }
    private func reloadEmoji() {
        guard panel == .emoji,let grid=emojiGrid else{return}
        let query=emojiQuery.trimmingCharacters(in:.whitespacesAndNewlines)
        if !query.isEmpty {
            let words=query.lowercased().split(separator:" ").map(String.init)
            shownEmoji=emojiCatalog.filter{ e in let text=(e.name+" "+e.keywords+" "+e.emoji).lowercased();return words.allSatisfy{text.contains($0)}}
            emojiSections=[shownEmoji]
            emojiHeading?.text=shownEmoji.isEmpty ? "No matching emojis":"Search results · "+String(shownEmoji.count)
        } else {
            var recents=emojiRecents.map(emojiByString)
            if recents.isEmpty {recents=[emojiByString("😀")]}
            emojiSections=[recents]+groupedEmoji
            updateEmojiCategory(emojiCategory)
        }
        queryLabel?.text=emojiQuery.isEmpty ? (searchArabic ? "ابحث عن الرموز":"Search emojis") : emojiQuery
        grid.reloadData()
        surface.layoutIfNeeded();grid.layoutIfNeeded()
        if isEmojiFiltering {emojiGrid?.setContentOffset(.zero,animated:false)}
        else {jumpToEmojiCategory(emojiCategory)}
    }
    private func makeEmoji() {
        let root=UIStackView();root.axis = .vertical;root.spacing=CGFloat(profile.gap);root.translatesAutoresizingMaskIntoConstraints=false
        surface.addSubview(root)
        pinRoot(root,to:surface)
        emojiTabs.removeAll()
        let heading=UILabel();heading.textColor=ink.withAlphaComponent(0.75);heading.font = .systemFont(ofSize:12,weight:.semibold)
        emojiHeading=heading
        let search=UIStackView();search.axis = .horizontal;search.spacing=4
        let toggle=toolButton("magnifyingglass",label:"Search emojis"){[weak self] in self?.emojiSearching=true;self?.rebuild()};toggle.widthAnchor.constraint(equalToConstant:32).isActive=true
        let query=UILabel();query.textColor=ink;query.font = .systemFont(ofSize:14);query.text=emojiQuery.isEmpty ? (searchArabic ? "ابحث عن الرموز":"Search emojis") : emojiQuery;queryLabel=query
        query.backgroundColor=hex(palette.special).withAlphaComponent(0.65);query.layer.cornerRadius=7;query.clipsToBounds=true;query.isUserInteractionEnabled=true;query.addGestureRecognizer(UITapGestureRecognizer(target:self,action:#selector(openEmojiSearch)))
        let clear=toolButton("xmark.circle",label:"Clear emoji search"){[weak self] in self?.emojiQuery="";self?.reloadEmoji()};clear.widthAnchor.constraint(equalToConstant:30).isActive=true
        search.addArrangedSubview(toggle);search.addArrangedSubview(query);search.addArrangedSubview(clear)
        search.heightAnchor.constraint(equalToConstant:toolbarHeight).isActive=true;root.addArrangedSubview(search);root.addArrangedSubview(heading)
        let layout=UICollectionViewFlowLayout();layout.scrollDirection = .horizontal;layout.minimumInteritemSpacing=2;layout.minimumLineSpacing=3
        layout.sectionInset=UIEdgeInsets(top:1,left:3,bottom:1,right:9)
        let grid=UICollectionView(frame:.zero,collectionViewLayout:layout);grid.backgroundColor = .clear;grid.dataSource=self;grid.delegate=self
        grid.register(DuoEmojiCell.self,forCellWithReuseIdentifier:"emoji");grid.alwaysBounceHorizontal=true
        grid.showsHorizontalScrollIndicator=false;grid.showsVerticalScrollIndicator=false
        root.addArrangedSubview(grid);emojiGrid=grid
        if !emojiSearching {
            let bottom=UIStackView();bottom.axis = .horizontal;bottom.distribution = .fillEqually;bottom.spacing=2
            let icons=["clock","face.smiling","hand.wave","pawprint","fork.knife","car","soccerball","lightbulb","heart","flag"]
            for (index,icon) in icons.enumerated(){
                let b=UIButton(type:.system);b.setImage(UIImage(systemName:icon,withConfiguration:UIImage.SymbolConfiguration(pointSize:18)),for:.normal)
                b.tintColor=ink;b.layer.cornerRadius=8;b.accessibilityLabel=index==0 ? "Recently used":emojiGroups[index-1]
                b.addAction(UIAction{[weak self] _ in self?.jumpToEmojiCategory(index)},for:.touchUpInside)
                emojiTabs.append(b);bottom.addArrangedSubview(b)
            }
            let del=toolButton("delete.left",label:"Delete"){[weak self] in self?.textDocumentProxy.deleteBackward()}
            bottom.addArrangedSubview(del)
            bottom.heightAnchor.constraint(equalToConstant:landscape ? 27 : 34).isActive=true;root.addArrangedSubview(bottom)
        }
        if emojiSearching {
            let mini=UIStackView();mini.axis = .vertical;mini.distribution = .fillEqually;mini.spacing=2
            let inputRows=searchArabic ? ["ضصثقفغعهخحج","شسيبلاتنمكة","ءظطذدزروى"]:["qwertyuiop","asdfghjkl","zxcvbnm"]
            for chars in inputRows {
                let line=UIStackView();line.axis = .horizontal;line.spacing=2;line.distribution = .fillEqually
                for ch in chars {
                    let b=UIButton(type:.system);b.setTitle(String(ch),for:.normal);b.setTitleColor(ink,for:.normal);b.backgroundColor=keyFill;b.layer.cornerRadius=4
                    b.titleLabel?.font = .systemFont(ofSize:15)
                    b.addAction(UIAction{[weak self] _ in self?.emojiQuery.append(ch);self?.queueEmojiSearch()},for:.touchUpInside);line.addArrangedSubview(b)
                };mini.addArrangedSubview(line)
            }
            let tools=UIStackView();tools.axis = .horizontal;tools.distribution = .fillEqually;tools.spacing=3
            for (label, action) in [(searchArabic ? "EN":"عربي",0),("Space",1),("⌫",2),("Done",3)] {
                let b=UIButton(type:.system);b.setTitle(label,for:.normal);b.setTitleColor(ink,for:.normal);b.backgroundColor=hex(palette.special);b.layer.cornerRadius=5;b.titleLabel?.font = .systemFont(ofSize:13)
                b.addAction(UIAction{[weak self] _ in guard let self=self else{return};switch action {case 0:self.searchArabic.toggle();self.rebuild();case 1:self.emojiQuery.append(" ");self.queueEmojiSearch();case 2:if !self.emojiQuery.isEmpty{self.emojiQuery.removeLast()};self.queueEmojiSearch();default:self.emojiSearching=false;self.emojiQuery="";self.rebuild()}},for:.touchUpInside);tools.addArrangedSubview(b)
            };mini.addArrangedSubview(tools);mini.heightAnchor.constraint(equalToConstant:landscape || profile.height<245 ? 90 : 108).isActive=true;root.addArrangedSubview(mini)
        }
        let footer=bottomBar(preview:false)
        root.addArrangedSubview(footer)
        // Exactly the typing row's position, width and nominal height.
        footer.heightAnchor.constraint(equalTo:root.heightAnchor,multiplier:0.25,constant:-toolbarHeight/4-CGFloat(profile.gap)).isActive=true
        let gridMinimum=grid.heightAnchor.constraint(greaterThanOrEqualToConstant:20);gridMinimum.priority = .defaultHigh;gridMinimum.isActive=true
        reloadEmoji()
    }
    @objc private func openEmojiSearch(){emojiSearching=true;rebuild()}
    func numberOfSections(in collectionView:UICollectionView)->Int {collectionView === emojiGrid ? emojiSections.count:0}
    func collectionView(_ collectionView:UICollectionView,numberOfItemsInSection section:Int)->Int {collectionView === emojiGrid && emojiSections.indices.contains(section) ? emojiSections[section].count:0}
    func collectionView(_ collectionView:UICollectionView,cellForItemAt indexPath:IndexPath)->UICollectionViewCell {
        let reusable=collectionView.dequeueReusableCell(withReuseIdentifier:"emoji",for:indexPath)
        guard let cell=reusable as? DuoEmojiCell else{return reusable}
        guard collectionView === emojiGrid,emojiSections.indices.contains(indexPath.section),emojiSections[indexPath.section].indices.contains(indexPath.item) else{cell.glyph.text=nil;cell.accessibilityLabel=nil;return cell}
        let item=emojiSections[indexPath.section][indexPath.item]
        cell.glyph.text=selectedTone[item.emoji] ?? item.emoji;cell.accessibilityLabel=item.name;return cell
    }
    func collectionView(_ collectionView:UICollectionView,didSelectItemAt indexPath:IndexPath) {
        guard collectionView === emojiGrid,emojiSections.indices.contains(indexPath.section),emojiSections[indexPath.section].indices.contains(indexPath.item) else{return}
        let item=emojiSections[indexPath.section][indexPath.item]
        insertEmoji(selectedTone[item.emoji] ?? item.emoji)
    }
    func collectionView(_ collectionView:UICollectionView,layout collectionViewLayout:UICollectionViewLayout,sizeForItemAt indexPath:IndexPath)->CGSize {
        let h=collectionView.bounds.height
        guard h.isFinite,h>2 else{return CGSize(width:41,height:1)}
        let rows=max(1,Int((h-2)/40))
        return CGSize(width:41,height:max(1,min(50,floor((h-2-CGFloat(rows-1)*2)/CGFloat(rows)))))
    }
    func scrollViewDidEndDecelerating(_ scrollView:UIScrollView){syncEmojiScroll(scrollView)}
    func scrollViewDidEndDragging(_ scrollView:UIScrollView,willDecelerate decelerate:Bool){if !decelerate {syncEmojiScroll(scrollView)}}
    private func syncEmojiScroll(_ scroll:UIScrollView) {
        guard let grid=emojiGrid,scroll === grid,!isEmojiFiltering else{return}
        let visible=grid.indexPathsForVisibleItems.sorted {a,b in
            let ax=grid.layoutAttributesForItem(at:a)?.frame.minX ?? 0
            let bx=grid.layoutAttributesForItem(at:b)?.frame.minX ?? 0
            return ax<bx
        }
        if let first=visible.first{updateEmojiCategory(first.section)}
    }
    func collectionView(_ collectionView:UICollectionView,contextMenuConfigurationForItemAt indexPath:IndexPath,point:CGPoint)->UIContextMenuConfiguration? {
        guard collectionView === emojiGrid,emojiSections.indices.contains(indexPath.section),emojiSections[indexPath.section].indices.contains(indexPath.item) else{return nil}
        let entry=emojiSections[indexPath.section][indexPath.item];guard !entry.variants.isEmpty else{return nil}
        return UIContextMenuConfiguration(identifier:nil,previewProvider:nil){[weak self] _ in
            UIMenu(title:"Choose skin tone",options:.displayInline,children:([entry.emoji]+entry.variants).map{ value in
                UIAction(title:value){[weak self] _ in
                    guard let self=self else{return}
                    self.selectedTone[entry.emoji]=value
                    self.insertEmoji(value)
                    if let cell=self.emojiGrid?.cellForItem(at:indexPath) as? DuoEmojiCell {cell.glyph.text=value}
                }
            })
        }
    }
    private func importWallpaper() {
        guard hasFullAccess,let image=UIPasteboard.general.image else {
            let alert=UIAlertController(title:"Photo unavailable",message:hasFullAccess ? "Copy a photo in Photos first, then try again.":"Enable Allow Full Access for Mikey to import a copied photo.",preferredStyle:.alert)
            alert.addAction(UIAlertAction(title:"OK",style:.cancel));present(alert,animated:true);return
        }
        let scale=min(1,1400/max(image.size.width,image.size.height))
        let size=CGSize(width:max(1,image.size.width*scale),height:max(1,image.size.height*scale))
        let format=UIGraphicsImageRendererFormat();format.scale=1;format.opaque=true
        let resized=UIGraphicsImageRenderer(size:size,format:format).image{_ in image.draw(in:CGRect(origin:.zero,size:size))}
        if let d=resized.jpegData(compressionQuality:0.84){prefs.set(d,forKey:"customWallpaperV3");customWall=UIImage(data:d);theme=10;persist();rebuild()}
    }
    private func refreshPreview() {
        guard let holder=previewHolder else{return}
        stopRGB();rgbKeys.removeAll();resizeKeys.removeAll()
        holder.subviews.forEach{$0.removeFromSuperview()}
        holder.backgroundColor=hex(palette.bg)
        let maxHeight=max(76,(resizeCanvas?.bounds.height ?? 150)-10)
        previewHeight?.constant=min(maxHeight,max(76,CGFloat(profile.height)*0.48))
        makeKeyboard(in:holder,preview:true)
        resizeCanvas?.layoutIfNeeded();holder.layoutIfNeeded()
        if let canvas=resizeCanvas {updateResizeGrips(in:canvas)}
        startRGB()
    }
    private func updateResizeGrips(in canvas:UIView) {
        resizeGrips.forEach{$0.removeFromSuperview()};resizeGrips.removeAll()
        guard let holder=previewHolder,holder.bounds.width>20,holder.bounds.height>30 else{return}
        let f=holder.convert(holder.bounds,to:canvas)
        let effective=max(40,f.width*CGFloat(widthPercent/100)-CGFloat(profile.horizontalInset*2))
        let minX=f.midX-effective/2,maxX=f.midX+effective/2
        func grip(_ name:String,_ title:String,_ rect:CGRect) {
            let label=UILabel(frame:rect);label.text=title;label.textAlignment = .center
            label.font = .systemFont(ofSize:13,weight:.bold);label.textColor=hex(palette.bg)
            label.backgroundColor=hex(palette.accent);label.layer.cornerRadius=6;label.clipsToBounds=true
            label.accessibilityIdentifier=name;label.isUserInteractionEnabled=false
            canvas.addSubview(label);resizeGrips.append(label)
        }
        grip("height","↕",CGRect(x:f.midX-21,y:max(0,f.minY-4),width:42,height:18))
        grip("width-left","↔",CGRect(x:max(0,minX),y:f.midY-12,width:20,height:24))
        grip("width-right","↔",CGRect(x:min(canvas.bounds.width-20,maxX-20),y:f.midY-12,width:20,height:24))
        if splitActive {
            let l=minX+effective*CGFloat(leftWidth/200)-4
            let r=maxX-effective*CGFloat(rightWidth/200)+4
            grip("left-bank","↔",CGRect(x:max(minX,l-13),y:f.midY-12,width:13,height:24))
            grip("right-bank","↔",CGRect(x:min(maxX-13,r),y:f.midY-12,width:13,height:24))
        }
        resizeReadout?.text="\(Int(widthPercent))% wide · \(Int(profile.height)) pt tall · drag a key"
    }
    @objc private func dragResize(_ gesture:UIPanGestureRecognizer) {
        guard let canvas=resizeCanvas,let holder=previewHolder else{return}
        let point=gesture.location(in:canvas),delta=gesture.translation(in:canvas)
        if gesture.state == .began {
            resizeTarget=nil;resizeSign=1
            let start=CGPoint(x:point.x-delta.x,y:point.y-delta.y)
            if let grip=resizeGrips.first(where:{$0.frame.insetBy(dx:-5,dy:-4).contains(start)}) {
                switch grip.accessibilityIdentifier {
                case "height":resizeTarget = .height;resizeInitial=profile.height
                case "width-left":resizeTarget = .width;resizeInitial=widthPercent;resizeSign = -1
                case "width-right":resizeTarget = .width;resizeInitial=widthPercent
                case "left-bank":resizeTarget = .leftBank;resizeInitial=leftWidth
                case "right-bank":resizeTarget = .rightBank;resizeInitial=rightWidth;resizeSign = -1
                default:break
                }
            } else if let key=resizeKeys.first(where:{$0.convert($0.bounds,to:canvas).contains(start)}),let id=key.accessibilityIdentifier {
                let isLeft=key.convert(key.bounds,to:canvas).midX<holder.convert(holder.bounds,to:canvas).midX
                resizeTarget = .key(id,isLeft)
                if id=="space" {resizeInitial=splitActive ? (isLeft ? leftSpace:rightSpace):profile.space}
                else {resizeInitial=profile.keyWidths[id] ?? 1}
                if splitActive && id=="space" && !isLeft {resizeSign = -1}
            }
            return
        }
        guard let target=resizeTarget else{return}
        if gesture.state == .changed || gesture.state == .ended {
            let scale=max(120,holder.bounds.width)
            let dx=Double(delta.x)*resizeSign
            switch target {
            case .height:profile.height=bounded(resizeInitial-Double(delta.y)*2,200,400,265)
            case .width:widthPercent=bounded(resizeInitial+dx/Double(scale)*200,60,100,100)
            case .leftBank:leftWidth=bounded(resizeInitial+dx/Double(scale)*200,48,100,94)
            case .rightBank:rightWidth=bounded(resizeInitial+dx/Double(scale)*200,48,100,94)
            case .key(let id,let left):
                if id=="space" {
                    let value=bounded(resizeInitial+dx/22,splitActive ? 1:2,9,5)
                    if splitActive {if left {leftSpace=value}else{rightSpace=value}}else{profile.space=value}
                } else {profile.keyWidths[id]=bounded(resizeInitial+dx/35,0.6,2,1)}
            }
            queuePreview()
        }
        if gesture.state == .ended || gesture.state == .cancelled || gesture.state == .failed {
            resizeTarget=nil;persist();queuePreview()
        }
    }
    private func resetGeometry() {
        profile=landscape ? Profile(height:225,mode:0):(isWide ? Profile(height:285,mode:0):Profile())
        widthPercent=100;leftWidth=94;rightWidth=94;leftSpace=5;rightSpace=5;persist();rebuild()
    }
    private func makeSettings() {
        let outer=UIStackView();outer.axis = .vertical;outer.spacing=4
        outer.translatesAutoresizingMaskIntoConstraints=false;outer.semanticContentAttribute = .forceLeftToRight;surface.addSubview(outer)
        NSLayoutConstraint.activate([outer.topAnchor.constraint(equalTo:surface.topAnchor,constant:4),outer.bottomAnchor.constraint(equalTo:surface.bottomAnchor,constant:-4),outer.leftAnchor.constraint(equalTo:surface.leftAnchor,constant:6),outer.rightAnchor.constraint(equalTo:surface.rightAnchor,constant:-6)])
        let header=UIStackView();header.axis = .horizontal;header.spacing=7
        let done=toolButton("checkmark",label:"Done"){[weak self] in self?.persist();self?.settingsOpen=false;self?.panel = .typing;self?.rebuild()}
        done.widthAnchor.constraint(equalToConstant:44).isActive=true
        let title=UILabel();title.text=landscape ? "Landscape" : (isWide ? "Inner display":"Cover display")
        title.font = .systemFont(ofSize:15,weight:.semibold);title.textColor=ink;title.textAlignment = .center
        let reset=toolButton("arrow.counterclockwise",label:"Reset this display"){[weak self] in self?.resetGeometry()};reset.widthAnchor.constraint(equalToConstant:36).isActive=true
        header.addArrangedSubview(done);header.addArrangedSubview(title);header.addArrangedSubview(reset)
        header.heightAnchor.constraint(equalToConstant:30).isActive=true;outer.addArrangedSubview(header)
        let tabs=UIStackView();tabs.axis = .horizontal;tabs.distribution = .fillEqually;tabs.spacing=3
        for (index,name) in ["Resize","Keys","Split","Themes","Typing"].enumerated() {
            let b=UIButton(type:.system);b.setTitle(name,for:.normal);b.setTitleColor(ink,for:.normal)
            b.titleLabel?.font = .systemFont(ofSize:12,weight:.semibold);b.titleLabel?.adjustsFontSizeToFitWidth=true
            b.layer.cornerRadius=7;b.backgroundColor=index==settingsTab ? hex(palette.accent).withAlphaComponent(0.36):hex(palette.special)
            b.accessibilityTraits=index==settingsTab ? [.button,.selected]:.button
            b.addAction(UIAction{[weak self] _ in self?.settingsTab=index;self?.rebuild()},for:.touchUpInside);tabs.addArrangedSubview(b)
        }
        tabs.heightAnchor.constraint(equalToConstant:30).isActive=true;outer.addArrangedSubview(tabs)
        if settingsTab==0 {
            let mode=UISegmentedControl(items:isWide ? ["Full","Split"]:["Full"])
            mode.selectedSegmentIndex=splitActive ? 1:0
            mode.addAction(UIAction{[weak self,weak mode] _ in guard let self=self,let mode=mode else{return};self.profile.mode=mode.selectedSegmentIndex==1 ? 2:1;self.queuePreview()},for:.valueChanged)
            mode.heightAnchor.constraint(equalToConstant:28).isActive=true;outer.addArrangedSubview(mode)
            let canvas=UIView();canvas.clipsToBounds=true;canvas.layer.cornerRadius=10;canvas.backgroundColor=hex(palette.special).withAlphaComponent(0.35)
            outer.addArrangedSubview(canvas);resizeCanvas=canvas
            let holder=UIView();holder.clipsToBounds=true;holder.layer.cornerRadius=8;holder.translatesAutoresizingMaskIntoConstraints=false
            canvas.addSubview(holder);previewHolder=holder
            NSLayoutConstraint.activate([holder.leftAnchor.constraint(equalTo:canvas.leftAnchor),holder.rightAnchor.constraint(equalTo:canvas.rightAnchor),holder.bottomAnchor.constraint(equalTo:canvas.bottomAnchor,constant:-2),holder.topAnchor.constraint(greaterThanOrEqualTo:canvas.topAnchor,constant:4)])
            previewHeight=holder.heightAnchor.constraint(equalToConstant:110);previewHeight?.priority = .defaultHigh;previewHeight?.isActive=true
            let readout=UILabel();readout.font = .systemFont(ofSize:10,weight:.medium);readout.textColor=ink;readout.textAlignment = .center;readout.adjustsFontSizeToFitWidth=true
            readout.text="Drag the grips or any key";readout.heightAnchor.constraint(equalToConstant:16).isActive=true;outer.addArrangedSubview(readout);resizeReadout=readout
            let drag=UIPanGestureRecognizer(target:self,action:#selector(dragResize(_:)));drag.maximumNumberOfTouches=1;canvas.addGestureRecognizer(drag)
            DispatchQueue.main.async{[weak self,weak canvas] in guard let self=self,let canvas=canvas,self.resizeCanvas===canvas else{return};self.surface.layoutIfNeeded();self.refreshPreview()}
            return
        }
        let content=scrollColumn(in:outer)
        func label(_ title:String)->UILabel { let l=UILabel();l.text=title;l.textColor=ink;l.font = .systemFont(ofSize:13,weight:.medium);l.numberOfLines=0;return l }
        func slider(_ name:String,_ range:ClosedRange<Float>,_ current:Double,_ changed:@escaping(Double)->Void){
            let row=UIStackView();row.axis = .vertical;row.spacing=1
            let caption=label(name+"   "+String(format:"%.1f",current));let slide=UISlider();slide.minimumValue=range.lowerBound;slide.maximumValue=range.upperBound;slide.value=Float(current);slide.accessibilityLabel=name;slide.minimumTrackTintColor=hex(palette.accent)
            slide.addAction(UIAction{[weak self,weak slide] _ in guard let slide=slide else{return};caption.text=name+"   "+String(format:"%.1f",slide.value);changed(Double(slide.value));self?.queuePreview()},for:.valueChanged)
            row.addArrangedSubview(caption);row.addArrangedSubview(slide);content.addArrangedSubview(row)
        }
        func segment(_ name:String,_ labels:[String],_ index:Int,_ changed:@escaping(Int)->Void){
            content.addArrangedSubview(label(name));let control=UISegmentedControl(items:labels);control.selectedSegmentIndex=index
            control.addAction(UIAction{[weak self,weak control] _ in if let control=control{changed(control.selectedSegmentIndex);self?.refreshPreview()}},for:.valueChanged);content.addArrangedSubview(control)
        }
        switch settingsTab {
        case 0: break
        case 1:
            slider("Key spacing (pt)",1...10,profile.gap){[weak self] in self?.profile.gap=$0}
            slider("Side margin (pt)",0...18,profile.horizontalInset){[weak self] in self?.profile.horizontalInset=$0}
            slider("Letter size (pt)",14...34,profile.font){[weak self] in self?.profile.font=$0}
            slider("Spacebar width (relative)",2...9,profile.space){[weak self] in self?.profile.space=$0}
            let key=actionButton("Choose key: "+selectedKey){}
            let adjustable=letterRows.flatMap{$0}+["page","globe","emoji","lang","marks","period","return","shift","delete"]
            key.menu=UIMenu(children:adjustable.map{ k in UIAction(title:k){[weak self] _ in self?.selectedKey=k;self?.rebuild()} });key.showsMenuAsPrimaryAction=true;content.addArrangedSubview(key)
            slider("Width of "+selectedKey,0.6...2,profile.keyWidths[selectedKey] ?? 1){[weak self] v in guard let self=self else{return};self.profile.keyWidths[self.selectedKey]=v}
            segment("Preview language",["English","العربية"],arabic ? 1:0){[weak self] v in self?.arabic=v==1;self?.primaryLanguage=v==1 ? "ar":"en-US";self?.selectedKey=v==1 ? "ا":"a";self?.persist();self?.rebuild()}
        case 2:
            if !isWide {
                content.addArrangedSubview(label("Unfold Mikey to adjust the two thumb banks on the wide display."))
            } else {
                segment("Wide layout",["Full width","Split"],profile.mode == 1 ? 0:1){[weak self] in self?.profile.mode=$0 == 0 ? 1:2}
                content.addArrangedSubview(label("Each side is independent. 100% fills its half; smaller values leave more space between your thumbs."))
                slider("Left bank width %",48...100,leftWidth){[weak self] in self?.leftWidth=$0}
                slider("Right bank width %",48...100,rightWidth){[weak self] in self?.rightWidth=$0}
                slider("Left spacebar width",1.0...9.0,leftSpace){[weak self] in self?.leftSpace=$0}
                slider("Right spacebar width",1.0...9.0,rightSpace){[weak self] in self?.rightSpace=$0}
                content.addArrangedSubview(actionButton("Reset split layout"){[weak self] in guard let self=self else{return};self.leftWidth=94;self.rightWidth=94;self.leftSpace=5;self.rightSpace=5;self.rebuild()})
            }
        case 3:
            segment("Key lighting",["Off","Static RGB","RGB wave"],rgb){[weak self] in self?.rgb=$0;self?.persist();self?.rebuild()}
            if rgb==2 {slider("Wave speed (slow to fast)",0.1...1,speed){[weak self] in self?.speed=$0;self?.queuePersist()}}
            content.addArrangedSubview(label("Animated RGB pauses when hidden, in Low Power Mode or with Reduce Motion."))
            content.addArrangedSubview(label("Choose a theme · "+themeNames[min(max(theme,0),themeNames.count-1)]))
            let swatches:[UInt32]=[0x646979,0xE9EDF5,0x252832,0x22222A,0x244872,0x457C71,0x316F8D,0xA76B8B,0xAD5237,0x9D8441,0x717788]
            for offset in stride(from:0,to:themeNames.count,by:2) {
                let row=UIStackView();row.axis = .horizontal;row.spacing=5;row.distribution = .fillEqually
                for i in offset..<min(offset+2,themeNames.count) {
                    let b=actionButton((i==theme ? "✓ ":"")+themeNames[i]){[weak self] in self?.theme=i;self?.persist();self?.rebuild()}
                    b.backgroundColor=hex(swatches[i]);b.setTitleColor(i==1 ? .black:.white,for:.normal)
                    b.titleLabel?.adjustsFontSizeToFitWidth=true;b.titleLabel?.minimumScaleFactor=0.65
                    b.layer.borderWidth=i==theme ? 2:0;b.layer.borderColor=hex(palette.accent).cgColor
                    b.accessibilityTraits=i==theme ? [.button,.selected]:.button
                    row.addArrangedSubview(b)
                }
                if row.arrangedSubviews.count==1{row.addArrangedSubview(UIView())}
                content.addArrangedSubview(row)
            }
            if theme==3 || theme==10 {
                slider("Artwork visibility",0.15...1,artOpacity){[weak self] in self?.artOpacity=$0}
                slider("Key opacity",0.2...1,keyOpacity){[weak self] in self?.keyOpacity=$0}
            }
            content.addArrangedSubview(actionButton("Import copied photo"){[weak self] in self?.importWallpaper()})
            content.addArrangedSubview(label("Copy an image from Photos first. Full Access is required to import it; it stays on your device."))
        default:
            segment("Swipe typing",["Off","On"],swipeEnabled ? 1:0){[weak self] in self?.swipeEnabled=$0==1}
            segment("Key pop-ups",["Off","On"],popupEnabled ? 1:0){[weak self] in self?.popupEnabled=$0==1}
            segment("Native iOS globe menu",["Safe","Native"],nativeMenuEnabled ? 1:0){[weak self] in self?.nativeMenuEnabled=$0==1}
            content.addArrangedSubview(label("Native menu is optional because iOS previously crashed on long-press. Both Mikey languages are registered in the system keyboard list."))
            segment("Automatic capital letters",["Off","On"],autoCaps ? 1:0){[weak self] in self?.autoCaps=$0==1}
            segment("Double space for period",["Off","On"],doubleSpacePeriod ? 1:0){[weak self] in self?.doubleSpacePeriod=$0==1}
            segment("Haptics",["Off","On"],haptic ? 1:0){[weak self] in self?.haptic=$0==1;self?.persist()}
            segment("Arabic numbers",["123","١٢٣"],arabicDigits ? 1:0){[weak self] in self?.arabicDigits=$0==1}
            segment("Word suggestions",["Off","On"],suggestionsEnabled ? 1:0){[weak self] in self?.suggestionsEnabled=$0==1;self?.persist()}
            content.addArrangedSubview(label("Tap the globe for the next enabled keyboard. Tap EN or عربي to switch language inside Mikey. Drag the spacebar to move the cursor; hold delete to erase repeatedly. Swipe letters to type words."))
        }
    }
}
