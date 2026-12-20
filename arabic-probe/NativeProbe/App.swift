import UIKit
@main
final class App: UIResponder, UIApplicationDelegate {
    var window:UIWindow?
    func application(_ application:UIApplication,didFinishLaunchingWithOptions launchOptions:[UIApplication.LaunchOptionsKey:Any]?=nil)->Bool {
        let win=UIWindow(frame:UIScreen.main.bounds)
        let vc=ProbeViewController();win.rootViewController=vc;win.makeKeyAndVisible();window=win
        return true
    }
}
final class ProbeViewController:UIViewController {
    let cases=Array("ضصثقفغعهخحجشسيبلاتنمكةءظطذدزروى").map(String.init)+["MARKS"]
    let status=UILabel()
    let editor=UITextView()
    var index=0
    override func viewDidLoad(){
        super.viewDidLoad();view.backgroundColor = .systemBackground
        status.font = .systemFont(ofSize:30,weight:.bold);status.textAlignment = .center
        status.accessibilityIdentifier="probe-status"
        let next=UIButton(type:.system);next.setTitle("Next key",for:.normal);next.accessibilityIdentifier="next-key"
        next.addAction(UIAction{[weak self] _ in self?.advance()},for:.touchUpInside)
        editor.font = .systemFont(ofSize:26);editor.backgroundColor = .secondarySystemBackground
        editor.accessibilityIdentifier="probe-editor";editor.autocorrectionType = .no
        editor.autocapitalizationType = .none;editor.spellCheckingType = .no
        let stack=UIStackView(arrangedSubviews:[status,next,editor])
        stack.axis = .vertical;stack.spacing=8;stack.translatesAutoresizingMaskIntoConstraints=false
        view.addSubview(stack)
        NSLayoutConstraint.activate([stack.topAnchor.constraint(equalTo:view.safeAreaLayoutGuide.topAnchor,constant:12),stack.leadingAnchor.constraint(equalTo:view.safeAreaLayoutGuide.leadingAnchor,constant:12),stack.trailingAnchor.constraint(equalTo:view.safeAreaLayoutGuide.trailingAnchor,constant:-12),editor.heightAnchor.constraint(equalToConstant:100)])
        update()
    }
    override func viewDidAppear(_ animated:Bool){super.viewDidAppear(animated);editor.becomeFirstResponder()}
    func advance(){index=min(index+1,cases.count-1);editor.text="";update();editor.becomeFirstResponder()}
    func update(){status.text=String(format:"%02d",index+1)+" · "+cases[index]}
}
