import AppKit
import CoreGraphics

@main
struct GuestInput {
    static func main() {
        requireGuestSession()
        guard CGPreflightPostEventAccess() else {
            fail("Guest input access is unavailable. Review Accessibility permissions inside the guest.", code: 3)
        }

        let args = Array(CommandLine.arguments.dropFirst())
        let bounds = CGDisplayBounds(CGMainDisplayID())
        if args == ["check"] {
            print("Guest input access is available.")
            print("Guest display bounds:", bounds)
            return
        }
        let source = CGEventSource(stateID: .hidSystemState)
        if args == ["escape"] {
            requireTubiDeskActive()
            let escape: CGKeyCode = 53
            guard let down = CGEvent(keyboardEventSource: source, virtualKey: escape, keyDown: true),
                  let up = CGEvent(keyboardEventSource: source, virtualKey: escape, keyDown: false) else {
                fail("Could not create guest keyboard events.", code: 3)
            }
            down.flags = []
            up.flags = []
            down.post(tap: .cghidEventTap)
            usleep(50_000)
            up.post(tap: .cghidEventTap)
            usleep(50_000)
            return
        }

        guard args.count == 3, args[0] == "click",
              let x = Double(args[1]), let y = Double(args[2]), x.isFinite, y.isFinite else {
            fail("Usage: guest-input check | click X Y | escape", code: 2)
        }
        let point = CGPoint(x: x, y: y)
        requireTubiDeskActive()
        guard bounds.contains(point) else {
            fail("The pointer position must be within the guest display.", code: 3)
        }

        guard let move = CGEvent(mouseEventSource: source, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left),
              let down = CGEvent(mouseEventSource: source, mouseType: .leftMouseDown, mouseCursorPosition: point, mouseButton: .left),
              let up = CGEvent(mouseEventSource: source, mouseType: .leftMouseUp, mouseCursorPosition: point, mouseButton: .left) else {
            fail("Could not create guest mouse events.", code: 3)
        }
        move.post(tap: .cghidEventTap)
        usleep(160_000)
        down.post(tap: .cghidEventTap)
        usleep(50_000)
        up.post(tap: .cghidEventTap)
    }

    private static func requireTubiDeskActive() {
        guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier == tubiDeskBundle else {
            fail("Tubi Desk must be active in the guest.", code: 3)
        }
    }
}
