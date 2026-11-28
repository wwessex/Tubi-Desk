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
        guard args.count == 3, args[0] == "click",
              let x = Double(args[1]), let y = Double(args[2]), x.isFinite, y.isFinite else {
            fail("Usage: guest-input check | click X Y", code: 2)
        }
        let point = CGPoint(x: x, y: y)
        guard bounds.contains(point), NSWorkspace.shared.frontmostApplication?.bundleIdentifier == tubiDeskBundle else {
            fail("The click must be within the guest display with Tubi Desk active.", code: 3)
        }

        let source = CGEventSource(stateID: .hidSystemState)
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
}
