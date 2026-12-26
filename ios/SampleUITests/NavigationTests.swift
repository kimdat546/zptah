import UIKit
import XCTest

/// Taps through the sample app: tabs, a chat, the keyboard, sending, going back.
/// `TEST_RUNNER_ZPTAH_SHOTS=<folder>` also saves a picture of each step.
final class NavigationTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    private func launch(_ arguments: String...) {
        app.launchArguments = ["-hideSampleTag", "YES"] + arguments
        app.launch()
    }

    private func shot(_ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["ZPTAH_SHOTS"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
    }

    /// Taps a button of a sheet once the sheet has stopped moving: a tap on its way up can land on the button below.
    private func tapAtRest(_ element: XCUIElement) {
        XCTAssertTrue(element.waitForExistence(timeout: 5))
        var last = CGRect.null
        let still = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            defer { last = element.frame }
            return element.frame == last
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [still], timeout: 5), .completed)
        element.tap()
    }

    private func title(_ text: String) -> XCUIElement { app.staticTexts[text].firstMatch }

    /// iOS may offer to keep what was typed into a secret field, and its card takes the next tap.
    private func dismissSavePassword() {
        let later = app.buttons["Not Now"].firstMatch
        guard later.waitForExistence(timeout: 10) else { return }
        // A tap while the card is still coming up does nothing.
        for _ in 0..<3 where later.exists {
            Thread.sleep(forTimeInterval: 1)
            if later.exists { tapAtRest(later) }
        }
        XCTAssertTrue(later.waitForNonExistence(timeout: 5), "the offer to save the password is gone")
    }

    func testTheLoadingScreenSaysWhatItWaitsForAndGivesWayToHome() {
        launch("-screen", "launch", "-launchSeconds", "6", "-launchStatus", "Connecting to Studio Mac")
        let cover = app.descendants(matching: .any).matching(identifier: "launch-screen").firstMatch
        XCTAssertTrue(cover.waitForExistence(timeout: 5))
        XCTAssertEqual(cover.label, "zptah. Connecting to Studio Mac.")
        XCTAssertFalse(app.buttons["Sessions"].firstMatch.isHittable, "nothing behind it is tapped")
        let status = app.staticTexts["Connecting to Studio Mac"].firstMatch
        XCTAssertTrue(app.windows.firstMatch.frame.contains(status.frame), "the status is on the screen")
        shot("launch")
        XCTAssertTrue(cover.waitForNonExistence(timeout: 10))
        let tab = app.buttons["Sessions"].firstMatch
        let tappable = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in tab.isHittable }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [tappable], timeout: 5), .completed, "Home is in front")
        tab.tap()
        XCTAssertTrue(tab.isSelected)
    }

    // MARK: What a chat opens

    func testFilesNamedInAChatOpen() {
        launch("-screen", "chatFiles")
        let link = { (name: String) in self.app.links.matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch }
        XCTAssertTrue(link("README.md").waitForExistence(timeout: 5))
        XCTAssertFalse(link("console.log").exists, "code is no link")
        shot("files-chat")
        tapAtRest(link("README.md"))
        XCTAssertTrue(title("Storefront").waitForExistence(timeout: 5), "Markdown opens as it reads")
        shot("files-markdown")
        app.buttons["Back"].firstMatch.tap()
        tapAtRest(link("session.ts"))
        XCTAssertTrue(app.staticTexts["Wrap lines"].waitForExistence(timeout: 5) || app.switches["Wrap lines"].exists, "code opens as lines")
        shot("files-code")
        app.buttons["Back"].firstMatch.tap()
        for (name, words) in [("orders-2023.csv", "Too large to preview"), ("manual.pdf", "No preview for this file"), ("old-notes.md", "File not found")] {
            tapAtRest(link(name))
            XCTAssertTrue(title(words).waitForExistence(timeout: 5), words)
            shot("files-\(name)")
            app.buttons["Back"].firstMatch.tap()
        }
    }

    func testTheNotesAndStepsOfATurnOpenClosed() {
        launch("-screen", "turnWork")
        XCTAssertFalse(app.staticTexts["I will look at how the session is kept first."].waitForExistence(timeout: 1), "not in the chat")
        let work = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Worked for'")).firstMatch
        tapAtRest(work)
        XCTAssertTrue(app.staticTexts["I will look at how the session is kept first."].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Read token.ts"].exists, "closed at first")
        shot("work-closed")
        let phase = app.buttons["Read 3 files"].firstMatch
        XCTAssertEqual(phase.value as? String, "3 steps, collapsed")
        tapAtRest(phase)
        XCTAssertTrue(app.staticTexts["Read token.ts"].waitForExistence(timeout: 5))
        tapAtRest(app.buttons["Ran the tests, failed"].firstMatch)
        XCTAssertTrue(app.staticTexts["npm test -- login, failed"].waitForExistence(timeout: 5))
        shot("work-open")
    }

    func testControlIsAskedForAndGiven() {
        launch("-screen", "controlGranted", "-answerSeconds", "2")
        let ask = app.buttons["Request control"].firstMatch
        XCTAssertTrue(ask.waitForExistence(timeout: 5))
        shot("control-readonly")
        tapAtRest(ask)
        XCTAssertTrue(title("Confirm on Studio Mac").waitForExistence(timeout: 6))
        Thread.sleep(forTimeInterval: 1)
        shot("control-waiting")
        XCTAssertTrue(app.staticTexts["This phone has Control now"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Keep read only"].waitForNonExistence(timeout: 5), "the sheet is gone")
        XCTAssertFalse(app.buttons["Request control"].exists)
        shot("control-given")
    }

    func testControlThatIsNotGivenIsSaid() {
        launch("-screen", "controlRefused")
        tapAtRest(app.buttons["Request control"].firstMatch)
        XCTAssertTrue(title("Control was not given").waitForExistence(timeout: 12))
        shot("control-refused")
        tapAtRest(app.buttons["Keep read only"].firstMatch)
        XCTAssertTrue(app.buttons["Request control"].firstMatch.waitForExistence(timeout: 5), "it can be asked again")
    }

    func testAnOwnMessageHasItsActions() {
        launch("-screen", "ownMessages")
        let message = app.staticTexts["You, 9:40: Check the notes too. Pixel reacted 👀"].firstMatch
        XCTAssertTrue(message.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["You, via Chief, 9:50: Publish the notes at noon"].exists)
        shot("own-messages")
        message.press(forDuration: 1)
        XCTAssertTrue(app.buttons["Copy"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Mark unread"].exists)
        XCTAssertFalse(app.buttons["React 👍"].exists)
        shot("own-actions")
        tapAtRest(app.buttons["Reply"].firstMatch)
        XCTAssertTrue(app.buttons["Copy"].firstMatch.waitForNonExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 1)
        shot("own-reply")
    }

    func testADraftAndItsChatOutliveTheApp() {
        launch("-keepsWriting", "YES", "-startsFresh", "YES")
        tapAtRest(app.buttons["Sessions"].firstMatch)
        tapAtRest(app.buttons["Home"].firstMatch)
        tapAtRest(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Pixel'")).firstMatch)
        let box = app.descendants(matching: .any).matching(NSPredicate(format: "elementType IN {49, 52} ")).firstMatch
        XCTAssertTrue(box.waitForExistence(timeout: 5))
        tapAtRest(box)
        box.typeText("Half a sent")
        Thread.sleep(forTimeInterval: 1.5)
        app.terminate()
        launch("-keepsWriting", "YES")
        XCTAssertTrue(app.buttons["Send"].firstMatch.waitForExistence(timeout: 10), "in the chat again")
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "value == 'Half a sent'")).firstMatch.waitForExistence(timeout: 5))
        shot("draft-back")
    }

    func testRowsThatCannotOpenSayWhy() {
        launch("-screen", "settings", "-scenario", "offline")
        let cloud = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Cloud'")).firstMatch
        XCTAssertTrue(cloud.waitForExistence(timeout: 5))
        for _ in 0..<3 where !cloud.isHittable { app.swipeUp() }
        tapAtRest(cloud)
        XCTAssertTrue(title("Studio Mac is offline").waitForExistence(timeout: 5))
        XCTAssertFalse(title("Not here yet").exists)
        shot("cloud-offline")
        app.terminate()
        launch("-screen", "monoChanges")
        tapAtRest(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Changes'")).firstMatch)
        XCTAssertTrue(title("Not available here").waitForExistence(timeout: 5) || app.buttons["Git"].exists)
        XCTAssertFalse(title("Not here yet").exists)
        shot("mono-changes")
    }

    // MARK: Tabs

    func testTabsOpenTheirScreens() {
        launch()
        for (tab, row) in [("Sessions", "Working now"), ("Inbox", "Approvals"), ("Settings", "Vault"), ("Home", "Monos")] {
            app.buttons[tab].firstMatch.tap()
            let element = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", row)).firstMatch
            XCTAssertTrue(element.waitForExistence(timeout: 5), "\(tab) shows \(row)")
            XCTAssertTrue(element.isHittable, "\(tab) is in front")
        }
    }

    /// The model of a Mono: chosen, refused, tried again, confirmed.
    func testAModelChangeShowsThatItWaitsAndWhyItFailed() {
        launch("-screen", "s49", "-answers", "refuse,ok", "-answerSeconds", "6")
        let row = { (text: String) in self.app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", text)).firstMatch }
        tapAtRest(row("Model, "))
        let other = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Opus' AND isSelected == NO")).firstMatch
        tapAtRest(other)
        let waits = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Opus' AND label ENDSWITH 'waiting'")).firstMatch
        XCTAssertTrue(waits.waitForExistence(timeout: 2), "the touched row waits")
        XCTAssertTrue(waits.isSelected, "and shows the choice")
        shot("model-pending")
        XCTAssertTrue(app.staticTexts["Waiting for Studio Mac…"].waitForExistence(timeout: 5) || app.otherElements["change-waiting"].exists)
        shot("model-slow")
        let again = app.buttons["Try again"].firstMatch
        XCTAssertTrue(again.waitForExistence(timeout: 8))
        XCTAssertFalse(other.isSelected, "the old model is back")
        shot("model-refused")
        again.tap()
        XCTAssertTrue(waits.waitForExistence(timeout: 2))
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Model, ' AND label ENDSWITH 'waiting'")).firstMatch.waitForExistence(timeout: 3), "the row under the sheet waits too")
        shot("model-row-pending")
        let done = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in row("Model, ").label.hasPrefix("Model, Opus") && !row("Model, ").label.hasSuffix("waiting") }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [done], timeout: 10), .completed)
        shot("model-saved")
    }

    /// A switch, and a sheet that closes at the tap.
    func testASwitchAndAClosedSheetShowThatTheyWait() {
        launch("-screen", "s49", "-answers", "refuse", "-answerSeconds", "4")
        let peers = app.switches.matching(NSPredicate(format: "label BEGINSWITH 'Messages from other Monos'")).firstMatch
        XCTAssertTrue(peers.waitForExistence(timeout: 5))
        let was = peers.value as? String
        tapAtRest(peers)
        XCTAssertNotEqual(peers.value as? String, was, "it stands where it was put")
        shot("switch-pending")
        XCTAssertTrue(app.buttons["Try again"].firstMatch.waitForExistence(timeout: 8))
        XCTAssertEqual(peers.value as? String, was, "and goes back")
        shot("switch-refused")
        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Try again"].firstMatch.waitForNonExistence(timeout: 3))
    }

    func testTheServerIsWhatWasTyped() {
        launch("-screen", "s21-server")
        app.buttons["Server, zptah.app"].tap()
        let field = app.textFields["Web address"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        field.typeText("http://zptah.example.com")
        shot("server-sheet")
        app.buttons["Use"].tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Use an https'")).firstMatch.waitForExistence(timeout: 5))
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 24) + "zptah.example.com")
        app.buttons["Use"].tap()
        XCTAssertTrue(app.buttons["Server, zptah.example.com"].waitForExistence(timeout: 5))
    }

    func testContentScrollsBehindTheBars() {
        launch("-screen", "sessions")
        XCTAssertTrue(app.buttons["Sessions"].waitForExistence(timeout: 5))
        app.swipeUp(velocity: .slow)
        shot("step-scrolled-sessions")
        // The bar stays where it is and still answers.
        app.buttons["Home"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Home"].firstMatch.isSelected)
    }

    /// Whoever can allow a browser request in the chat has it all on screen there: the site, every line, the reason.
    func testABrowserCardShowsAllOfItNextToAllow() {
        launch("-screen", "browserCard")
        let allow = app.buttons["Allow once"].firstMatch
        XCTAssertTrue(allow.waitForExistence(timeout: 5))
        for text in ["File: customers-2026.csv", "Visible to everyone with the link", "Saving the draft lets you read it before it is published."] {
            let shown = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
            XCTAssertTrue(shown.exists && shown.isHittable, text)
            XCTAssertLessThanOrEqual(shown.frame.maxY, allow.frame.minY, "\(text) is above the button")
        }
        let head = app.buttons.matching(NSPredicate(format: "label CONTAINS 'shared/incoming/2026'")).firstMatch
        XCTAssertTrue(head.exists && head.isHittable)
        // One line of title and one of site are 44 points or less: the long site is wrapped, not cut.
        XCTAssertGreaterThan(head.frame.height, 50, "the whole site")
        shot("step-browser-card")
    }

    func testChatKeyboardSendAndBack() {
        launch()
        let pixel = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Pixel'")).firstMatch
        XCTAssertTrue(pixel.waitForExistence(timeout: 5))
        pixel.tap()
        let field = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Send a follow-up'")).firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Settings"].exists, "the tab bar is not on a chat")
        let resting = field.frame
        field.tap()
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        field.typeText("Thanks")
        XCTAssertLessThan(field.frame.maxY, keyboard.frame.minY, "the box is above the keyboard")
        XCTAssertLessThan(field.frame.minY, resting.minY)
        shot("step-keyboard")
        app.buttons["Send"].tap()
        XCTAssertTrue(app.staticTexts["You: Thanks"].waitForExistence(timeout: 5))
        shot("step-sent")
        app.buttons["Back"].tap()
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 5))
    }

    /// A copied screenshot can be pasted into the empty box, without iOS asking first.
    func testACopiedPictureIsPastedAsAnAttachment() {
        UIPasteboard.general.image = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 40)).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 40, height: 40))
        }
        launch("-screen", "chat")
        let field = app.textViews.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.press(forDuration: 1.2)
        let paste = app.menuItems["Paste"].firstMatch
        if !paste.waitForExistence(timeout: 3) { field.tap() }
        XCTAssertTrue(paste.waitForExistence(timeout: 5), "Paste is offered for a picture")
        shot("step-paste-menu")
        paste.tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Remove photo-'")).firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch.exists, "no permission is asked")
        shot("step-pasted")
    }

    /// The keyboard offers a copied picture above its keys.
    func testTheKeyboardsPasteSuggestionAttachesThePicture() {
        UIPasteboard.general.image = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 40)).image { context in
            UIColor.blue.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 40, height: 40))
        }
        launch("-screen", "chat")
        let field = app.textViews.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        // The suggestion is the system keyboard's, which the test cannot look into: it is tapped where it is drawn.
        Thread.sleep(forTimeInterval: 2)
        shot("step-offer")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.639)).tap()
        shot("step-suggestion")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Remove photo-'")).firstMatch.waitForExistence(timeout: 5))
    }

    func testAPictureIsLookedAtBeforeItIsSent() {
        launch("-screen", "pictures")
        let field = app.textViews.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        field.typeText("Look")
        let chip = app.buttons["Picture checkout.png"]
        XCTAssertTrue(app.buttons["Remove checkout.png"].exists, "its own button")
        shot("step-chips")
        chip.tap()
        let close = app.buttons["Close the preview"]
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        let picture = app.images["checkout.png"]
        XCTAssertTrue(picture.waitForExistence(timeout: 5))
        XCTAssertFalse(keyboard.exists)
        shot("step-preview")
        // Zoomed, a drag moves the picture and does not leave it.
        picture.pinch(withScale: 2.5, velocity: 2)
        shot("step-preview-zoomed")
        XCTAssertTrue((picture.value as? String)?.hasPrefix("Zoomed to") == true)
        app.swipeLeft()
        let shown = app.staticTexts["preview-title"]
        XCTAssertEqual(shown.label, "checkout.png")
        picture.doubleTap()
        app.swipeLeft()
        expectation(for: NSPredicate(format: "label == 'cart.png'"), evaluatedWith: shown)
        waitForExpectations(timeout: 5)
        app.swipeLeft()
        XCTAssertTrue(app.staticTexts["Can't show this picture"].waitForExistence(timeout: 5))
        XCTAssertEqual(shown.label, "broken.png")
        shot("step-preview-broken")
        close.tap()
        XCTAssertTrue(chip.waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, "Look", "the draft stays")
        XCTAssertTrue(app.buttons["Remove cart.png"].exists)
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5), "the keyboard comes back")

        chip.tap()
        let remove = app.buttons["Remove this picture"]
        XCTAssertTrue(remove.waitForExistence(timeout: 5))
        remove.tap()
        XCTAssertTrue(app.buttons["Picture cart.png"].waitForExistence(timeout: 5))
        XCTAssertFalse(chip.exists)
        XCTAssertFalse(close.exists, "back on the chat")
        XCTAssertEqual(field.value as? String, "Look")

        app.buttons["Remove cart.png"].tap()
        XCTAssertFalse(app.buttons["Picture cart.png"].waitForExistence(timeout: 1))
        XCTAssertFalse(close.exists, "removing on the chip opens nothing")
        app.staticTexts["error.log"].tap()
        XCTAssertFalse(close.waitForExistence(timeout: 2), "a file that is not a picture opens nothing")
    }

    func testTheImageScreenStillZooms() {
        launch("-screen", "s30")
        XCTAssertTrue(app.staticTexts["100%"].waitForExistence(timeout: 5))
        app.buttons["Zoom in"].tap()
        XCTAssertTrue(app.staticTexts["150%"].waitForExistence(timeout: 5))
        app.buttons["Fit"].tap()
        XCTAssertTrue(app.staticTexts["100%"].waitForExistence(timeout: 5))
    }

    func testTheBoxFollowsTheTextSize() {
        let field = large("chat").textViews.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        XCTAssertGreaterThan(field.frame.height, 66, "one line of the larger text")
        shot("step-large-box")
    }

    func testTheBoxGrowsWithItsLinesUpToSix() {
        launch("-screen", "chat")
        let field = app.textViews.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        let empty = field.frame.height
        XCTAssertEqual(empty, 52, accuracy: 2)
        field.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        field.typeText("one\ntwo\nthree")
        XCTAssertEqual(field.value as? String, "one\ntwo\nthree", "Return makes a new line")
        XCTAssertGreaterThan(field.frame.height, empty + 40)
        field.typeText("\n4\n5\n6")
        let six = field.frame.height
        field.typeText("\n7\n8")
        XCTAssertEqual(field.frame.height, six, accuracy: 1, "then it scrolls")
        XCTAssertLessThan(field.frame.maxY, app.keyboards.firstMatch.frame.minY)
        shot("step-six-lines")
    }

    func testSwipeFromTheEdgeGoesBack() {
        launch("-screen", "chat")
        XCTAssertTrue(app.buttons["Back"].waitForExistence(timeout: 5))
        let edge = app.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5))
        edge.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)))
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 5))
    }

    func testWordsNotSentStayWhenTheChatIsLeft() {
        launch()
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Pixel, Needs you'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        let field = app.textFields.firstMatch.exists ? app.textFields.firstMatch : app.textViews.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        app.typeText("half a thought")
        let edge = app.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.4))
        edge.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.4)))
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        let kept = app.descendants(matching: .any).matching(NSPredicate(format: "value == 'half a thought'")).firstMatch
        XCTAssertTrue(kept.waitForExistence(timeout: 5))
    }

    func testTheHeaderTakesTheNewNameAfterARename() {
        launch("-screen", "sessions")
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Checkout copy'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        let actions = app.buttons["Session actions"].firstMatch
        XCTAssertTrue(actions.waitForExistence(timeout: 5))
        actions.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        tapAtRest(app.buttons["Rename"].firstMatch)
        let name = app.textFields["Name"].firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        app.typeText(" two")
        tapAtRest(app.buttons["Save"].firstMatch)
        XCTAssertTrue(app.staticTexts["Checkout copy two"].firstMatch.waitForExistence(timeout: 5))
    }

    func testTheLargestTextKeepsPagesOnTheScreen() {
        continueAfterFailure = true
        for (screen, words) in [("s53", "Full command"), ("s05", "Ran a command"), ("s68", "Staged · 1")] {
            let app = large(screen)
            let text = app.staticTexts[words].firstMatch
            XCTAssertTrue(text.waitForExistence(timeout: 10), screen)
            XCTAssertGreaterThanOrEqual(text.frame.minX, 8, screen)
        }
        let bar = large("s36").staticTexts["Read only"].firstMatch
        XCTAssertTrue(bar.waitForExistence(timeout: 10))
        XCTAssertGreaterThan(bar.frame.width, 80, "one letter to a line")
        let sheet = large("s124")
        let cancel = sheet.buttons["Cancel"].firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 10))
        let title = sheet.staticTexts["Display name"].firstMatch
        XCTAssertGreaterThanOrEqual(title.frame.minY, cancel.frame.midY, "the title is beside Cancel, with no room for both")
    }

    private func large(_ screen: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-screen", screen, "-hideSampleTag", "YES", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"]
        app.launch()
        return app
    }

    func testTheChipsOfAnApprovalStayAboveTheCommand() {
        launch("-screen", "s53")
        let header = title("Full command"), chip = title("Cannot be undone")
        XCTAssertTrue(header.waitForExistence(timeout: 10))
        XCTAssertTrue(chip.exists)
        XCTAssertLessThanOrEqual(chip.frame.maxY, header.frame.minY, "the chip is drawn over the command")
    }

    func testAPageWithoutABottomBarIsNotDrawnOver() {
        let app = XCUIApplication()
        app.launchArguments = ["-screen", "s98", "-hideSampleTag", "YES"]
        app.launch()
        XCTAssertTrue(app.buttons["Back"].firstMatch.waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 1)
        XCTAssertGreaterThan(shades(of: XCUIScreen.main.screenshot().image, from: 0.15, to: 0.5), 3)
    }

    /// How many grey levels a band of the screen has: a page that is covered has one.
    private func shades(of image: UIImage, from: CGFloat, to: CGFloat) -> Int {
        guard let whole = image.cgImage else { return 0 }
        let band = CGRect(x: 0, y: CGFloat(whole.height) * from, width: CGFloat(whole.width), height: CGFloat(whole.height) * (to - from))
        let width = 100, height = 100
        var pixels = [UInt8](repeating: 0, count: width * height)
        guard let part = whole.cropping(to: band),
              let context = CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0) else { return 0 }
        context.draw(part, in: CGRect(x: 0, y: 0, width: width, height: height))
        return Set(pixels).count
    }

    /// On a short screen (iPhone SE) the page was pushed up by the keyboard and its header left the screen.
    func testTheHeaderStaysOnScreenWhileAnOwnAnswerIsTyped() {
        let app = XCUIApplication()
        app.launchArguments = ["-screen", "s56", "-hideSampleTag", "YES"]
        app.launch()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
        let back = app.buttons["Back"].firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        XCTAssertGreaterThanOrEqual(back.frame.minY, 20)
        XCTAssertGreaterThan(shades(of: XCUIScreen.main.screenshot().image, from: 0.15, to: 0.5), 3, "the page is drawn over")
    }

    func testOnesOwnAnswerCanBeTypedOnTheQuestionPage() {
        launch("-screen", "inbox")
        let question = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Which login flow'")).firstMatch
        XCTAssertTrue(question.waitForExistence(timeout: 5))
        app.swipeUp()
        question.tap()
        let field = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Your own answer'")).firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 1)
        field.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "the keyboard is up")
        Thread.sleep(forTimeInterval: 1)
        XCTAssertTrue(app.keyboards.firstMatch.exists, "and stays up")
        app.typeText("only the passkey one")
        let typed = app.descendants(matching: .any).matching(NSPredicate(format: "value == 'only the passkey one'")).firstMatch
        XCTAssertTrue(typed.waitForExistence(timeout: 5))
    }

    /// A payment can be denied here and never allowed.
    func testDenyInTheInbox() {
        launch("-screen", "inbox")
        let deny = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Deny'"))
        XCTAssertTrue(deny.firstMatch.waitForExistence(timeout: 5))
        let before = deny.count
        XCTAssertLessThan(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Allow once'")).count, before)
        deny.firstMatch.tap()
        let fewer = XCTNSPredicateExpectation(predicate: NSPredicate(format: "count == %d", before - 1), object: deny)
        XCTAssertEqual(XCTWaiter.wait(for: [fewer], timeout: 5), .completed)
    }

    func testVaultOpensAsksBeforeLosingTextAndHidesAValue() {
        launch("-screen", "settings")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Vault'")).firstMatch.tap()
        let add = app.buttons["Add an entry"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        add.tap()
        let value = app.secureTextFields["Value"]
        XCTAssertTrue(value.waitForExistence(timeout: 5))
        value.tap()
        value.typeText("not-real")
        app.buttons["Back"].firstMatch.tap()
        XCTAssertTrue(title("Leave without saving?").waitForExistence(timeout: 5))
        app.buttons["Leave"].tap()
        let entry = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Staging admin'")).firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 5))
        entry.tap()
        app.buttons["Reveal"].tap()
        tapAtRest(app.buttons["Continue with passkey"])
        XCTAssertTrue(title("example-value-not-real-123").waitForExistence(timeout: 5))
        // Out of sight and back: it is hidden again.
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(app.buttons["Reveal"].waitForExistence(timeout: 5))
        XCTAssertFalse(title("example-value-not-real-123").exists)
    }

    func testPushIsAskedAboutBeforeItHappens() {
        launch("-screen", "s68")
        let commit = app.buttons["Commit 1 file"]
        XCTAssertTrue(commit.waitForExistence(timeout: 5))
        commit.tap()
        let message = app.textFields.firstMatch.exists ? app.textFields.firstMatch : app.textViews.firstMatch
        XCTAssertTrue(message.waitForExistence(timeout: 5))
        message.tap()
        message.typeText("Refresh earlier")
        app.buttons["Commit and push"].tap()
        XCTAssertTrue(title("Push fix/login-timeout?").waitForExistence(timeout: 5))
        app.buttons["Cancel"].firstMatch.tap()
        XCTAssertTrue(commit.waitForExistence(timeout: 5))
    }

    /// A password changed on the computer may be typed into the note, so editing warns too.
    func testTheEditFormWarnsThatEveryMonoReadsTheNote() {
        launch("-screen", "settings")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Vault'")).firstMatch.tap()
        let entry = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Staging admin'")).firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 5))
        entry.tap()
        app.buttons["Edit"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Every Mono can read the note: never put a secret or a recovery code in it."].waitForExistence(timeout: 5))
    }

    /// The box draws dots, so what was stored is read back through Reveal.
    func testACorrectionInTheMiddleOfASecretStaysThere() {
        launch("-screen", "settings")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Vault'")).firstMatch.tap()
        let add = app.buttons["Add an entry"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        add.tap()
        let name = app.textFields.firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText("Caret")
        let value = app.secureTextFields["Value"]
        value.tap()
        value.typeText("abef")
        for _ in 0..<2 { value.typeKey(.leftArrow, modifierFlags: []) }
        value.typeText("cd")
        app.buttons["Add"].firstMatch.tap()
        let entry = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Caret'")).firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 5))
        entry.tap()
        dismissSavePassword()
        app.buttons["Reveal"].tap()
        tapAtRest(app.buttons["Continue with passkey"])
        XCTAssertTrue(title("abcdef").waitForExistence(timeout: 5), app.staticTexts.allElementsBoundByIndex.map(\.label).joined(separator: " | "))
    }

    /// A file of a cloned repository can hold any link: it shows where it goes first, and only web addresses open.
    func testLinksInAPreviewAreAskedAbout() {
        launch("-screen", "s66")
        let readme = app.buttons.matching(NSPredicate(format: "label CONTAINS 'README.md'")).firstMatch
        XCTAssertTrue(readme.waitForExistence(timeout: 5))
        readme.tap()
        let preview = app.buttons["Preview"]
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        preview.tap()
        let foreign = app.staticTexts["Run the setup"].firstMatch
        XCTAssertTrue(foreign.waitForExistence(timeout: 5))
        foreign.tap()
        XCTAssertFalse(title("Open this link?").waitForExistence(timeout: 2))
        XCTAssertEqual(app.state, .runningForeground)
        app.staticTexts["github.com"].firstMatch.tap()
        XCTAssertTrue(title("Open this link?").waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'elsewhere.example'")).firstMatch.exists)
    }

    func testThePullRequestLinkShowsItsAddressFirst() {
        launch("-screen", "s70")
        let open = app.buttons["Open pull request on the web"]
        XCTAssertTrue(open.waitForExistence(timeout: 5))
        open.tap()
        XCTAssertTrue(title("Open this link?").waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'git.example'")).firstMatch.exists)
        XCTAssertEqual(app.state, .runningForeground)
    }
}

/// The findings of the final review that only show in the pages themselves.
final class FinalReviewUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    private func launch(_ arguments: String...) {
        app.launchArguments = ["-hideSampleTag", "YES"] + arguments
        app.launch()
    }

    private func shot(_ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["ZPTAH_SHOTS"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
    }

    func testStopStaysOffUntilTheComputerHasReadItsInstances() {
        launch("-screen", "s207", "-cloudLoadingSeconds", "10")
        let stop = app.buttons["Stop instance"]
        XCTAssertTrue(stop.waitForExistence(timeout: 5))
        XCTAssertFalse(stop.isEnabled, "not before the computer has read them")
        XCTAssertTrue(app.staticTexts["Checking who shares it"].exists)
        shot("final-stop-checking")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "isEnabled == true"), object: stop)], timeout: 25), .completed)
        XCTAssertFalse(app.staticTexts["Checking who shares it"].exists)
        shot("s207")
    }

    func testTheCloudPageIsReadAgainOnReturn() {
        launch("-screen", "s73", "-cloudStopsElsewhere", "YES")
        XCTAssertTrue(app.staticTexts["Available"].firstMatch.waitForExistence(timeout: 5))
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(app.staticTexts["Available"].firstMatch.waitForNonExistence(timeout: 10))
    }

    func testHomeMakesAMonoAndSessionsStartsASession() {
        launch()
        let mono = app.buttons["New Mono"].firstMatch
        XCTAssertTrue(mono.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["New session"].firstMatch.exists)
        mono.tap()
        XCTAssertTrue(app.staticTexts["New Mono"].waitForExistence(timeout: 5))
        app.buttons["Back"].firstMatch.tap()
        app.buttons["Sessions"].firstMatch.tap()
        app.buttons["New session"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["New session"].waitForExistence(timeout: 5))
    }

    /// The Access row follows Full access while Edit Mono stays open.
    func testEditMonoShowsFullAccessWithoutBeingOpenedAgain() {
        launch("-screen", "s49")
        let access = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Access'")).firstMatch
        XCTAssertTrue(access.waitForExistence(timeout: 10))
        XCTAssertFalse(access.label.contains("Full access"))
        access.tap()
        app.buttons["Full access…"].tap()
        let confirm = app.buttons["Turn on Full access"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Access' AND label CONTAINS 'Full access'")).firstMatch.waitForExistence(timeout: 5))
        shot("edit-mono-full-access")
    }

    func testNewMonoOffersTheModelTheAccountAndTheAccess() {
        launch("-screen", "s41")
        let row = { (title: String) in self.app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch }
        XCTAssertTrue(row("Model").waitForExistence(timeout: 10))
        XCTAssertTrue(row("Model").label.contains("Computer default"))
        XCTAssertTrue(row("Account").label.contains("Computer default"))
        XCTAssertTrue(row("Access").label.contains("Auto"))
        row("Model").tap()
        Thread.sleep(forTimeInterval: 1) // the sheet slides up, and a tap on the way misses
        row("Opus 5.6").tap()
        XCTAssertTrue(row("Personal").waitForExistence(timeout: 5), "the accounts of the chosen model")
        row("Personal").tap()
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(row("Model").label.contains("Opus 5.6 · Low"))
        XCTAssertTrue(row("Account").label.contains("Personal"))
        row("Access").tap()
        app.buttons["Full access…"].tap()
        let use = app.buttons["Use Full access"]
        XCTAssertTrue(use.waitForExistence(timeout: 5))
        use.tap()
        XCTAssertTrue(app.staticTexts["Your passkey is asked after the Mono is made."].waitForExistence(timeout: 5))
        shot("new-mono-settings")
    }

    func testAStartWithALostAnswerIsStillThereAfterLeavingThePage() {
        launch("-screen", "s60", "-startLost", "YES")
        let box = app.textViews.firstMatch.exists ? app.textViews.firstMatch : app.textFields.firstMatch
        XCTAssertTrue(box.waitForExistence(timeout: 5))
        box.tap()
        box.typeText(" test")
        let typed = box.value as? String
        XCTAssertNotNil(typed)
        app.buttons["Send"].tap()
        let banner = app.staticTexts["Not known whether it started"]
        XCTAssertTrue(banner.waitForExistence(timeout: 5))
        shot("final-start-lost")
        app.buttons["Back"].firstMatch.tap()
        XCTAssertTrue(banner.waitForNonExistence(timeout: 5))
        app.buttons["Sessions"].firstMatch.tap()
        app.buttons["New session"].firstMatch.tap()
        XCTAssertTrue(banner.waitForExistence(timeout: 5))
        let again = app.textViews.firstMatch.exists ? app.textViews.firstMatch : app.textFields.firstMatch
        XCTAssertEqual(again.value as? String, typed)
        again.tap()
        again.typeText(" now")
        app.buttons["Send"].tap()
        XCTAssertTrue(app.buttons["Start anyway"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["See sessions"].firstMatch.exists)
        shot("final-start-second")
    }
}
