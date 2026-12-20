import XCTest
final class Probe:XCTestCase {
    func testNativeArabicAlternates() {
        continueAfterFailure=false
        let app=XCUIApplication()
        app.launch()
        let field=app.textFields["probe-editor"]
        XCTAssertTrue(field.waitForExistence(timeout:15),"APP: "+app.debugDescription)
        field.tap()
        let keyboard=app.keyboards.firstMatch
        // Dismiss system QuickPath introductory overlay before querying keys.
        sleep(2)
        let intro=app.buttons["Continue"]
        if intro.exists { intro.tap() }
        else {
            let first=keyboard.keys["ض"]
            if first.exists && !first.isHittable {
                app.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.949)).tap()
            }
        }
        sleep(1)
        XCTAssertTrue(keyboard.waitForExistence(timeout:15))
        if !keyboard.keys["ا"].exists {
            print("INITIAL KEYBOARD",keyboard.debugDescription)
            let globe=keyboard.keys.matching(NSPredicate(format:"label CONTAINS[c] %@ OR identifier CONTAINS[c] %@", "keyboard","globe")).firstMatch
            if globe.exists {globe.tap()}
        }
        XCTAssertTrue(keyboard.keys["ا"].waitForExistence(timeout:8),"Arabic keyboard missing: "+keyboard.debugDescription)
        print("ARABIC KEYBOARD",keyboard.debugDescription)
        let cases=Array("ضصثقفغعهخحجشسيبلاتنمكةءظطذدزروى").map(String.init)+["MARKS"]
        for (i,key) in cases.enumerated(){
            if i>0 {app.buttons["next-key"].tap()}
            // The visible app label identifies the key in the external recording.
            usleep(300_000)
            if key=="MARKS" {
                let mark=keyboard.keys.matching(NSPredicate(format:"label CONTAINS[c] %@ OR label CONTAINS[c] %@ OR label CONTAINS[c] %@", "diacritic","تشكيل","◌")).firstMatch
                if mark.exists {mark.press(forDuration:1.65)}
                else {
                    let space=keyboard.keys.matching(NSPredicate(format:"label == %@ OR label == %@ OR identifier == %@", "space","مسافة","Space")).firstMatch
                    if space.exists {
                        let f=space.frame, k=keyboard.frame
                        let p=CGPoint(x:(f.maxX+max(10,k.width*0.035)-k.minX)/k.width,y:(f.midY-k.minY)/k.height)
                        keyboard.coordinate(withNormalizedOffset:CGVector(dx:p.x,dy:p.y)).press(forDuration:1.65)
                    } else {print("MARKS KEY NOT FOUND")}
                }
            } else {
                let target=keyboard.keys[key]
                if target.exists { XCTAssertTrue(target.isHittable,"Key obstructed: "+key); target.press(forDuration:1.3)}
                else {print("KEY MISSING",key);sleep(1)}
            }
            usleep(250_000)
        }
    }
}
