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

    func testOpeningDoesNotFocusAControl() {
        let window = DismissKeyWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 200),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: true
        )
        window.isReleasedWhenClosed = false
        let probe = CloseProbe()
        window.delegate = probe
        let button = NSButton(title: "Parent (1)", target: nil, action: nil)
        button.isBordered = false
        button.frame = NSRect(x: 20, y: 40, width: 180, height: 24)
        let field = NSTextField(labelWithString: "/tmp/process")
        field.isSelectable = true
        field.frame = NSRect(x: 20, y: 80, width: 220, height: 20)
        window.contentView?.addSubview(button)
        window.contentView?.addSubview(field)
        window.initialFirstResponder = button
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()

        XCTAssertFalse(window.initialFirstResponder is NSButton)
        XCTAssertFalse(window.initialFirstResponder is NSTextField)
        XCTAssertFalse(window.firstResponder is NSButton)
        XCTAssertFalse(window.firstResponder is NSTextField)

        window.sendEvent(keyDown(window: window, keyCode: PanelCloseCommand.escapeKeyCode, characters: "ㄱ"))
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
