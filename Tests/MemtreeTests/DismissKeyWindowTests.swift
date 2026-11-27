import AppKit
import XCTest
@testable import MemtreeCore

@MainActor
final class DismissKeyWindowTests: XCTestCase {
    func testEscapeClosesWhileATextViewIsInstalled() {
        let window = sampleWindow()
        let probe = CloseProbe()
        window.delegate = probe
        window.sendEvent(keyDown(window: window, keyCode: PanelCloseCommand.escapeKeyCode, characters: "ㄱ"))
        XCTAssertTrue(probe.closed)
    }

    func testCommandWClosesWhileATextViewIsInstalled() {
        let window = sampleWindow()
        let probe = CloseProbe()
        window.delegate = probe
        let handled = window.performKeyEquivalent(with:
            keyDown(window: window, keyCode: PanelCloseCommand.ansiW, characters: "ㅈ", command: true)
        )
        XCTAssertTrue(handled)
        XCTAssertTrue(probe.closed)
    }

    func testOtherKeysStayWithTheTextView() {
        let window = sampleWindow()
        let probe = CloseProbe()
        window.delegate = probe
        window.sendEvent(keyDown(window: window, keyCode: 0, characters: "a"))
        XCTAssertFalse(window.performKeyEquivalent(with: keyDown(window: window, keyCode: 0x0D, characters: "w")))
        XCTAssertFalse(probe.closed)
    }

    private func sampleWindow() -> DismissKeyWindow {
        let window = DismissKeyWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 200),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: true
        )
        window.isReleasedWhenClosed = false
        let scroll = NSTextView.scrollableTextView()
        let text = scroll.documentView as! NSTextView
        text.isEditable = false
        text.isSelectable = true
        text.string = "sample output"
        window.contentView = scroll
        return window
    }

    private func keyDown(
        window: NSWindow,
        keyCode: UInt16,
        characters: String,
        command: Bool = false
    ) -> NSEvent {
        let event = NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: command ? .command : [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            characters: characters,
            charactersIgnoringModifiers: characters,
            isARepeat: false,
            keyCode: keyCode
        )
        return event!
    }
}

private final class CloseProbe: NSObject, NSWindowDelegate {
    var closed = false

    func windowWillClose(_ notification: Notification) {
        closed = true
    }
}
