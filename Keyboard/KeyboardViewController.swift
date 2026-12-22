import UIKit
import UIKit.UIGestureRecognizerSubclass

// Immediate visual response without implicit UIButton tint animations.
private final class DuoKey: UIButton {
    var restingColor: UIColor = .clear
    var downColor: UIColor = .clear
    var touchSlop: CGFloat = 1.5
    override func point(inside point:CGPoint,with event:UIEvent?)->Bool {bounds.insetBy(dx:-touchSlop,dy:0).contains(point)}
    override var isHighlighted: Bool {
        didSet {
            UIView.performWithoutAnimation { backgroundColor = isHighlighted ? downColor : restingColor }
        }
    }
}
// Resolve horizontal gaps deterministically; vertical rows must never overlap.
private final class DuoKeyRow: UIStackView {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard isUserInteractionEnabled, !isHidden, alpha > 0.01, bounds.contains(point) else { return nil }
        let keys = arrangedSubviews.compactMap { $0 as? DuoKey }.filter { $0.isUserInteractionEnabled && $0.isEnabled }
        if let key = keys.first(where: { $0.frame.contains(point) }) { return key }
        let gap = min(3, spacing/2)
        return keys.filter { $0.frame.insetBy(dx:-gap,dy:0).contains(point) }
            .min { abs($0.center.x-point.x) < abs($1.center.x-point.x) }
    }
}
// Unlike a pan recognizer, a swipe only wins after substantial motion into
// another letter. Two-thumb tapping cancels recognition, not the key taps.
private final class DuoSwipeGesture: UIGestureRecognizer {
    var letterAt: ((CGPoint)->String?)?
    var start = CGPoint.zero
    var current = CGPoint.zero
    var startingLetter: String?
    private var tracked: UITouch?
    private var startTime: TimeInterval = 0
    private var travel: CGFloat = 0
    override func touchesBegan(_ touches:Set<UITouch>, with event:UIEvent) {
        guard tracked == nil, touches.count == 1, let touch=touches.first, let v=view else {
            state = state == .possible ? .failed : .cancelled; return
        }
        start=touch.location(in:v); current=start; startingLetter=letterAt?(start)
        guard startingLetter != nil else {state = .failed;return}
        tracked=touch;startTime=touch.timestamp;travel=0
    }
    override func touchesMoved(_ touches:Set<UITouch>, with event:UIEvent) {
        guard let touch=tracked,touches.contains(touch),let v=view else{return}
        let next=touch.location(in:v)
        travel += hypot(next.x-current.x,next.y-current.y);current=next
        if state == .possible {
            let distance=hypot(current.x-start.x,current.y-start.y)
            guard distance >= 23, travel >= 25, touch.timestamp-startTime >= 0.045,
                  let nextLetter=letterAt?(current),nextLetter != startingLetter else{return}
            state = .began
        } else if state == .began || state == .changed {state = .changed}
    }
    override func touchesEnded(_ touches:Set<UITouch>, with event:UIEvent) {
        guard let touch=tracked,touches.contains(touch) else{return}
        if let v=view {current=touch.location(in:v)}
        state = state == .began || state == .changed ? .ended : .failed
    }
    override func touchesCancelled(_ touches:Set<UITouch>, with event:UIEvent) {
        state = state == .possible ? .failed : .cancelled
    }
    override func reset() {
        tracked=nil;startingLetter=nil;travel=0;super.reset()
    }
}
private final class DuoEmojiFlowLayout: UICollectionViewFlowLayout {
    override func shouldInvalidateLayout(forBoundsChange newBounds:CGRect)->Bool {
        guard let old=collectionView?.bounds else{return true}
        return old.size != newBounds.size
    }
}
private final class DuoEmojiCell: UICollectionViewCell {
    let glyph = UILabel()
    override init(frame: CGRect) {
        super.init(frame:frame)
        glyph.translatesAutoresizingMaskIntoConstraints=false; glyph.textAlignment = .center
        glyph.font = .systemFont(ofSize:36); glyph.adjustsFontSizeToFitWidth=true;glyph.minimumScaleFactor=0.65
        contentView.addSubview(glyph)
        NSLayoutConstraint.activate([glyph.topAnchor.constraint(equalTo:contentView.topAnchor),glyph.bottomAnchor.constraint(equalTo:contentView.bottomAnchor),glyph.leftAnchor.constraint(equalTo:contentView.leftAnchor),glyph.rightAnchor.constraint(equalTo:contentView.rightAnchor)])
        isAccessibilityElement=true
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        let size=max(16,min(42,floor(min(bounds.width,bounds.height)*0.80)))
        if abs(glyph.font.pointSize-size)>0.5 {glyph.font = .systemFont(ofSize:size)}
    }
    required init?(coder:NSCoder){fatalError("init(coder:) has not been implemented")}
}
final class KeyboardViewController: UIInputViewController, UICollectionViewDataSource, UICollectionViewDelegateFlowLayout, UIGestureRecognizerDelegate {
    private struct Profile: Codable {
        var height: Double = 265
        var horizontalInset: Double = 6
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
    private var emojiPreviousPage:Page = .letters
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
    private var nativeMenuActive=false
    private var nativeMenuRecovery:DispatchWorkItem?
    private var registeredArabic:Bool {
        let ext=Bundle.main.infoDictionary?["NSExtension"] as? [String:Any]
        let attrs=ext?["NSExtensionAttributes"] as? [String:Any]
        return (attrs?["PrimaryLanguage"] as? String)?.hasPrefix("ar") == true
    }
    private var nativeMenuEnabled:Bool {get{!prefs.bool(forKey:"nativeGlobeTapOnlyV231")} set{prefs.set(!newValue,forKey:"nativeGlobeTapOnlyV231")}}
    private var swipeEnabled:Bool {get{prefs.object(forKey:"swipeTyping") as? Bool ?? true} set{prefs.set(newValue,forKey:"swipeTyping")}}
    private var popupEnabled:Bool {get{prefs.object(forKey:"keyPopups") as? Bool ?? true} set{prefs.set(newValue,forKey:"keyPopups")}}
    private var swipePan:DuoSwipeGesture?
    private var swipeKeys:[UIButton]=[]
    private var swipeLetters:[String]=[]
    private var swipePoints:[CGPoint]=[]
    private var swipeTrail:CAShapeLayer?
    private var lexiconCache:[String:[(String,[Character],Int)]]=[:]
    private var keyPopup:UILabel?
    private weak var popupKey:UIButton?
    private var popupRemoval:DispatchWorkItem?
    private enum EditorMode:Int {case height=0,width=1,keys=2,left=3,right=4}
    private var editorMode:EditorMode = .height
    private weak var resizeCanvas:UIView?
    private var resizeKeys:[UIButton]=[]
    private weak var editorSegments:UISegmentedControl?
    private weak var editorSlider:UISlider?
    private weak var editorReadout:UILabel?
    private weak var editorReset:UIButton?
    private var editorKeyLeft=true
    private var draggingKey=false
    private var resizeInitial:Double=1
    private var dragKeyWidth:CGFloat=44
    private var editorPage:Page = .letters
    private var switchingSystemKeyboard=false
    private var handoffRecovery:DispatchWorkItem?
    private var needsRebuildOnAppear=false
    private var alternativeView:UIView?
    private var alternativeButtons:[UIButton]=[]
    private var alternativeValues:[String]=[]
    private var alternativeSelection:Int?
    private var alternativeDefault:Int=0
    private var alternativeAnchor:CGRect = .zero
    private var alternativeStart:CGPoint = .zero
    private var alternativeKeyID:String?
    private var alternativeDragging=false
    private var swipeSuspendedForAlternatives=false
    private var letterButtons:[UIButton]=[]
    private var shiftButtons:[UIButton]=[]
    private let feedback = UIImpactFeedbackGenerator(style:.light)
    private var lastSuggestionWord:String?
    private var lastSpaceTime:TimeInterval = 0
    private var spaceDragX:CGFloat=0
    private var spaceDragY:CGFloat=0
    private var trackpadRTL=false
    private var trackpadMoved=false
    private var typingEngine:MikeyTypingEngine?
    private var loadingTypingEngine=false
    private var suggestionSnapshot:(document:UUID,before:String,after:String,token:String,email:Bool)?
    private var savedEmails:[String] {get{prefs.stringArray(forKey:"savedEmailsV238") ?? []}set{prefs.set(newValue,forKey:"savedEmailsV238")}}
    private var trackpadActive=false
    private var trackpadOverlay:UIView?
    private var shiftDragActive=false
    private var shiftDragPrevious=false
    private var shiftDragTarget:UIButton?
    private var shortcuts:[String:String]=[:]
    private var suggestedCorrection:(word:String,replacement:String)?
    private var correctionUndo:(original:String,replacement:String,prefix:String,document:UUID)?
    private var lastInputType:UIKeyboardType?
    private var autoCorrect:Bool {get{prefs.object(forKey:"autoCorrectV234") as? Bool ?? true} set{prefs.set(newValue,forKey:"autoCorrectV234")}}
    private var textReplacement:Bool {get{prefs.object(forKey:"textReplacementV234") as? Bool ?? true} set{prefs.set(newValue,forKey:"textReplacementV234")}}
    private var smartPunctuation:Bool {get{prefs.object(forKey:"smartPunctuationV234") as? Bool ?? true} set{prefs.set(newValue,forKey:"smartPunctuationV234")}}
    private var oneHand:Int {get{min(2,max(0,Int(bounded(splitValue("oneHand",fallback:0),0,2,0))))} set{setSplitValue("oneHand",Double(newValue))}}
    private var inputType:UIKeyboardType {textDocumentProxy.keyboardType ?? .default}
    private var emailField:Bool {
        inputType == .emailAddress || textDocumentProxy.textContentType == .emailAddress || textDocumentProxy.textContentType == .username
    }
    private var plainTextField:Bool {
        let content=textDocumentProxy.textContentType
        let protectedTypes:[UITextContentType]=[.password,.newPassword,.oneTimeCode,.name,.givenName,.familyName,.URL,.telephoneNumber]
        if emailField || protectedTypes.contains(where:{$0 == content}) {return false}
        switch inputType {
        case .asciiCapable,.emailAddress,.URL,.webSearch,.numberPad,.decimalPad,.phonePad,.asciiCapableNumberPad: return false
        default:return true
        }
    }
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
    private var suggestionDue:TimeInterval=0
    private var previewHolder: UIView?
    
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
    private let themeNames = ["System adaptive", "Frost", "Graphite", "Kaneki • Rooftop", "Night Circuit", "Aurora", "Ocean", "Sakura", "Ember", "Gold","My photo"]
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
        default:
            // Neutral, high-contrast standard colors. No colored tint or artwork.
            // Host keyboard blur/materials are not exposed to custom extensions.
            return darkMode ? Palette(bg:0x303034,keys:0x636366,special:0x535357,text:0xFFFFFF,accent:0x94949A) : Palette(bg:0xD8D8DC,keys:0xFAFAFC,special:0xB9B9BF,text:0x111113,accent:0x77777D)
        }
    }
    private var prefs = UserDefaults.standard
    private var compact = Profile()
    private var wide = Profile(height: 285, mode: 1)
    private var landscape = false
    private var landscapeProfile = Profile(height: 225, font: 20, mode: 1)
    private var isWide = false
    private var rgb = 0
    private var speed: Double = 0.35
    private var haptic = false
    private var dark = 0 // system, light, dark
    private var hostPrefersDark=false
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
    private var darkMode: Bool {
        dark == 2 || (dark == 0 && (hostPrefersDark || traitCollection.userInterfaceStyle == .dark))
    }
    private var keyFill: UIColor { hex(palette.keys) }
    private var ink: UIColor { hex(palette.text) }

    override func viewDidLoad() {
        super.viewDidLoad()
        if let data = prefs.data(forKey: "compact"), let value = try? JSONDecoder().decode(Profile.self, from: data) { compact = validated(value) }
        if let data = prefs.data(forKey: "wide"), let value = try? JSONDecoder().decode(Profile.self, from: data) { wide = validated(value) }
        if let data = prefs.data(forKey: "landscape"), let value = try? JSONDecoder().decode(Profile.self, from: data) { landscapeProfile = validated(value) }
        // Repair reduced geometry once, retaining themes, language, clips and letter-size overrides.
        if !prefs.bool(forKey: "v225GeometryMigration") && (prefs.data(forKey:"compact") != nil || prefs.data(forKey:"wide") != nil || prefs.data(forKey:"landscape") != nil) {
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
        prefs.set(true,forKey:"v225GeometryMigration")
        theme = min(10,max(0,prefs.integer(forKey: "themeV2")))
        suggestionsEnabled = prefs.object(forKey: "suggestionsEnabled") as? Bool ?? true
        if let data = prefs.data(forKey: "savedClipsV2"), let saved = try? JSONDecoder().decode([Clip].self, from: data) { clips = saved }
        rgb = min(2,max(0,prefs.integer(forKey: "rgb")))
        speed = bounded(prefs.object(forKey: "speed") as? Double ?? 0.35,0.1,1,0.35)
        haptic = prefs.bool(forKey: "haptic")
        dark = max(0,min(2,prefs.integer(forKey: "dark")))
        hostPrefersDark=textDocumentProxy.keyboardAppearance == .dark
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
        let swipe=DuoSwipeGesture(target:self,action:#selector(trackSwipe(_:)))
        swipe.cancelsTouchesInView=true;swipe.delaysTouchesBegan=false;swipe.delaysTouchesEnded=false;swipe.delegate=self
        swipe.letterAt={[weak self] pt in self?.swipeLetter(at:pt)}
        surface.addGestureRecognizer(swipe);swipePan=swipe
        // The explicit split/full button avoids a two-thumb typing motion
        // being mistaken for a layout-changing pinch.
        additionalSafeAreaInsets = .zero
        view.clipsToBounds=true
        preloadSwipeLexicon()
        NSLayoutConstraint.activate([surface.topAnchor.constraint(equalTo:view.topAnchor),surface.bottomAnchor.constraint(equalTo:view.bottomAnchor),surface.leftAnchor.constraint(equalTo:view.leftAnchor),surface.rightAnchor.constraint(equalTo:view.rightAnchor)])
        let initial=displayLayout(for:view.bounds.width);isWide=initial.wide;landscape=initial.landscape
        heightConstraint = view.heightAnchor.constraint(equalToConstant: CGFloat(profile.height))
        heightConstraint?.priority = UILayoutPriority(999)
        heightConstraint?.isActive = true
        rebuild()
    }
    private func displayLayout(for width:CGFloat)->(wide:Bool,landscape:Bool) {
        // The remote keyboard may be narrower than the physical display.
        // Use scene geometry where available, but do not force a wide layout
        // into a narrow floating/cover keyboard.
        let screen=view.window?.windowScene?.coordinateSpace.bounds.size
        let aspect=screen.map{ max($0.width,$0.height)/max(1,min($0.width,$0.height)) } ?? 2
        let screenWide=screen.map{$0.width >= 500 && aspect <= 1.65} ?? false
        let wide=width >= 500 || (width >= 435 && screenWide)
        let horizontal=screen.map{$0.width > $0.height && aspect > 1.65} ?? (width >= 800)
        return (wide,horizontal)
    }
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let width = view.bounds.width
        guard width > 0 else{return}
        let layout=displayLayout(for:width)
        let nextLandscape=layout.landscape
        let next=layout.wide
        let changed = next != isWide || nextLandscape != landscape
        if changed {isWide=next;landscape=nextLandscape;lastWidth=width;updateHeight();queueLayoutRefresh()}
        else if abs(width-lastWidth)>8 {lastWidth=width;if settingsOpen && !draggingKey {queuePreview()}}
    }
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        keyboardVisible=true
        let previousDark=darkMode
        hostPrefersDark=textDocumentProxy.keyboardAppearance == .dark
        if theme==0 && previousDark != darkMode {needsRebuildOnAppear=true}
        preloadSwipeLexicon()
        requestSupplementaryLexicon { [weak self] lexicon in
            DispatchQueue.main.async { [weak self] in
                guard let self=self else{return}
                var entries:[String:String]=[:]
                for e in lexicon.entries where !e.userInput.isEmpty && (e.userInput != e.documentText || MikeyTypingEngine.isEmail(e.documentText)) && e.userInput.count<=254 && e.documentText.count<=512 {
                    entries[e.userInput]=e.documentText
                }
                self.shortcuts=entries;self.lastSuggestionWord=nil;self.scheduleSuggestions()
            }
        }
        if lastInputType != inputType && panel == .typing && !settingsOpen {
            lastInputType=inputType;page=defaultPage(for:inputType);needsRebuildOnAppear=true
        }
        if arabic != registeredArabic {arabic=registeredArabic;page = .letters;panel = .typing;needsRebuildOnAppear=true}
        switchingSystemKeyboard=false;handoffRecovery?.cancel();handoffRecovery=nil
        if needsRebuildOnAppear {needsRebuildOnAppear=false;primaryLanguage=arabic ? "ar":"en-US";rebuild()}
        startRGB();updateAutomaticCase();scheduleSuggestions();if haptic {feedback.prepare()}
    }
    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        keyboardVisible=false
        endTrackpad();endShiftDrag(commit:false);correctionUndo=nil
        nativeMenuActive=false;nativeMenuRecovery?.cancel();nativeMenuRecovery=nil;closeKeyPopup();clearSwipe()
        handoffRecovery?.cancel();handoffRecovery=nil
        switchingSystemKeyboard=false
        if layoutRefresh != nil {needsRebuildOnAppear=true}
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
        checker=nil;lexiconCache.removeAll();typingEngine=nil;closeKeyPopup();clearSwipe()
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
        let desired:CGFloat
        if settingsOpen && settingsTab==0 {
            // Show the real key rows at their normal height, plus the editor tools.
            desired=CGFloat(profile.height)+CGFloat(landscape ? 53:49)
        } else if settingsOpen {desired=landscape ? 245:(isWide ? 315:275)}
        else {desired=CGFloat(profile.height)}
        guard let heightConstraint=heightConstraint,abs(heightConstraint.constant-desired)>0.5 else{return}
        heightConstraint.constant=desired
        view.setNeedsLayout()
        inputView?.invalidateIntrinsicContentSize()
    }
    private var splitActive:Bool {isWide && (profile.mode == 0 || profile.mode == 2)}
    private var handLayout:Int {splitActive ? 0:oneHand}
    private func defaultPage(for type:UIKeyboardType)->Page {
        switch type {
        case .numberPad,.decimalPad,.phonePad,.asciiCapableNumberPad,.numbersAndPunctuation:return .numbers
        default:return .letters
        }
    }
    private var toolbarHeight:CGFloat {landscape ? 30 : 34}
    private func pinRoot(_ root:UIStackView,to holder:UIView) {
        let hand=handLayout
        let width=hand==0 ? widthPercent/100:min(0.78,widthPercent/100)
        let anchor:NSLayoutConstraint
        switch hand {
        case 1:anchor=root.leftAnchor.constraint(equalTo:holder.leftAnchor,constant:CGFloat(profile.horizontalInset))
        case 2:anchor=root.rightAnchor.constraint(equalTo:holder.rightAnchor,constant:-CGFloat(profile.horizontalInset))
        default:anchor=root.centerXAnchor.constraint(equalTo:holder.centerXAnchor)
        }
        NSLayoutConstraint.activate([
            root.topAnchor.constraint(equalTo:holder.topAnchor),root.bottomAnchor.constraint(equalTo:holder.bottomAnchor),
            anchor,root.widthAnchor.constraint(equalTo:holder.widthAnchor,multiplier:CGFloat(width),constant:-CGFloat(profile.horizontalInset*2))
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
    private var rows: [[String]] {rows(for:page)}
    private func rows(for target:Page)->[[String]] {
        let nums = arabic && arabicDigits ? Array("١٢٣٤٥٦٧٨٩٠").map(String.init) : Array("1234567890").map(String.init)
        switch target {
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
        endTrackpad();endShiftDrag(commit:false);cancelInputWork()
        stopRGB();closeAlternates();closeKeyPopup();clearSwipe();swipeKeys.removeAll();resizeKeys.removeAll();resizeCanvas=nil;draggingKey=false;previewUpdate?.cancel(); previewUpdate=nil
        if let grid=emojiGrid {grid.delegate=nil;grid.dataSource=nil;emojiGrid=nil}
        emojiTabs.removeAll()
        surface.subviews.forEach { $0.removeFromSuperview() }
        releaseEmojiCachesIfIdle()
        if theme != 3 {kanekiCached=nil};if theme != 10 {customWall=nil}
        rgbKeys.removeAll(); suggestions.removeAll(); letterButtons.removeAll(); shiftButtons.removeAll(); lastSuggestionWord=nil;suggestionSnapshot=nil; previewHolder = nil;editorSegments=nil;editorSlider=nil;editorReadout=nil;editorReset=nil
        surface.backgroundColor = hex(palette.bg);view.backgroundColor=surface.backgroundColor
        updateHeight()
        if settingsOpen {if settingsTab==0 {makeResizeEditor()} else {makeSettings()};return}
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
        if !preview && handLayout != 0 {
            let expand=toolButton(handLayout==1 ? "chevron.right":"chevron.left",label:"Restore full width"){[weak self] in
                self?.oneHand=0;self?.rebuild()
            }
            expand.translatesAutoresizingMaskIntoConstraints=false;holder.addSubview(expand)
            NSLayoutConstraint.activate([expand.centerYAnchor.constraint(equalTo:holder.centerYAnchor),expand.widthAnchor.constraint(equalToConstant:34),expand.heightAnchor.constraint(equalToConstant:52),
                handLayout==1 ? expand.rightAnchor.constraint(equalTo:holder.rightAnchor,constant:-5):expand.leftAnchor.constraint(equalTo:holder.leftAnchor,constant:5)])
        }
        if !preview {
        let toolbar = UIStackView(); toolbar.axis = .horizontal; toolbar.spacing = 5; toolbar.alignment = .fill
        toolbar.heightAnchor.constraint(equalToConstant: preview ? 23 : toolbarHeight).isActive = true
        let toolbarItems=[("clipboard","clipboard","Clips"),("settings","gearshape","Settings")]
        
        for (id, symbol, title) in toolbarItems {
            let b = toolButton(symbol, label:title) { [weak self] in self?.press(id) }
            b.widthAnchor.constraint(equalToConstant: preview ? 25 : (isWide ? (id == "settings" ? 80 : 66) : 34)).isActive = true
            if !preview && isWide {
                var config=UIButton.Configuration.plain();config.image=UIImage(systemName:symbol)
                config.title=title;config.titleLineBreakMode = .byTruncatingTail;config.imagePadding=3;config.imagePlacement = .leading;config.baseForegroundColor=ink;config.preferredSymbolConfigurationForImage=UIImage.SymbolConfiguration(pointSize:15)
                config.contentInsets=NSDirectionalEdgeInsets(top:0,leading:2,bottom:0,trailing:2)
                config.titleTextAttributesTransformer=UIConfigurationTextAttributesTransformer{incoming in var result=incoming;result.font = .systemFont(ofSize:10,weight:.medium);return result}
                b.configuration=config
            }
            b.isUserInteractionEnabled = !preview; toolbar.addArrangedSubview(b)
        }
        let suggestionStack=UIStackView(); suggestionStack.axis = .horizontal; suggestionStack.distribution = .fillEqually; suggestionStack.spacing=2
        let samples = arabic ? ["مرحبا","كيف","شكراً"] : ["the","you","and"]
        for sample in samples {
            let b = UIButton(type:.system); b.setTitle(preview && suggestionsEnabled ? sample:"",for:.normal); b.setTitleColor(ink,for:.normal)
            b.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
            b.titleLabel?.font = .systemFont(ofSize:preview ? 12 : 15,weight:.medium)
            b.titleLabel?.adjustsFontSizeToFitWidth=true;b.titleLabel?.numberOfLines=1;b.titleLabel?.lineBreakMode = .byTruncatingTail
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
        }
        if splitActive {
            root.addArrangedSubview(makeSplitKeyboard(preview:preview))
            return
        }
        let keyboard = UIStackView(); keyboard.axis = .vertical; keyboard.spacing = CGFloat(p.gap); keyboard.distribution = .fillEqually
        root.addArrangedSubview(keyboard)
        let keyPage=preview ? editorPage:page
        let activeRows = rows(for:keyPage)
        for (index, letters) in activeRows.enumerated() {
            var keys = letters.map { ($0, $0, p.keyWidths[$0] ?? 1) }
            if index == 2 {
                if !arabic || keyPage != .letters { keys.insert(("shift", keyPage == .letters ? "⇧" : (keyPage == .numbers ? "#+=" : "123"), 1.35*(p.keyWidths["shift"] ?? 1)), at: 0) }
                if arabic && keyPage == .letters {keys.append(("spacer","",0.55))}
                keys.append(("delete","⌫",1.35*(p.keyWidths["delete"] ?? 1)))
            }
            let stagger = !arabic && keyPage == .letters && index == 1
            keyboard.addArrangedSubview(makeRow(keys, split: false, stagger: stagger, preview: preview))
        }
        keyboard.addArrangedSubview(makeRow(fullBottom(preview:preview),split:false,preview:preview))
    }
    private typealias KeyEntry = (String,String,Double)
    private func pageEntry(preview:Bool) -> KeyEntry {
        ("page",(preview ? editorPage == .letters : page == .letters || panel == .emoji) ? (arabic && arabicDigits ? "١٢٣":"123"):(arabic ? "أبج":"ABC"),1.15)
    }
    private func emojiEntry(preview:Bool) -> KeyEntry {
        ("emoji",!preview && panel == .emoji ? (arabic ? "أبج":"ABC"):"",1.15)
    }
    private func bottomSideKeys(preview:Bool) -> ([KeyEntry],[KeyEntry]) {
        let left:[KeyEntry]=[pageEntry(preview:preview),("globe","",0.95),emojiEntry(preview:preview)]
        let punctuation:KeyEntry=arabic ? ("marks","◌ً",0.9):("period",".",0.9)
        let second:KeyEntry
        if !preview && page == .letters && inputType == .emailAddress {second=("@","@",1.1)}
        else if !preview && page == .letters && inputType == .URL {second=("/","/",1.1)}
        else {second=("comma",arabic ? "،":",",1.1)}
        let right:[KeyEntry]=[punctuation,second,("return","",1.45)]
        func weighted(_ list:[KeyEntry])->[KeyEntry] {
            list.map{entry in (entry.0,entry.1,(profile.keyWidths[entry.0] ?? ((entry.0=="@" || entry.0=="/") ? profile.keyWidths["comma"] : nil) ?? 1)*entry.2)}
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
        let keyPage=preview ? editorPage:page
        let active=rows(for:keyPage)
        for (index,letters) in active.enumerated(){
            let pivot = !arabic && keyPage == .letters && index==2 ? 4 : (letters.count+1)/2
            var l=letters.prefix(pivot).map{($0,$0,p.keyWidths[$0] ?? 1)}
            var r=letters.dropFirst(pivot).map{($0,$0,p.keyWidths[$0] ?? 1)}
            if index==2 {
                if !arabic || keyPage != .letters {
                    l.insert(("shift",keyPage == .letters ? "⇧":(keyPage == .numbers ? "#+=":"123"),1.2*(p.keyWidths["shift"] ?? 1)),at:0)
                }
                r.append(("delete","⌫",1.2*(p.keyWidths["delete"] ?? 1)))
            }
            // Every row fills its own bank flush to both edges. Shorter
            // rows use the available space instead of indenting H/B or G/V.
            left.addArrangedSubview(makeRow(l,split:false,preview:preview))
            right.addArrangedSubview(makeRow(r,split:false,preview:preview))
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
        let btn = DuoKey(type: .custom); btn.accessibilityIdentifier = id; btn.touchSlop=min(3,CGFloat(profile.gap)/2)
        let symbols = ["globe":"globe","emoji":"face.smiling","delete":"delete.left","return":"return","shift": (shifted || caps ? "shift.fill" : "shift")]
        let special = ["page","globe","emoji","comma","return","shift","delete","marks","period"].contains(id)
        let iconAllowed = (id != "shift" || (preview ? editorPage == .letters : page == .letters)) && !(id == "emoji" && !preview && panel == .emoji)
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
            btn.setImage(UIImage(systemName:name,withConfiguration:UIImage.SymbolConfiguration(pointSize:19,weight:.regular)),for:.normal)
            btn.tintColor=ink
        } else {
            let displayed = (!arabic && (page == .letters || preview) && (shifted || caps) && id.count == 1) ? label.uppercased() : label
            btn.setTitle(alternateDisplay(displayed), for: .normal)
        }
        btn.accessibilityLabel = id == "emoji" && !preview && panel == .emoji ? "Back to "+(arabic ? "Arabic":"English") : ["globe":"Next enabled keyboard","emoji":"Emoji keyboard","marks":"Arabic diacritics","period":"Period","delete":"Delete","return":"Return","shift":"Shift or symbols","space":"Space","comma":"Comma","page":"Numbers or letters"][id] ?? label
        if !preview && alternateOptions(for:id) != nil {btn.accessibilityHint=id=="marks" ? "Tap for all Arabic marks, or hold and slide.":"Hold and slide for alternative characters."}
        if id == "globe" {
            btn.accessibilityValue=arabic ? "العربية":"English"
            btn.accessibilityHint=nativeMenuEnabled ? "Tap for the next keyboard; hold for iOS keyboard choices.":"Tap for the next keyboard."
        }
        btn.setTitleColor(ink, for: .normal)
        let size = CGFloat(profile.font)
        btn.titleLabel?.font = .systemFont(ofSize: size * (special || id == "space" ? 0.72 : 1), weight: .regular)
        btn.titleLabel?.adjustsFontSizeToFitWidth = true; btn.titleLabel?.minimumScaleFactor = 0.5
        btn.setContentCompressionResistancePriority(.defaultLow, for: .horizontal); btn.setContentHuggingPriority(.defaultLow, for: .horizontal)
        btn.restingColor = (special ? hex(palette.special) : keyFill).withAlphaComponent(artwork == nil ? 1 : CGFloat(keyOpacity))
        btn.downColor = hex(palette.accent).withAlphaComponent(0.78)
        btn.backgroundColor=btn.restingColor
        btn.layer.cornerRadius = 9; btn.layer.borderWidth = theme >= 4 && theme < 10 ? 0.7 : 0
        btn.layer.borderColor = hex(palette.accent).withAlphaComponent(0.5).cgColor
        btn.layer.shadowOpacity=0
        btn.isUserInteractionEnabled = !preview
        if !preview {
            if id == "globe" && nativeMenuEnabled {
                // Only the native iOS picker; keep its anchor alive throughout the gesture.
                btn.addTarget(self,action:#selector(nativeGlobe(_:event:)),for:.allTouchEvents)
            } else {
                btn.addAction(UIAction { [weak self] _ in self?.press(id) }, for: .touchUpInside)
            }
            if page == .letters && !arabic && id.count == 1 && id.first?.isLetter == true {letterButtons.append(btn)}
            if page == .letters && id == "shift" {shiftButtons.append(btn)}
        }
        if !preview && id == "delete" {
            let hold = UILongPressGestureRecognizer(target: self, action: #selector(holdDelete(_:)))
            hold.minimumPressDuration = 0.4; btn.addGestureRecognizer(hold)
        }
        if !preview && id == "shift" && !arabic && page == .letters {
            let drag=UIPanGestureRecognizer(target:self,action:#selector(dragShift(_:)));drag.maximumNumberOfTouches=1;btn.addGestureRecognizer(drag)
        }
        if !preview && id == "space" {
            let hold = UILongPressGestureRecognizer(target:self,action:#selector(spacePan(_:)));hold.minimumPressDuration=0.28;hold.allowableMovement=10;btn.addGestureRecognizer(hold)
        }
        if !preview, panel == .typing, alternateOptions(for:id) != nil {
            let hold=UILongPressGestureRecognizer(target:self,action:#selector(holdAlternative(_:)))
            hold.minimumPressDuration=0.36;hold.allowableMovement=13;hold.cancelsTouchesInView=true
            btn.addGestureRecognizer(hold)
        }
        if preview {
            resizeKeys.append(btn)
        } else if page == .letters && panel == .typing && id.count==1 && id.first?.isLetter==true {
            swipeKeys.append(btn)
            btn.addAction(UIAction{[weak self,weak btn] _ in if let btn=btn{self?.showKeyPopup(btn)}},for:.touchDown)
            btn.addAction(UIAction{[weak self,weak btn] _ in if let btn=btn{self?.fadeKeyPopup(for:btn)}},for:[.touchUpInside,.touchUpOutside,.touchCancel])
        }
        rgbKeys.append(btn); return btn
    }
    // Character alternatives are stored in physical left-to-right order.
    // The original letter remains available and is the initial selection.
    // Diacritics are raw combining scalars, not dotted-circle strings.
    private static let arabicDiacritics=["\u{0653}","\u{0670}","ـ","\u{0652}","\u{0650}","\u{064F}","\u{0651}","\u{064B}","\u{064E}","\u{064D}","\u{064C}"]
    // Audited all 31 main Arabic keys on iOS 27.2; preserve physical
    // selection order across unified and split layouts. The heh extension
    // and lam-alif are normal Unicode sequences rather than presentation forms.
    private static let arabicLetters:[String:[String]]=[
        "ف":["ف","ڤ"], "ه":["هـ","ه"], "ج":["چ","ج"],
        "ي":["ي","ئ"], "ب":["ب","پ"], "ل":["لا","ل"],
        "ا":["آ","إ","أ","ا"], "ك":["گ","ك"],
        "ء":["ء","أ","إ","ئ","ؤ"], "ز":["ز","ژ"], "و":["ؤ","و"],
        "ى":["ئ","ى"]
    ]
    private func alternateDisplay(_ value:String)->String {
        guard let scalar=value.unicodeScalars.first,value.unicodeScalars.count==1,
              (0x064B...0x065F).contains(scalar.value) || scalar.value==0x0670 else{return value}
        return "◌"+value
    }
    private func alternateOptions(for id:String)->(values:[String],base:String)? {
        if arabic {
            if id=="marks" {return (Self.arabicDiacritics,"\u{064B}")}
            if let values=Self.arabicLetters[id], page == .letters {return (values,id)}
            if id=="comma" || id=="،" {return (["؟","؛","!",":","،"],"،")}
            if id=="period" {return (["…","٫","."],".")}
            if id=="؟" {return (["!","?","؟"],"؟")}
            if id=="؛" {return ([";",":","؛"],"؛")}
            let eastern=Array("٠١٢٣٤٥٦٧٨٩").map(String.init),western=Array("0123456789").map(String.init)
            if let i=eastern.firstIndex(of:id) {return ([western[i],id],id)}
            if let i=western.firstIndex(of:id) {return ([eastern[i],id],id)}
            return nil
        }
        let map:[String:[String]]=[
            "period":[".","…","·","。"],"comma":[",",";","?",":"],
            "a":["a","á","à","â","ä","æ","ã","å"],"e":["e","é","è","ê","ë","ē","ė","ę"],
            "i":["i","í","ì","î","ï","ī"],"o":["o","ó","ò","ô","ö","œ","õ","ø"],
            "u":["u","ú","ù","û","ü","ū"],"n":["n","ñ","ń"],"c":["c","ç","ć"]]
        guard let values=map[id],page == .letters else{return nil}
        let base=id=="period" ? ".":id=="comma" ? ",":id
        return (values,base)
    }
    // Use UIKit’s own input-mode selector, not a second in-keyboard menu.
    @objc private func nativeGlobe(_ sender:UIButton,event:UIEvent) {
        guard keyboardVisible,!trackpadActive,!switchingSystemKeyboard else{return}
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
        keyPopup?.layer.removeAllAnimations();keyPopup?.removeFromSuperview()
        popupKey=nil
    }
    private func showKeyPopup(_ key:UIButton) {
        guard popupEnabled,keyboardVisible,!trackpadActive,!settingsOpen,!nativeMenuActive,swipeTrail==nil,
              let title=key.currentTitle,!title.isEmpty else{return}
        popupRemoval?.cancel();popupRemoval=nil
        let frame=key.convert(key.bounds,to:surface)
        guard frame.width>5,frame.height>5,surface.bounds.width>30 else{return}
        let w=min(surface.bounds.width-4,max(42,frame.width*1.45))
        let h=min(surface.bounds.height-4,max(43,frame.height*1.4))
        let x=max(2,min(frame.midX-w/2,surface.bounds.width-w-2))
        let y=max(2,frame.minY-h+5)
        let bubble=keyPopup ?? UILabel()
        bubble.layer.removeAllAnimations()
        bubble.transform = .identity
        bubble.frame=CGRect(x:x,y:y,width:w,height:h)
        bubble.alpha=1
        bubble.text=title;bubble.textAlignment = .center;bubble.font = .systemFont(ofSize:min(42,max(27,CGFloat(profile.font)*1.55)),weight:.medium)
        bubble.adjustsFontSizeToFitWidth=true;bubble.textColor=ink
        bubble.backgroundColor=hex(palette.special);bubble.layer.cornerRadius=12
        bubble.layer.borderWidth=1;bubble.layer.borderColor=hex(palette.accent).withAlphaComponent(0.6).cgColor
        bubble.clipsToBounds=true;bubble.isUserInteractionEnabled=false
        if bubble.superview !== surface {surface.addSubview(bubble)}
        surface.bringSubviewToFront(bubble);keyPopup=bubble;popupKey=key
    }
    private func fadeKeyPopup(for key:UIButton) {
        guard popupKey === key,let bubble=keyPopup else{return}
        popupRemoval?.cancel()
        bubble.alpha=0
        popupKey=nil
    }
    func gestureRecognizer(_ gestureRecognizer:UIGestureRecognizer,shouldReceive touch:UITouch)->Bool {
        if gestureRecognizer === swipePan {
            guard swipeEnabled,plainTextField,keyboardVisible,alternativeView==nil,!trackpadActive,!shiftDragActive,!settingsOpen,panel == .typing,page == .letters,!switchingSystemKeyboard,!nativeMenuActive else{return false}
            guard let key=touch.view as? DuoKey,swipeKeys.contains(where:{$0===key}) else{return false}
            return true
        }
        return true
    }
    private func swipeLetter(at point:CGPoint)->String? {
        swipeKeys.first{ $0.convert($0.bounds,to:surface).contains(point) }?.accessibilityIdentifier
    }
    private func clearSwipe() {
        swipeTrail?.removeFromSuperlayer();swipeTrail=nil
        swipeLetters.removeAll(keepingCapacity:true);swipePoints.removeAll(keepingCapacity:true)
    }
    private func sampleSwipe(_ point:CGPoint) {
        if swipePoints.last.map({hypot($0.x-point.x,$0.y-point.y)>3}) ?? true {swipePoints.append(point)}
        if swipePoints.count>180 {swipePoints.remove(at:1)}
        if let id=swipeLetter(at:point),swipeLetters.last != id,swipeLetters.count<36 {swipeLetters.append(id)}
        let path=UIBezierPath()
        if let first=swipePoints.first {path.move(to:first);for pt in swipePoints.dropFirst(){path.addLine(to:pt)}}
        CATransaction.begin();CATransaction.setDisableActions(true);swipeTrail?.path=path.cgPath;CATransaction.commit()
    }
    @objc private func trackSwipe(_ g:DuoSwipeGesture) {
        guard keyboardVisible,alternativeView==nil,!trackpadActive,!shiftDragActive,!settingsOpen,!switchingSystemKeyboard else{clearSwipe();return}
        switch g.state {
        case .began:
            closeKeyPopup();closeAlternates();cancelInputWork();clearSwipe()
            if let first=g.startingLetter {swipeLetters=[first];swipePoints=[g.start]}
            let trail=CAShapeLayer();trail.strokeColor=hex(palette.accent).withAlphaComponent(0.8).cgColor
            trail.fillColor=UIColor.clear.cgColor;trail.lineWidth=4;trail.lineCap = .round;trail.lineJoin = .round
            surface.layer.addSublayer(trail);swipeTrail=trail;sampleSwipe(g.current)
        case .changed:sampleSwipe(g.current)
        case .ended:
            sampleSwipe(g.current);let letters=swipeLetters;clearSwipe()
            if letters.count>=2 {
                let result=decodeSwipe(letters)
                if !result.isEmpty {
                    let word=(!arabic && (shifted || caps)) ? (caps ? result.uppercased():result.prefix(1).uppercased()+String(result.dropFirst())):result
                    textDocumentProxy.insertText(word+" ");shifted=false;manuallyShifted=false;updateCase()
                } else if let first=letters.first {press(first)}
            } else if let letter=letters.first {press(letter)}
            scheduleSuggestions()
        case .cancelled,.failed:clearSwipe();scheduleSuggestions()
        default:break
        }
    }
    private static func normalizedSwipe(_ word:String)->[Character] {
        let replacements:[Character:Character]=["أ":"ا","إ":"ا","آ":"ا","ٱ":"ا","ؤ":"و","ئ":"ي"]
        var result:[Character]=[]
        for character in word.lowercased() where character.isLetter {
            let c=replacements[character] ?? character
            if result.last != c {result.append(c)}
        }
        return result
    }
    private func preloadSwipeLexicon() {
        guard !loadingTypingEngine,typingEngine==nil else{return};loadingTypingEngine=true
        let language=arabic ? "ar":"en"
        DispatchQueue.global(qos:.utility).async{[weak self] in
            let entries=Self.loadSwipeLexicon(language:language,includeFile:true)
            let engine=MikeyTypingEngine(words:entries.map{$0.0},arabic:language=="ar")
            DispatchQueue.main.async{[weak self] in
                guard let self=self else{return}
                self.lexiconCache[language]=entries
                self.typingEngine=engine;self.loadingTypingEngine=false;self.lastSuggestionWord=nil;self.scheduleSuggestions()
            }
        }
    }
    private static func loadSwipeLexicon(language:String,includeFile:Bool)->[(String,[Character],Int)] {
        let fallback=language=="ar" ? "مرحبا السلام عليكم شلونك شخبارك تمام شكرا هلا البحرين اليوم بكره بكرة حبيبي انا انت ابي اريد كيف وين ليش مو احب ممكن صباح الخير مساء النور" : "hello hey hi how are you what where when why thanks thank please good morning night today tomorrow time never always love want need have about this that there their they from with just like really thing people keyboard language world iphone fold typing quick brown fox jumps over lazy dog"
        var words=fallback.split(separator:" ").map(String.init)
        if includeFile,let url=Bundle.main.url(forResource:"Swipe-"+language,withExtension:"txt"),let data=try? String(contentsOf:url,encoding:.utf8){
            words += data.split(whereSeparator:{$0.isNewline}).prefix(15000).map{String($0.split(separator:" ").first ?? "")}
        }
        var seen=Set<String>(),out:[(String,[Character],Int)]=[]
        for word in words where word.count>=2 && word.count<=24 && word.allSatisfy({$0.isLetter}) && seen.insert(word).inserted {
            let path=normalizedSwipe(word)
            if path.count>=2{out.append((word,path,out.count))}
        }
        return out
    }
    private func decodeSwipe(_ letters:[String])->String {
        let path=Self.normalizedSwipe(letters.joined())
        guard path.count>=2 else{return letters.first ?? ""}
        let language=arabic ? "ar":"en"
        let candidates=lexiconCache[language] ?? Self.loadSwipeLexicon(language:language,includeFile:false)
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
        return best.score<=max(0.9,Double(path.count)*0.45) ? best.word:""
    }
    private func requestSystemKeyboard() {
        guard keyboardVisible,!switchingSystemKeyboard else{return}
        switchingSystemKeyboard=true
        closeKeyPopup();clearSwipe()
        closeAlternates();cancelInputWork();stopRGB()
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
        alternativeKeyID=nil;alternativeDragging=false
        if swipeSuspendedForAlternatives {swipeSuspendedForAlternatives=false;swipePan?.isEnabled=true}
    }
    private func highlightAlternative(_ index:Int?) {
        guard alternativeSelection != index else{return}
        alternativeSelection=index
        for (i,b) in alternativeButtons.enumerated(){
            let selected=i==index
            b.backgroundColor=selected ? hex(palette.accent).withAlphaComponent(0.80):.clear
            b.setTitleColor(selected ? hex(palette.bg):ink,for:.normal)
            b.accessibilityTraits=selected ? [.button,.selected]:.button
        }
    }
    private func openAlternates(for key:UIButton,id:String,touch:CGPoint?,dragging:Bool) {
        guard keyboardVisible,!settingsOpen,!trackpadActive,!nativeMenuActive,!switchingSystemKeyboard,
              let entry=alternateOptions(for:id),surface.bounds.width>48,surface.bounds.height>65 else{return}
        closeKeyPopup();closeAlternates();clearSwipe()
        let anchor=key.convert(key.bounds,to:surface)
        var values=(!arabic && (caps || shifted)) ? entry.values.map{$0.uppercased()}:entry.values
        let base=(!arabic && (caps || shifted)) ? entry.base.uppercased():entry.base
        var index=values.firstIndex(of:base) ?? 0
        let count=values.count
        let cellWidth=min(48,max(25,anchor.width*1.05))
        let width=id=="marks" ? min(surface.bounds.width-8,560):min(surface.bounds.width-8,CGFloat(count)*cellWidth+12)
        let height=min(64,max(45,anchor.height*1.22))
        let cell=(width-12)/CGFloat(count)
        // When a letter is close to a display edge, extend towards the free
        // side so the ordinary letter remains under the starting finger.
        if id != "marks" && !(arabic && page == .letters && Self.arabicLetters[id] != nil) && count>1 {
            let desired=anchor.midX-6-(CGFloat(index)+0.5)*cell
            let reversedIndex=count-1-index
            let reversedX=anchor.midX-6-(CGFloat(reversedIndex)+0.5)*cell
            let penalty:(CGFloat)->CGFloat={x in max(0,4-x)+max(0,x+width-self.surface.bounds.width+4)}
            if penalty(reversedX)<penalty(desired) {values.reverse();index=reversedIndex}
        }
        let x=max(4,min(anchor.midX-6-(CGFloat(index)+0.5)*cell,surface.bounds.width-width-4))
        let y=max(2,min(anchor.minY-height-5,surface.bounds.height-height-2))
        let popup=UIView(frame:CGRect(x:x,y:y,width:width,height:height))
        popup.backgroundColor=hex(palette.special);popup.layer.cornerRadius=13
        popup.layer.borderWidth=1;popup.layer.borderColor=hex(palette.accent).withAlphaComponent(0.6).cgColor
        popup.clipsToBounds=true
        let row=UIStackView(frame:popup.bounds.insetBy(dx:6,dy:5))
        row.autoresizingMask=[.flexibleWidth,.flexibleHeight];row.axis = .horizontal
        row.semanticContentAttribute = .forceLeftToRight;row.distribution = .fillEqually;row.spacing=1
        alternativeValues=values;alternativeDefault=index;alternativeAnchor=anchor
        alternativeStart=touch ?? CGPoint(x:anchor.midX,y:anchor.midY)
        alternativeKeyID=id;alternativeDragging=dragging
        for (i,value) in values.enumerated() {
            let b=UIButton(type:.system);b.setTitle(alternateDisplay(value),for:.normal);b.setTitleColor(ink,for:.normal)
            b.titleLabel?.font = .systemFont(ofSize:id=="marks" ? min(26,max(18,cell*0.85)):min(28,max(19,cell*0.76)))
            b.titleLabel?.adjustsFontSizeToFitWidth=true;b.titleLabel?.minimumScaleFactor=0.55
            b.layer.cornerRadius=7;b.accessibilityLabel=alternateDisplay(value)
            b.addAction(UIAction{[weak self] _ in self?.commitAlternative(i)},for:.touchUpInside)
            row.addArrangedSubview(b);alternativeButtons.append(b)
        }
        popup.addSubview(row);surface.addSubview(popup);alternativeView=popup
        highlightAlternative(index)
        // Once the long-press wins, its horizontal movement belongs to the
        // picker, not to word-swipe recognition.
        if swipePan?.isEnabled == true {swipeSuspendedForAlternatives=true;swipePan?.isEnabled=false}
    }
    private func updateAlternativeSelection(at point:CGPoint) {
        guard let popup=alternativeView,!alternativeButtons.isEmpty else{return}
        let dx=point.x-alternativeStart.x,dy=point.y-alternativeStart.y
        if hypot(dx,dy)<5 {highlightAlternative(alternativeDefault);return}
        let frame=popup.frame
        // Support sliding left/right directly on the original key row as well
        // as moving upwards into the options. Never require the user to lift.
        if point.y < frame.minY-36 || point.y > alternativeAnchor.maxY+24 {
            highlightAlternative(nil);return
        }
        let cell=(frame.width-12)/CGFloat(alternativeButtons.count)
        guard cell>0 else{return}
        let localX:CGFloat
        if point.y<=frame.maxY+4 {localX=point.x-frame.minX-6}
        else {localX=(CGFloat(alternativeDefault)+0.5)*cell+dx}
        if localX < -cell*0.85 || localX > frame.width-12+cell*0.85 {
            highlightAlternative(nil);return
        }
        let index=min(alternativeButtons.count-1,max(0,Int(floor(localX/cell))))
        highlightAlternative(index)
    }
    @objc private func holdAlternative(_ g:UILongPressGestureRecognizer) {
        guard let key=g.view as? UIButton,let id=key.accessibilityIdentifier else{return}
        switch g.state {
        case .began:openAlternates(for:key,id:id,touch:g.location(in:surface),dragging:true)
        case .changed:if alternativeDragging {updateAlternativeSelection(at:g.location(in:surface))}
        case .ended:
            guard alternativeDragging else{return}
            updateAlternativeSelection(at:g.location(in:surface))
            if let i=alternativeSelection {commitAlternative(i)}else{closeAlternates()}
        case .cancelled,.failed:if alternativeDragging {closeAlternates()}
        default:break
        }
    }
    private func commitAlternative(_ index:Int){
        guard keyboardVisible,alternativeValues.indices.contains(index) else{closeAlternates();return}
        let value=alternativeValues[index];closeAlternates();correctionUndo=nil;lastSpaceTime=0
        // A haraka attaches to the preceding character; insert the scalar
        // alone so it combines instead of printing a dotted circle.
        textDocumentProxy.insertText(value)
        if shifted && !caps {shifted=false;manuallyShifted=false;updateCase()}
        if haptic {feedback.impactOccurred()}
        scheduleSuggestions()
    }
    private func beginTrackpad(at p:CGPoint) {
        guard !trackpadActive else{return}
        trackpadActive=true;spaceDragX=p.x;spaceDragY=p.y;correctionUndo=nil;trackpadMoved=false
        let before=textDocumentProxy.documentContextBeforeInput ?? ""
        trackpadRTL=MikeyTypingEngine.rightToLeft(near:String(before.suffix(24)),fallback:arabic)
        closeKeyPopup();closeAlternates();clearSwipe();cancelInputWork();stopRGB()
        let overlay=UIView(frame:surface.bounds);overlay.autoresizingMask=[.flexibleWidth,.flexibleHeight]
        overlay.isUserInteractionEnabled=false;overlay.backgroundColor=hex(palette.bg).withAlphaComponent(0.19)
        for key in rgbKeys {key.titleLabel?.alpha=0;key.imageView?.alpha=0}
        let cue=UILabel();cue.translatesAutoresizingMaskIntoConstraints=false;cue.text=arabic ? "حرّك المؤشر" : "Move cursor"
        cue.textColor=ink;cue.textAlignment = .center;cue.font = .systemFont(ofSize:16,weight:.medium)
        overlay.addSubview(cue)
        NSLayoutConstraint.activate([cue.centerXAnchor.constraint(equalTo:overlay.centerXAnchor),cue.topAnchor.constraint(equalTo:overlay.topAnchor,constant:5)])
        surface.addSubview(overlay);trackpadOverlay=overlay
        if haptic {feedback.impactOccurred();feedback.prepare()}
        if !UIAccessibility.isReduceMotionEnabled {overlay.alpha=0;UIView.animate(withDuration:0.09){overlay.alpha=1}}
    }
    private func endTrackpad() {
        guard trackpadActive || trackpadOverlay != nil else{return}
        trackpadActive=false
        for key in rgbKeys {key.titleLabel?.alpha=1;key.imageView?.alpha=1}
        trackpadOverlay?.layer.removeAllAnimations();trackpadOverlay?.removeFromSuperview();trackpadOverlay=nil
        if keyboardVisible && !rebuilding {lastSuggestionWord=nil;startRGB();scheduleSuggestions()}
    }
    @objc private func spacePan(_ g: UILongPressGestureRecognizer) {
        guard keyboardVisible,!switchingSystemKeyboard,!settingsOpen else{endTrackpad();return}
        let point=g.location(in:surface)
        switch g.state {
        case .began:beginTrackpad(at:point)
        case .changed:
            guard trackpadActive else{return}
            let dx=point.x-spaceDragX
            // Preserve the fractional horizontal movement across callbacks.
            // Vertical drift must not accidentally jump a whole word or line.
            let n=MikeyTypingEngine.cursorStep(delta:Double(dx))
            if n != 0 {
                textDocumentProxy.adjustTextPosition(byCharacterOffset:trackpadRTL ? -n:n)
                spaceDragX += CGFloat(n)*5.5
                if abs(dx)>44 {spaceDragX=point.x} // discard extreme stale movement
                trackpadMoved=true
            }
        case .ended,.cancelled,.failed:endTrackpad()
        default:break
        }
    }
    @objc private func dragShift(_ g:UIPanGestureRecognizer) {
        guard keyboardVisible,!settingsOpen,!trackpadActive,!arabic,page == .letters else{endShiftDrag(commit:false);return}
        switch g.state {
        case .began:
            shiftDragActive=true;shiftDragPrevious=shifted;shifted=true
            clearSwipe();closeAlternates();updateCase()
        case .changed:break
        case .ended:
            shiftDragTarget=swipeKeys.first{$0.convert($0.bounds,to:surface).contains(g.location(in:surface))}
            endShiftDrag(commit:true);return
        case .cancelled,.failed:endShiftDrag(commit:false);return
        default:return
        }
        let target=swipeKeys.first{$0.convert($0.bounds,to:surface).contains(g.location(in:surface))}
        if target !== shiftDragTarget {shiftDragTarget=target;if let target=target {showKeyPopup(target)}else{closeKeyPopup()}}
    }
    private func endShiftDrag(commit:Bool) {
        guard shiftDragActive else{return}
        let id=shiftDragTarget?.accessibilityIdentifier
        shiftDragActive=false;shiftDragTarget=nil;closeKeyPopup()
        shifted=caps || (commit && id != nil ? false:shiftDragPrevious);updateCase()
        if commit,let id=id {textDocumentProxy.insertText(id.uppercased());manuallyShifted=false;correctionUndo=nil;scheduleSuggestions()}
    }
    @objc private func holdDelete(_ recognizer: UILongPressGestureRecognizer) {
        if trackpadActive || shiftDragActive {return}
        if recognizer.state == .began {
            correctionUndo=nil;textDocumentProxy.deleteBackward()
            deleteTimer?.invalidate()
            deleteTimer = Timer.scheduledTimer(withTimeInterval: 0.11, repeats: true) { [weak self] _ in guard let self=self,self.keyboardVisible,!self.rebuilding else{return};self.textDocumentProxy.deleteBackward();self.scheduleSuggestions() }
        } else if recognizer.state == .ended || recognizer.state == .cancelled || recognizer.state == .failed {
            deleteTimer?.invalidate(); deleteTimer = nil; scheduleSuggestions(); updateAutomaticCase()
        }
    }
    private func press(_ id: String) {
        guard keyboardVisible,!trackpadActive,!shiftDragActive,!rebuilding,!insertingText,!switchingSystemKeyboard,!nativeMenuActive else{return}
        insertingText=true
        defer{insertingText=false}
        caseRefresh?.cancel();caseRefresh=nil
        if id=="marks",alternativeKeyID=="marks" {closeAlternates();return}
        closeAlternates()
        if id != "delete" {correctionUndo=nil}
        defer { if haptic { feedback.impactOccurred() } }
        let now=ProcessInfo.processInfo.systemUptime
        if id != "space" {lastSpaceTime=0}; if id != "shift" {lastShift=nil}
        switch id {
        case "delete": if !undoLastCorrection(){textDocumentProxy.deleteBackward()}; updateAutomaticCase()
        case "space":
            if doubleSpacePeriod, now-lastSpaceTime<0.45, let before=textDocumentProxy.documentContextBeforeInput,before.hasSuffix(" "),before.dropLast().last?.isLetter == true {
                textDocumentProxy.deleteBackward();textDocumentProxy.insertText(". ");lastSpaceTime=0
            } else {insertBoundary(" ");lastSpaceTime=now}
            manuallyShifted=false;updateAutomaticCase()
        case "return": insertBoundary("\n");manuallyShifted=false;updateAutomaticCase()
        case "period": textDocumentProxy.insertText(".")
        case "globe": requestSystemKeyboard();return
        case "comma": textDocumentProxy.insertText(arabic ? "،":",")
        case "settings": settingsOpen = true; selectedKey = "space";editorKeyLeft=true;editorMode = .height;editorPage = .letters;settingsTab=0; rebuild()
        case "clipboard": panel = .clipboard; clipMessage=""; rebuild()
        case "emoji":
            if panel == .emoji {panel = .typing;page = emojiPreviousPage}
            else {emojiPreviousPage=page;panel = .emoji;searchArabic=arabic;emojiCategory=0}
            emojiSearching=false;emojiQuery="";rebuild()
        case "marks":
            if panel == .typing,let key=rgbKeys.first(where:{$0.accessibilityIdentifier=="marks"}) {
                openAlternates(for:key,id:"marks",touch:nil,dragging:false)
            } else {panel = .typing;page = .letters;rebuild()}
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
            let value = !arabic && page == .letters && (caps || shifted) ? id.uppercased() : id
            insertSmartCharacter(value)
            if consumeShift { shifted = false; manuallyShifted=false; updateCase() }
        }
        scheduleSuggestions()
    }

    // Corrections are conservative and optional. Match only completed tokens and
    // never rewrite URL, email, numeric, or selected text.
    private func commonCorrection(_ word:String)->String? {
        guard !arabic else{return nil}
        return MikeyTypingEngine.correctionForKnownTypo(word)
    }
    private func insertBoundary(_ boundary:String) {
        guard plainTextField, textDocumentProxy.selectedText?.isEmpty != false,
              let before=textDocumentProxy.documentContextBeforeInput,
              let last=before.last,!last.isWhitespace,
              let token=before.split(whereSeparator:{$0.isWhitespace}).last.map(String.init),
              textDocumentProxy.documentContextAfterInput?.first?.isLetter != true else {
            textDocumentProxy.insertText(boundary);return
        }
        let replacement:String?
        if textReplacement,let shortcut=shortcuts[token] {replacement=shortcut}
        else if autoCorrect,textDocumentProxy.autocorrectionType != .no,!arabic,token.count<=24,token.allSatisfy({$0.isLetter}) {
            // Resolve against the current word at the moment Space is tapped,
            // even when the prediction timer hasn't run yet.
            replacement=commonCorrection(token) ?? typingEngine?.correction(token)
        } else {replacement=nil}
        guard let result=replacement,result != token else{textDocumentProxy.insertText(boundary);return}
        let prefix=String(before.dropLast(token.count).suffix(24))
        for _ in token {textDocumentProxy.deleteBackward()}
        textDocumentProxy.insertText(result+boundary)
        correctionUndo=(token,result+boundary,prefix,textDocumentProxy.documentIdentifier)
        suggestedCorrection=nil
    }
    private func undoLastCorrection()->Bool {
        guard let correction=correctionUndo else{return false}
        correctionUndo=nil
        guard correction.document==textDocumentProxy.documentIdentifier,
              textDocumentProxy.selectedText?.isEmpty != false,
              let before=textDocumentProxy.documentContextBeforeInput,
              before.hasSuffix(correction.prefix+correction.replacement) else{return false}
        for _ in correction.replacement {textDocumentProxy.deleteBackward()}
        textDocumentProxy.insertText(correction.original)
        return true
    }
    private func insertSmartCharacter(_ value:String) {
        guard value=="\"" || value=="'" || value=="-" else{textDocumentProxy.insertText(value);return}
        guard smartPunctuation,plainTextField,!arabic else{textDocumentProxy.insertText(value);return}
        let last=textDocumentProxy.documentContextBeforeInput?.last
        if textDocumentProxy.smartQuotesType != .no && (value=="\"" || value=="'") {
            let open=last==nil || last?.isWhitespace==true || last.map{"([{—".contains($0)}==true
            textDocumentProxy.insertText(value=="\"" ? (open ? "“":"”") : (open ? "‘":"’"))
        } else if value=="-",last=="-",textDocumentProxy.smartDashesType != .no {
            textDocumentProxy.deleteBackward();textDocumentProxy.insertText("—")
        } else {textDocumentProxy.insertText(value)}
    }
    private func simpleTypo(_ a:String,_ b:String)->Bool {
        let x=Array(a.lowercased()),y=Array(b.lowercased())
        guard x.count>=4,abs(x.count-y.count)<=1 else{return false}
        if x.count==y.count {
            let changes=x.indices.filter{x[$0] != y[$0]}
            return changes.count==1 || (changes.count==2 && changes[1]==changes[0]+1 && x[changes[0]]==y[changes[1]] && x[changes[1]]==y[changes[0]])
        }
        let short=x.count<y.count ? x:y,long=x.count<y.count ? y:x
        var i=0,j=0,skipped=false
        while i<short.count && j<long.count {
            if short[i]==long[j] {i+=1;j+=1}
            else {if skipped{return false};skipped=true;j+=1}
        }
        return i==short.count
    }
    private func stopRGB() { timer?.invalidate(); timer = nil }
    private func startRGB() {
        stopRGB()
        guard keyboardVisible,!switchingSystemKeyboard,!nativeMenuActive,rgb > 0, !rgbKeys.isEmpty else { return }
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
        if keyboardVisible,!settingsOpen,!trackpadActive,panel == .typing,!rebuilding,lastInputType != inputType {
            lastInputType=inputType;page=defaultPage(for:inputType);correctionUndo=nil;queueLayoutRefresh();return
        }
        guard keyboardVisible,!trackpadActive,!shiftDragActive,!insertingText,!rebuilding,!switchingSystemKeyboard,!nativeMenuActive,panel == .typing,!settingsOpen else{return}
        caseRefresh?.cancel()
        let work=DispatchWorkItem{[weak self] in
            guard let self=self,self.keyboardVisible,!self.insertingText,!self.rebuilding,!self.switchingSystemKeyboard,!self.nativeMenuActive else{return}
            self.caseRefresh=nil;self.updateAutomaticCase()
        }
        caseRefresh=work;DispatchQueue.main.asyncAfter(deadline:.now()+0.08,execute:work)
        scheduleSuggestions()
    }
    private func scheduleSuggestions() {
        guard keyboardVisible,!trackpadActive,!shiftDragActive,(suggestionsEnabled || autoCorrect),!switchingSystemKeyboard,!nativeMenuActive,!settingsOpen,panel == .typing else {
            suggestionTimer?.invalidate();suggestionTimer=nil;return
        }
        suggestionDue=ProcessInfo.processInfo.systemUptime+0.11
        guard suggestionTimer == nil else{return}
        armSuggestionTimer(after:0.11)
    }
    private func armSuggestionTimer(after delay:TimeInterval) {
        suggestionTimer=Timer.scheduledTimer(withTimeInterval:max(0.02,delay),repeats:false){[weak self] _ in
            guard let self=self else{return}
            self.suggestionTimer=nil
            let remaining=self.suggestionDue-ProcessInfo.processInfo.systemUptime
            if remaining>0.02 {self.armSuggestionTimer(after:remaining)}
            else {self.refreshSuggestions()}
        }
    }
    private func refreshSuggestions() {
        guard keyboardVisible,!rebuilding,!trackpadActive,!switchingSystemKeyboard,!nativeMenuActive,panel == .typing,!settingsOpen else{return}
        let before=textDocumentProxy.documentContextBeforeInput ?? ""
        let after=textDocumentProxy.documentContextAfterInput ?? ""
        let document=textDocumentProxy.documentIdentifier
        let emailToken=MikeyTypingEngine.trailingToken(before,email:true)
        let emailMode=emailField || emailToken.contains("@")
        let token=emailMode ? emailToken:MikeyTypingEngine.trailingToken(before)
        let fingerprint="\(document)|\(emailMode)|\(before.suffix(80))|\(after.prefix(16))"
        guard fingerprint != lastSuggestionWord else{return}
        lastSuggestionWord=fingerprint;suggestedCorrection=nil
        let selection=textDocumentProxy.selectedText?.isEmpty == false
        let insideToken=after.first.map{$0.isLetter || (emailMode && ($0.isNumber || "@._+-".contains($0)))} ?? false
        var words:[String]=[]
        if !selection && !insideToken {
            if emailMode {
                let stored=savedEmails+clips.filter{$0.pinned && MikeyTypingEngine.isEmail($0.text)}.map{$0.text}
                let system=shortcuts.values.filter{MikeyTypingEngine.isEmail($0)}
                words=(stored+system.sorted()).filter{token.isEmpty || $0.lowercased().hasPrefix(token.lowercased())}
            } else if plainTextField {
                if token.isEmpty {
                    let last=before.split(whereSeparator:{$0.isWhitespace}).last?.lowercased() ?? ""
                    let next:[String:[String]]=arabic ? ["السلام":["عليكم"],"صباح":["الخير","النور"],"مساء":["الخير","النور"],"إن":["شاء"],"شاء":["الله"],"شلونك":["تمام","الحمدلله"]] : ["i":["am","have","think"],"how":["are","is","much"],"thank":["you"],"good":["morning","night"],"see":["you"],"are":["you","we"],"do":["you","not"],"want":["to"],"you":["can","are","have"]]
                    words=next[last] ?? (arabic ? ["أنا","ما","يا"]:["I","the","I'm"])
                } else {
                    let correction=commonCorrection(token) ?? typingEngine?.correction(token)
                    if let correction=correction,correction != token,autoCorrect,textDocumentProxy.autocorrectionType != .no {
                        words=[token,correction];suggestedCorrection=(token,correction)
                    } else {words=[token]}
                    if textReplacement,let shortcut=shortcuts[token]{words.insert(shortcut,at:min(1,words.count))}
                    if let engine=typingEngine {words += engine.completions(token,limit:5)}
                    else {
                        let common=arabic ? ["مرحبا","السلام","عليكم","شلونك","شلون","شخبارك","تمام","شكراً","هلا","البحرين","أبي","أبغي","عادي","وايد","خلاص","الحين","الله","مع السلامة"] : ["hello","hey","you","your","their","there","thanks","please","really","because","keyboard"]
                        words += common.filter{$0.lowercased().hasPrefix(token.lowercased())}
                    }
                }
            }
        }
        var seen=Set<String>()
        words=Array(words.filter{!$0.isEmpty && seen.insert($0.lowercased()).inserted}.prefix(3))
        suggestionSnapshot=(document,String(before.suffix(80)),String(after.prefix(16)),token,emailMode)
        for (i,b) in suggestions.enumerated() {
            let title=suggestionsEnabled && i<words.count ? words[i]:""
            b.setTitle(title,for:.normal);b.isEnabled = !title.isEmpty
            b.backgroundColor=(suggestedCorrection?.replacement==title && !title.isEmpty) ? hex(palette.accent).withAlphaComponent(0.20):.clear
        }
    }
    private func acceptSuggestion(_ text:String) {
        guard keyboardVisible,!trackpadActive,!insertingText,let snapshot=suggestionSnapshot,
              snapshot.document==textDocumentProxy.documentIdentifier,
              snapshot.before==String((textDocumentProxy.documentContextBeforeInput ?? "").suffix(80)),
              snapshot.after==String((textDocumentProxy.documentContextAfterInput ?? "").prefix(16)),
              textDocumentProxy.selectedText?.isEmpty != false else{
            lastSuggestionWord=nil;refreshSuggestions();return
        }
        insertingText=true;defer{insertingText=false}
        correctionUndo=nil
        for _ in snapshot.token {textDocumentProxy.deleteBackward()}
        textDocumentProxy.insertText(text+(snapshot.email ? "":" "))
        lastSuggestionWord=nil;suggestionSnapshot=nil;scheduleSuggestions()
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
    private func saveTypedEmail() {
        let selected=textDocumentProxy.selectedText ?? ""
        let typed=MikeyTypingEngine.trailingToken(textDocumentProxy.documentContextBeforeInput ?? "",email:true)
        let value=(selected.isEmpty ? typed:selected).trimmingCharacters(in:.whitespacesAndNewlines)
        guard MikeyTypingEngine.isEmail(value) else {
            clipMessage="Type or select a complete email address first, then choose Save typed email.";rebuild();return
        }
        var current=savedEmails.filter{$0.lowercased() != value.lowercased()}
        current.insert(value,at:0);savedEmails=Array(current.prefix(12))
        clipMessage="Email saved on this device. It appears in email fields.";rebuild()
    }
    private func makeClipboard() {
        let root=panelStack("Clipboard")
        let actions=UIStackView(); actions.axis = .horizontal; actions.distribution = .fillEqually; actions.spacing=6
        actions.addArrangedSubview(actionButton("Paste latest"){[weak self] in self?.importClipboard(paste:true)})
        actions.addArrangedSubview(actionButton("Save copied text"){[weak self] in self?.importClipboard(paste:false)})
        root.addArrangedSubview(actions)
        root.addArrangedSubview(actionButton("Save typed email"){[weak self] in self?.saveTypedEmail()})
        let message=UILabel(); message.text=clipMessage.isEmpty ? "Only text you explicitly save is kept locally. Tap a clip to paste." : clipMessage; message.font = .systemFont(ofSize:12); message.textColor=ink; message.numberOfLines=2; root.addArrangedSubview(message)
        let list=scrollColumn(in:root)
        for email in savedEmails {
            let row=UIStackView();row.axis = .horizontal;row.spacing=5
            let b=actionButton(email){[weak self] in self?.textDocumentProxy.insertText(email);self?.panel = .typing;self?.rebuild()}
            b.titleLabel?.adjustsFontSizeToFitWidth=true;row.addArrangedSubview(b)
            let del=toolButton("trash",label:"Remove saved email"){[weak self] in
                guard let self=self else{return};self.savedEmails=self.savedEmails.filter{$0 != email};self.rebuild()
            }
            del.widthAnchor.constraint(equalToConstant:38).isActive=true;row.addArrangedSubview(del);list.addArrangedSubview(row)
        }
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
        if clips.isEmpty && savedEmails.isEmpty { let empty=UILabel();empty.text="No saved clips";empty.textColor=ink;empty.font = .systemFont(ofSize:14);list.addArrangedSubview(empty) }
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
            var seen=Set<String>();var recents=emojiRecents.filter{seen.insert($0).inserted}.map(emojiByString)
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
        let root=UIStackView();root.axis = .vertical;root.spacing=5;root.translatesAutoresizingMaskIntoConstraints=false
        root.semanticContentAttribute = .forceLeftToRight
        surface.backgroundColor=darkMode ? UIColor(white:0.16,alpha:1):UIColor(white:0.92,alpha:1)
        view.backgroundColor=surface.backgroundColor
        surface.addSubview(root)
        NSLayoutConstraint.activate([root.topAnchor.constraint(equalTo:surface.topAnchor,constant:6),root.bottomAnchor.constraint(equalTo:surface.bottomAnchor,constant:-5),root.leadingAnchor.constraint(equalTo:surface.leadingAnchor,constant:6),root.trailingAnchor.constraint(equalTo:surface.trailingAnchor,constant:-6)])
        emojiTabs.removeAll()
        emojiHeading=nil
        let search=UIStackView();search.axis = .horizontal;search.spacing=6
        let searchField=UIStackView();searchField.axis = .horizontal;searchField.alignment = .center;searchField.spacing=7
        searchField.isLayoutMarginsRelativeArrangement=true;searchField.layoutMargins=UIEdgeInsets(top:0,left:10,bottom:0,right:8)
        searchField.backgroundColor=darkMode ? UIColor(white:0.26,alpha:1):UIColor(white:0.84,alpha:1)
        searchField.layer.cornerRadius=10
        let icon=UIImageView(image:UIImage(systemName:"magnifyingglass"));icon.tintColor=ink.withAlphaComponent(0.7);icon.contentMode = .scaleAspectFit
        icon.widthAnchor.constraint(equalToConstant:17).isActive=true;icon.heightAnchor.constraint(equalToConstant:17).isActive=true
        let query=UILabel();query.textColor=ink;query.font = .systemFont(ofSize:14);query.text=emojiQuery.isEmpty ? (searchArabic ? "ابحث عن الرموز":"Search emojis") : emojiQuery;queryLabel=query
        query.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
        searchField.addArrangedSubview(icon);searchField.addArrangedSubview(query)
        searchField.addGestureRecognizer(UITapGestureRecognizer(target:self,action:#selector(openEmojiSearch)))
        search.addArrangedSubview(searchField)
        if emojiSearching {
            let clear=toolButton("xmark.circle",label:"Clear emoji search"){[weak self] in self?.emojiQuery="";self?.reloadEmoji()}
            clear.widthAnchor.constraint(equalToConstant:30).isActive=true;search.addArrangedSubview(clear)
        }
        search.heightAnchor.constraint(equalToConstant:landscape ? 28:34).isActive=true;root.addArrangedSubview(search)
        let layout=DuoEmojiFlowLayout();layout.scrollDirection = .horizontal;layout.minimumInteritemSpacing=1;layout.minimumLineSpacing=2
        layout.sectionInset=UIEdgeInsets(top:0,left:2,bottom:0,right:5)
        let grid=UICollectionView(frame:.zero,collectionViewLayout:layout);grid.backgroundColor = .clear;grid.dataSource=self;grid.delegate=self
        grid.register(DuoEmojiCell.self,forCellWithReuseIdentifier:"emoji");grid.alwaysBounceHorizontal=true
        grid.delaysContentTouches=false;grid.canCancelContentTouches=true;grid.contentInsetAdjustmentBehavior = .never
        grid.showsHorizontalScrollIndicator=false;grid.showsVerticalScrollIndicator=false
        root.addArrangedSubview(grid);emojiGrid=grid
        if !emojiSearching {
            let bottom=UIStackView();bottom.axis = .horizontal;bottom.spacing=3
            let back=UIButton(type:.system);back.setTitle(arabic ? "أبج":"ABC",for:.normal);back.setTitleColor(ink,for:.normal)
            back.titleLabel?.font = .systemFont(ofSize:15,weight:.medium);back.layer.cornerRadius=8;back.backgroundColor=hex(palette.special)
            back.accessibilityLabel=arabic ? "Back to Arabic":"Back to English"
            back.addAction(UIAction{[weak self] _ in self?.press("emoji")},for:.touchUpInside)
            back.widthAnchor.constraint(equalToConstant:42).isActive=true;bottom.addArrangedSubview(back)
            let tabs=UIStackView();tabs.axis = .horizontal;tabs.distribution = .fillEqually;tabs.spacing=1
            let icons=["clock","face.smiling","hand.wave","pawprint","fork.knife","car","soccerball","lightbulb","heart","flag"]
            for (index,icon) in icons.enumerated(){
                let b=UIButton(type:.system);b.setImage(UIImage(systemName:icon,withConfiguration:UIImage.SymbolConfiguration(pointSize:15)),for:.normal)
                b.tintColor=ink;b.layer.cornerRadius=7;b.accessibilityLabel=index==0 ? "Recently used":emojiGroups[index-1]
                b.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
                b.addAction(UIAction{[weak self] _ in self?.jumpToEmojiCategory(index)},for:.touchUpInside)
                emojiTabs.append(b);tabs.addArrangedSubview(b)
            }
            bottom.addArrangedSubview(tabs)
            let del=toolButton("delete.left",label:"Delete"){[weak self] in self?.textDocumentProxy.deleteBackward()}
            del.widthAnchor.constraint(equalToConstant:36).isActive=true;bottom.addArrangedSubview(del)
            bottom.heightAnchor.constraint(equalToConstant:landscape ? 29:34).isActive=true;root.addArrangedSubview(bottom)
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
        let rows=emojiSearching ? max(1,min(2,Int(h/32))):max(1,min(4,Int(h/26)))
        let cellHeight=max(1,floor((h-CGFloat(rows-1))/CGFloat(rows)))
        let columns=max(5,Int(collectionView.bounds.width/44))
        let cellWidth=max(30,floor((collectionView.bounds.width-CGFloat(columns-1)*2-7)/CGFloat(columns)))
        return CGSize(width:cellWidth,height:cellHeight)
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
    private var standardProfile:Profile {
        landscape ? Profile(height:225,font:20,mode:1):(isWide ? Profile(height:285,mode:1):Profile())
    }
    private func resetDimensions() {
        let defaults=standardProfile
        profile.height=defaults.height;profile.horizontalInset=defaults.horizontalInset
        profile.mode=defaults.mode;widthPercent=100;leftWidth=94;rightWidth=94;oneHand=0
        if !splitActive && (editorMode == .left || editorMode == .right) {editorMode = .width}
        settingsTab=0;persist();rebuild()
    }
    private func resetKeys() {
        let defaults=standardProfile
        profile.keyWidths=[:];profile.space=defaults.space;profile.font=defaults.font;profile.gap=defaults.gap
        leftSpace=5;rightSpace=5;settingsTab=0;persist();rebuild()
    }
    private func restoreStandardAppearance() {
        theme=0;dark=0;rgb=0;speed=0.35;artOpacity=0.75;keyOpacity=0.58
        // Keep the user's uploaded wallpaper on disk for selecting it again.
        stopRGB()
    }
    private func resetAppearance() {
        restoreStandardAppearance();persist();rebuild()
    }
    private func resetGeometry() {
        profile=standardProfile;widthPercent=100;leftWidth=94;rightWidth=94;leftSpace=5;rightSpace=5;oneHand=0
        editorMode = .height;selectedKey="space";editorKeyLeft=true;editorPage = .letters;settingsTab=0
        persist();rebuild()
    }
    private func resetAllAppearanceAndSizes() {
        compact=Profile();wide=Profile(height:285,mode:1)
        landscapeProfile=Profile(height:225,font:20,mode:1)
        for key in ["coverWidth","wideWidth","landscapeWidth"] {prefs.set(100.0,forKey:key)}
        for prefix in ["cover.","wide.","landscape."] {
            for key in ["leftWidth","rightWidth"] {prefs.set(94.0,forKey:prefix+key)}
            for key in ["leftSpace","rightSpace"] {prefs.set(5.0,forKey:prefix+key)}
            prefs.set(0.0,forKey:prefix+"oneHand")
        }
        restoreStandardAppearance()
        editorMode = .height;selectedKey="space";editorKeyLeft=true;editorPage = .letters;settingsTab=0
        persist();rebuild()
    }
    private func editorKeyName(_ id:String)->String {
        ["space":"Spacebar","page":"123 / ABC","globe":"Globe","emoji":"Emoji","marks":"Diacritics","period":"Period","comma":"Comma","return":"Return","shift":"Shift / symbols","delete":"Delete"][id] ?? id
    }
    private func editorValue()->Double {
        switch editorMode {
        case .height:return profile.height
        case .width:return widthPercent
        case .left:return leftWidth
        case .right:return rightWidth
        case .keys:
            if selectedKey=="space" {return splitActive ? (editorKeyLeft ? leftSpace:rightSpace):profile.space}
            return profile.keyWidths[selectedKey] ?? 1
        }
    }
    private func editorRange()->ClosedRange<Float> {
        switch editorMode {
        case .height:return 200...400
        case .width:return 60...100
        case .left,.right:return 48...100
        case .keys:return selectedKey=="space" ? (splitActive ? 1...9:2...9):0.6...2
        }
    }
    private func keyIsLeft(_ key:UIButton)->Bool {
        guard let canvas=resizeCanvas else{return true}
        return key.convert(key.bounds,to:canvas).midX<canvas.bounds.midX
    }
    private func updateEditorChrome() {
        guard let slider=editorSlider,let label=editorReadout else{return}
        let r=editorRange();slider.minimumValue=r.lowerBound;slider.maximumValue=r.upperBound
        let value=editorValue()
        if !slider.isTracking {slider.value=Float(value)}
        switch editorMode {
        case .height:label.text="Height \(Int(value.rounded())) pt"
        case .width:label.text="Width \(Int(value.rounded()))%"
        case .left:label.text="Left half \(Int(value.rounded()))%"
        case .right:label.text="Right half \(Int(value.rounded()))%"
        case .keys:
            let key=resizeKeys.first{ k in k.accessibilityIdentifier==selectedKey && (selectedKey != "space" || !splitActive || keyIsLeft(k)==editorKeyLeft)}
            let suffix=selectedKey=="space" && splitActive ? (editorKeyLeft ? " L":" R"):""
            label.text=editorKeyName(selectedKey)+suffix+" · "+(key.map{"\(Int($0.bounds.width)) pt"} ?? "resize")
        }
        editorReset?.setTitle(editorMode == .keys ? "Reset key":"Reset",for:.normal)
        editorSegments?.selectedSegmentIndex=editorMode.rawValue
    }
    private func highlightEditorKey() {
        for key in resizeKeys {
            guard let id=key.accessibilityIdentifier else{continue}
            let selected=editorMode == .keys && id==selectedKey && (id != "space" || !splitActive || keyIsLeft(key)==editorKeyLeft)
            key.layer.borderWidth=selected ? 2.5:(theme>=4 && theme<10 ? 0.7:0)
            key.layer.borderColor=hex(palette.accent).cgColor
            key.backgroundColor=selected ? hex(palette.accent).withAlphaComponent(0.55):((key as? DuoKey)?.restingColor ?? keyFill)
        }
    }
    private func refreshPreview() {
        guard let holder=previewHolder else{return}
        stopRGB();rgbKeys.removeAll();resizeKeys.removeAll()
        holder.subviews.forEach{$0.removeFromSuperview()};holder.backgroundColor=hex(palette.bg)
        makeKeyboard(in:holder,preview:true);surface.layoutIfNeeded();holder.layoutIfNeeded()
        highlightEditorKey();updateEditorChrome()
    }
    private func setEditorValue(_ raw:Double) {
        let range=editorRange(),value=bounded(raw,Double(range.lowerBound),Double(range.upperBound),editorValue())
        switch editorMode {
        case .height:profile.height=value.rounded();updateHeight();updateEditorChrome()
        case .width:widthPercent=value.rounded();queuePreview()
        case .left:leftWidth=value.rounded();queuePreview()
        case .right:rightWidth=value.rounded();queuePreview()
        case .keys:
            if selectedKey=="space" {
                if splitActive {if editorKeyLeft {leftSpace=value}else{rightSpace=value}}
                else {profile.space=value}
            } else {profile.keyWidths[selectedKey]=value}
            queuePreview()
        }
    }
    private func resetEditorSelection() {
        switch editorMode {
        case .height:profile.height=standardProfile.height;updateHeight()
        case .width:widthPercent=100;profile.horizontalInset=standardProfile.horizontalInset
        case .left:leftWidth=94
        case .right:rightWidth=94
        case .keys:
            if selectedKey=="space" {
                if splitActive {if editorKeyLeft {leftSpace=5}else{rightSpace=5}}
                else {profile.space=standardProfile.space}
            } else {profile.keyWidths.removeValue(forKey:selectedKey)}
        }
        persist();refreshPreview()
    }
    private func selectEditorKey(at point:CGPoint)->UIButton? {
        guard let canvas=resizeCanvas,let key=resizeKeys.first(where:{$0.convert($0.bounds,to:canvas).contains(point)}),
              let id=key.accessibilityIdentifier else{return nil}
        selectedKey=id;editorKeyLeft=keyIsLeft(key);editorMode = .keys
        updateEditorChrome();highlightEditorKey()
        return key
    }
    @objc private func tapEditor(_ gesture:UITapGestureRecognizer) {
        guard let canvas=resizeCanvas,gesture.state == .ended else{return}
        _=selectEditorKey(at:gesture.location(in:canvas))
    }
    @objc private func dragEditor(_ gesture:UIPanGestureRecognizer) {
        guard let canvas=resizeCanvas else{return}
        let point=gesture.location(in:canvas),delta=gesture.translation(in:canvas)
        if gesture.state == .began {
            let start=CGPoint(x:point.x-delta.x,y:point.y-delta.y)
            guard let key=selectEditorKey(at:start) else{draggingKey=false;return}
            draggingKey=true;resizeInitial=editorValue();dragKeyWidth=max(20,key.bounds.width)
        }
        if draggingKey && (gesture.state == .changed || gesture.state == .ended) {
            // A rightward drag widens the chosen key; a leftward one narrows it.
            let fraction=Double(delta.x/dragKeyWidth)
            setEditorValue(resizeInitial*(1+fraction*1.4))
        }
        if gesture.state == .ended || gesture.state == .failed || gesture.state == .cancelled {
            if draggingKey {persist();queuePreview()};draggingKey=false
        }
    }
    private func editorButton(_ title:String,_ action:@escaping()->Void)->UIButton {
        let b=UIButton(type:.system);b.setTitle(title,for:.normal);b.setTitleColor(ink,for:.normal)
        b.titleLabel?.font = .systemFont(ofSize:12,weight:.semibold);b.titleLabel?.adjustsFontSizeToFitWidth=true
        b.backgroundColor=hex(palette.special);b.layer.cornerRadius=7
        b.addAction(UIAction{_ in action()},for:.touchUpInside);return b
    }
    private func makeResizeEditor() {
        let root=UIStackView();root.axis = .vertical;root.spacing=3;root.semanticContentAttribute = .forceLeftToRight
        root.translatesAutoresizingMaskIntoConstraints=false;surface.addSubview(root)
        NSLayoutConstraint.activate([root.topAnchor.constraint(equalTo:surface.topAnchor,constant:2),root.bottomAnchor.constraint(equalTo:surface.bottomAnchor,constant:-2),root.leftAnchor.constraint(equalTo:surface.leftAnchor,constant:2),root.rightAnchor.constraint(equalTo:surface.rightAnchor,constant:-2)])
        let header=UIStackView();header.axis = .horizontal;header.spacing=4;header.distribution = .fillEqually
        header.addArrangedSubview(editorButton("Done"){[weak self] in self?.persist();self?.settingsOpen=false;self?.panel = .typing;self?.page = .letters;self?.rebuild()})
        header.addArrangedSubview(editorButton("Reset all"){[weak self] in self?.resetAllAppearanceAndSizes()})
        header.addArrangedSubview(editorButton("Options"){[weak self] in self?.settingsTab=1;self?.rebuild()})
        if isWide {header.addArrangedSubview(editorButton(splitActive ? "Full":"Split"){[weak self] in guard let self=self else{return};self.profile.mode=self.splitActive ? 1:2;self.editorMode = .height;self.persist();self.rebuild()})}
        header.heightAnchor.constraint(equalToConstant:27).isActive=true;root.addArrangedSubview(header)
        let modes=UISegmentedControl(items:splitActive ? ["Height","Width","Keys","Left","Right"]:["Height","Width","Keys"])
        if !splitActive && editorMode.rawValue>2 {editorMode = .width}
        modes.selectedSegmentIndex=editorMode.rawValue;modes.heightAnchor.constraint(equalToConstant:26).isActive=true
        modes.addAction(UIAction{[weak self,weak modes] _ in guard let self=self,let modes=modes,let m=EditorMode(rawValue:modes.selectedSegmentIndex) else{return};self.editorMode=m;self.highlightEditorKey();self.updateEditorChrome()},for:.valueChanged)
        root.addArrangedSubview(modes);editorSegments=modes
        let controls=UIStackView();controls.axis = .horizontal;controls.spacing=4;controls.alignment = .center
        let readout=UILabel();readout.font = .systemFont(ofSize:11,weight:.medium);readout.textColor=ink;readout.adjustsFontSizeToFitWidth=true;readout.minimumScaleFactor=0.65
        readout.widthAnchor.constraint(equalToConstant:isWide ? 125:90).isActive=true;controls.addArrangedSubview(readout);editorReadout=readout
        let slider=UISlider();slider.minimumTrackTintColor=hex(palette.accent);slider.accessibilityLabel="Resize selected item";slider.isContinuous=true
        slider.addAction(UIAction{[weak self,weak slider] _ in guard let self=self,let slider=slider else{return};self.setEditorValue(Double(slider.value))},for:.valueChanged)
        slider.addAction(UIAction{[weak self] _ in self?.persist();self?.updateEditorChrome()},for:[.touchUpInside,.touchUpOutside,.touchCancel])
        controls.addArrangedSubview(slider);editorSlider=slider
        let reset=editorButton("Reset"){[weak self] in self?.resetEditorSelection()};reset.widthAnchor.constraint(equalToConstant:54).isActive=true;controls.addArrangedSubview(reset);editorReset=reset
        let switchPage=editorButton(editorPage == .letters ? "123":editorPage == .numbers ? "#+=" : "ABC"){[weak self] in
            guard let self=self else{return}
            self.editorPage=self.editorPage == .letters ? .numbers : (self.editorPage == .numbers ? .symbols:.letters)
            self.rebuild()
        }
        switchPage.widthAnchor.constraint(equalToConstant:39).isActive=true;controls.addArrangedSubview(switchPage)
        controls.heightAnchor.constraint(equalToConstant:29).isActive=true;root.addArrangedSubview(controls)
        // This canvas occupies the actual typing-key area, not a scaled thumbnail.
        let canvas=UIView();canvas.clipsToBounds=true;root.addArrangedSubview(canvas);resizeCanvas=canvas;previewHolder=canvas
        let tap=UITapGestureRecognizer(target:self,action:#selector(tapEditor(_:)));canvas.addGestureRecognizer(tap)
        let drag=UIPanGestureRecognizer(target:self,action:#selector(dragEditor(_:)));drag.maximumNumberOfTouches=1;canvas.addGestureRecognizer(drag);tap.require(toFail:drag)
        updateEditorChrome()
        DispatchQueue.main.async{[weak self,weak canvas] in guard let self=self,let canvas=canvas,self.resizeCanvas===canvas else{return};self.surface.layoutIfNeeded();self.refreshPreview()}
    }
    private func makeSettings() {
        let outer=UIStackView();outer.axis = .vertical;outer.spacing=4
        outer.translatesAutoresizingMaskIntoConstraints=false;outer.semanticContentAttribute = .forceLeftToRight;surface.addSubview(outer)
        NSLayoutConstraint.activate([outer.topAnchor.constraint(equalTo:surface.topAnchor,constant:4),outer.bottomAnchor.constraint(equalTo:surface.bottomAnchor,constant:-4),outer.leftAnchor.constraint(equalTo:surface.leftAnchor,constant:6),outer.rightAnchor.constraint(equalTo:surface.rightAnchor,constant:-6)])
        let header=UIStackView();header.axis = .horizontal;header.spacing=7
        let done=toolButton("checkmark",label:"Done"){[weak self] in self?.persist();self?.settingsOpen=false;self?.panel = .typing;self?.page = .letters;self?.rebuild()}
        done.widthAnchor.constraint(equalToConstant:44).isActive=true
        let title=UILabel();title.text=landscape ? "Landscape" : (isWide ? "Inner display":"Cover display")
        title.font = .systemFont(ofSize:15,weight:.semibold);title.textColor=ink;title.textAlignment = .center
        let reset=editorButton("Reset all"){[weak self] in self?.resetAllAppearanceAndSizes()};reset.widthAnchor.constraint(equalToConstant:72).isActive=true
        header.addArrangedSubview(done);header.addArrangedSubview(title);header.addArrangedSubview(reset)
        header.heightAnchor.constraint(equalToConstant:30).isActive=true;outer.addArrangedSubview(header)
        let tabs=UIStackView();tabs.axis = .horizontal;tabs.distribution = .fillEqually;tabs.spacing=3
        for (index,name) in ["Resize","Options","Split","Themes","Typing"].enumerated() {
            let b=UIButton(type:.system);b.setTitle(name,for:.normal);b.setTitleColor(ink,for:.normal)
            b.titleLabel?.font = .systemFont(ofSize:12,weight:.semibold);b.titleLabel?.adjustsFontSizeToFitWidth=true
            b.layer.cornerRadius=7;b.backgroundColor=index==settingsTab ? hex(palette.accent).withAlphaComponent(0.36):hex(palette.special)
            b.accessibilityTraits=index==settingsTab ? [.button,.selected]:.button
            b.addAction(UIAction{[weak self] _ in self?.settingsTab=index;self?.rebuild()},for:.touchUpInside);tabs.addArrangedSubview(b)
        }
        tabs.heightAnchor.constraint(equalToConstant:30).isActive=true;outer.addArrangedSubview(tabs)
        let content=scrollColumn(in:outer)
        func label(_ title:String)->UILabel { let l=UILabel();l.text=title;l.textColor=ink;l.font = .systemFont(ofSize:13,weight:.medium);l.numberOfLines=0;return l }
        func slider(_ name:String,_ range:ClosedRange<Float>,_ current:Double,_ changed:@escaping(Double)->Void){
            let row=UIStackView();row.axis = .vertical;row.spacing=1
            let caption=label(name+"   "+String(format:"%.1f",current));let slide=UISlider();slide.minimumValue=range.lowerBound;slide.maximumValue=range.upperBound;slide.value=Float(current);slide.accessibilityLabel=name;slide.minimumTrackTintColor=hex(palette.accent)
            slide.addAction(UIAction{[weak self,weak slide] _ in guard let slide=slide else{return};caption.text=name+"   "+String(format:"%.1f",slide.value);changed(Double(slide.value));self?.queuePersist()},for:.valueChanged)
            row.addArrangedSubview(caption);row.addArrangedSubview(slide);content.addArrangedSubview(row)
        }
        func segment(_ name:String,_ labels:[String],_ index:Int,_ changed:@escaping(Int)->Void){
            content.addArrangedSubview(label(name));let control=UISegmentedControl(items:labels);control.selectedSegmentIndex=index
            control.addAction(UIAction{[weak self,weak control] _ in if let control=control{changed(control.selectedSegmentIndex);self?.refreshPreview()}},for:.valueChanged);content.addArrangedSubview(control)
        }
        switch settingsTab {
        case 0: break
        case 1:
            let viewport=surface.bounds.size
            let screenWidth=view.window?.windowScene?.coordinateSpace.bounds.width ?? viewport.width
            content.addArrangedSubview(label("Available keyboard width: \(Int(viewport.width)) pt · display: \(Int(screenWidth)) pt. iOS controls the outer keyboard container."))
            content.addArrangedSubview(actionButton("Reset keyboard dimensions"){[weak self] in self?.resetDimensions()})
            content.addArrangedSubview(actionButton("Reset all keys"){[weak self] in self?.resetKeys()})
            content.addArrangedSubview(actionButton("Reset keyboard and keys to standard"){[weak self] in self?.resetGeometry()})
            content.addArrangedSubview(actionButton("Reset all sizes and appearance"){[weak self] in self?.resetAllAppearanceAndSizes()})
            content.addArrangedSubview(label("Reset all restores the standard full-width layout on every display and the system-adaptive theme, without removing typing settings or saved items."))
            segment("One-handed layout",["Left","Full","Right"],oneHand==1 ? 0:(oneHand==2 ? 2:1)){[weak self] index in self?.oneHand=index==0 ? 1:(index==2 ? 2:0)}
            content.addArrangedSubview(label("One-handed mode applies to full keyboards. Use the arrow to restore full width."))
            slider("Key spacing (pt)",1...10,profile.gap){[weak self] in self?.profile.gap=$0}
            slider("Side margin (pt)",0...18,profile.horizontalInset){[weak self] in self?.profile.horizontalInset=$0}
            slider("Letter size (pt)",14...34,profile.font){[weak self] in self?.profile.font=$0}
            slider("Spacebar width (relative)",2...9,profile.space){[weak self] in self?.profile.space=$0}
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
            content.addArrangedSubview(actionButton("Reset appearance to system"){[weak self] in self?.resetAppearance()})
            segment("Appearance",["System","Light","Dark"],dark){[weak self] in
                guard let self=self else{return};self.dark=$0;self.persist();self.rebuild()
            }
            segment("Key lighting",["Off","Static RGB","RGB wave"],rgb){[weak self] in self?.rgb=$0;self?.persist();self?.rebuild()}
            if rgb==2 {slider("Wave speed (slow to fast)",0.1...1,speed){[weak self] in self?.speed=$0;self?.queuePersist()}}
            content.addArrangedSubview(label("Animated RGB pauses when hidden, in Low Power Mode or with Reduce Motion."))
            content.addArrangedSubview(label("Choose a theme · "+themeNames[min(max(theme,0),themeNames.count-1)]))
            let swatches:[UInt32]=[darkMode ? 0x636366:0xD8D8DC,0xE9EDF5,0x252832,0x22222A,0x244872,0x457C71,0x316F8D,0xA76B8B,0xAD5237,0x9D8441,0x717788]
            for offset in stride(from:0,to:themeNames.count,by:2) {
                let row=UIStackView();row.axis = .horizontal;row.spacing=5;row.distribution = .fillEqually
                for i in offset..<min(offset+2,themeNames.count) {
                    let b=actionButton((i==theme ? "✓ ":"")+themeNames[i]){[weak self] in guard let self=self else{return}
                        if i==0 {self.restoreStandardAppearance()}else{self.theme=i}
                        self.persist();self.rebuild()}
                    b.backgroundColor=hex(swatches[i]);b.setTitleColor(i==1 || (i==0 && !darkMode) ? .black:.white,for:.normal)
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
            segment("Globe behavior",["Tap only","Native"],nativeMenuEnabled ? 1:0){[weak self] in self?.nativeMenuEnabled=$0==1}
            content.addArrangedSubview(label("Native is the default. If holding the globe crashes on your iOS version, Tap only cycles the system keyboards without opening the menu."))
            segment("Auto-correction (English)",["Off","On"],autoCorrect ? 1:0){[weak self] in self?.autoCorrect=$0==1}
            content.addArrangedSubview(label("Conservative English corrections happen on Space. Backspace immediately restores the original word. Arabic suggestions never silently change dialect words."))
            segment("System text replacements",["Off","On"],textReplacement ? 1:0){[weak self] in self?.textReplacement=$0==1}
            segment("Smart quotes and dashes",["Off","On"],smartPunctuation ? 1:0){[weak self] in self?.smartPunctuation=$0==1}
            segment("Automatic capital letters",["Off","On"],autoCaps ? 1:0){[weak self] in self?.autoCaps=$0==1}
            segment("Double space for period",["Off","On"],doubleSpacePeriod ? 1:0){[weak self] in self?.doubleSpacePeriod=$0==1}
            segment("Haptics",["Off","On"],haptic ? 1:0){[weak self] in self?.haptic=$0==1;self?.persist()}
            segment("Arabic numbers",["123","١٢٣"],arabicDigits ? 1:0){[weak self] in self?.arabicDigits=$0==1}
            segment("Word suggestions",["Off","On"],suggestionsEnabled ? 1:0){[weak self] in self?.suggestionsEnabled=$0==1;self?.persist()}
            content.addArrangedSubview(label("Tap the globe for the next enabled keyboard, or hold it for the native iOS keyboard list. Hold Space, then slide horizontally for precise cursor movement. Use the app’s selection handles for wrapped lines. Drag from Shift to an English letter to type it in uppercase. Use the app’s text-selection handles to select text. Hold Delete to erase repeatedly. Swipe letters to type words."))
        }
    }
}
