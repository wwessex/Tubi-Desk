import AppKit
import ApplicationServices

private let securityAgent = "com.apple.SecurityAgent"
private let textAttributes = [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute]

private func attribute(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success else { return nil }
    return value
}

private func children(_ element: AXUIElement) -> [AXUIElement] {
    attribute(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
}

private func name(_ element: AXUIElement, _ key: String) -> String {
    let text = attribute(element, key) as? String ?? ""
    return String(text.replacingOccurrences(of: "\n", with: " ").prefix(350))
}

private func find(_ element: AXUIElement, depth: Int = 0, matching: (AXUIElement) -> Bool) -> AXUIElement? {
    guard depth <= 25 else { return nil }
    if matching(element) { return element }
    for child in children(element) {
        if let match = find(child, depth: depth + 1, matching: matching) { return match }
    }
    return nil
}

private func control(_ root: AXUIElement, role: String, label: String) -> AXUIElement? {
    find(root) { element in
        name(element, kAXRoleAttribute) == role && textAttributes.contains { name(element, $0) == label }
    }
}

private func dump(_ element: AXUIElement, promptOnly: Bool = false, depth: Int = 0, count: inout Int) {
    guard depth <= 22, count < 750 else { return }
    count += 1
    let role = name(element, kAXRoleAttribute)
    if promptOnly && role == "AXButton" && name(element, kAXTitleAttribute) == "Deny" {
        print("AXButton | Deny")
    } else if !promptOnly || role == "AXStaticText" || role == "AXWindow" {
        let fields = [role] + textAttributes.map { name(element, $0) }
        print(String(repeating: " ", count: depth) + fields.filter { !$0.isEmpty }.joined(separator: " | "))
    }
    for child in children(element) {
        dump(child, promptOnly: promptOnly, depth: depth + 1, count: &count)
    }
}

private func checked(_ result: AXError, action: String) {
    print(action, result.rawValue)
    guard result == .success else { fail("Accessibility action failed.", code: 7) }
}

private func point(_ element: AXUIElement) {
    var position = CGPoint.zero
    var size = CGSize.zero
    guard let rawPosition = attribute(element, kAXPositionAttribute), CFGetTypeID(rawPosition) == AXValueGetTypeID(),
          let rawSize = attribute(element, kAXSizeAttribute), CFGetTypeID(rawSize) == AXValueGetTypeID(),
          AXValueGetValue(rawPosition as! AXValue, .cgPoint, &position),
          AXValueGetValue(rawSize as! AXValue, .cgSize, &size) else {
        fail("The control does not have a position in the guest.", code: 6)
    }
    print(Int(position.x + size.width / 2), Int(position.y + size.height / 2))
}

private func browserPage() {
    let workspace = NSWorkspace.shared
    guard let https = URL(string: "https://github.com"),
          let applicationURL = workspace.urlForApplication(toOpen: https),
          let browserID = Bundle(url: applicationURL)?.bundleIdentifier,
          let browser = workspace.frontmostApplication, browser.bundleIdentifier == browserID else {
        fail("The guest’s default browser is not in the foreground.", code: 4)
    }
    let root = AXUIElementCreateApplication(browser.processIdentifier)
    guard let raw = attribute(root, kAXFocusedWindowAttribute), CFGetTypeID(raw) == AXUIElementGetTypeID(),
          let page = find(raw as! AXUIElement, matching: {
              name($0, kAXRoleAttribute) == "AXWebArea" && attribute($0, kAXURLAttribute) != nil
          }),
          let value = attribute(page, kAXURLAttribute),
          let url = (value as? URL)?.absoluteString ?? (value as? String) else {
        fail("The focused guest browser page has no accessible URL.", code: 6)
    }
    print(browser.localizedName ?? browserID)
    print(url)
}

@main
struct GuestAccessibility {
    static func main() {
        requireGuestSession()
        guard AXIsProcessTrusted() else {
            fail("Guest accessibility access is unavailable. Review Accessibility permissions inside the guest.", code: 3)
        }

        let args = Array(CommandLine.arguments.dropFirst())
        if args == ["check"] {
            print("Guest accessibility access is available.")
            return
        }
        if args == ["front"] {
            print(NSWorkspace.shared.frontmostApplication?.localizedName ?? "")
            return
        }
        if args == ["browser-page"] {
            browserPage()
            return
        }
        guard args.count >= 2, [tubiDeskBundle, securityAgent].contains(args[1]) else {
            fail("Supply an accessibility command for Tubi Desk or its guest Keychain prompt.", code: 2)
        }
        let bundle = args[1]
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: bundle)
        guard !apps.isEmpty else { fail("Target app is not running.", code: 4) }
        guard apps.count == 1 else { fail("More than one target app is running.", code: 3) }
        let app = apps[0]
        let root = AXUIElementCreateApplication(app.processIdentifier)
        var count = 0

        if bundle == securityAgent {
            if args.count == 2, args[0] == "dump" {
                for window in attribute(root, kAXWindowsAttribute) as? [AXUIElement] ?? [] {
                    dump(window, promptOnly: true, count: &count)
                }
                return
            }
            // A ratings token is unnecessary for the smoke test.
            let knownPrompt = find(root) { element in
                name(element, kAXRoleAttribute) == "AXStaticText"
                    && textAttributes.contains { name(element, $0).contains(tubiDeskBundle + ".tmdb") }
            }
            guard args == ["press", securityAgent, "AXButton", "Deny"],
                  knownPrompt != nil, let deny = control(root, role: "AXButton", label: "Deny") else {
                fail("The only supported SecurityAgent action is declining the Tubi Desk ratings prompt.", code: 2)
            }
            checked(AXUIElementPerformAction(deny, kAXPressAction as CFString), action: "AXPress")
            return
        }

        switch args[0] {
        case "quit" where args.count == 2:
            guard app.terminate() else { fail("Tubi Desk rejected the quit request.", code: 3) }
        case "dump" where args.count == 2:
            for window in attribute(root, kAXWindowsAttribute) as? [AXUIElement] ?? [] {
                dump(window, count: &count)
            }
        case "web-url" where args.count == 2:
            guard let web = find(root, matching: { name($0, kAXRoleAttribute) == "AXWebArea" && attribute($0, kAXURLAttribute) != nil }),
                  let url = attribute(web, kAXURLAttribute) as? URL, url.host == "tubitv.com" else {
                fail("Tubi’s web page is unavailable.", code: 6)
            }
            print(url.absoluteString)
        case "menu" where args.count == 2 || args.count == 3:
            guard let raw = attribute(root, kAXMenuBarAttribute), CFGetTypeID(raw) == AXUIElementGetTypeID() else {
                fail("The Tubi Desk menu bar is unavailable.", code: 6)
            }
            let menu = raw as! AXUIElement
            if args.count == 2 {
                dump(menu, count: &count)
            } else {
                guard let item = control(menu, role: "AXMenuItem", label: args[2]) else {
                    fail("The requested menu item is unavailable.", code: 6)
                }
                print("Menu item enabled", (attribute(item, kAXEnabledAttribute) as? Bool) == true ? 1 : 0)
                checked(AXUIElementPerformAction(item, kAXPressAction as CFString), action: "Menu press")
            }
        case "select-row" where args.count == 3:
            guard let outline = control(root, role: "AXOutline", label: "Sidebar") else {
                fail("The Tubi Desk sidebar is unavailable.", code: 6)
            }
            let rows = attribute(outline, kAXRowsAttribute) as? [AXUIElement] ?? children(outline)
            guard let row = rows.first(where: { control($0, role: "AXStaticText", label: args[2]) != nil }) else {
                fail("The requested sidebar row is unavailable.", code: 6)
            }
            let result = AXUIElementSetAttributeValue(outline, kAXSelectedRowsAttribute as CFString, [row] as CFArray)
            let selected = result == .success ? result : AXUIElementSetAttributeValue(row, kAXSelectedAttribute as CFString, kCFBooleanTrue)
            checked(selected, action: "AXSelectRow")
        case "press-submenu-item" where args.count == 4:
            guard let parent = control(root, role: "AXMenuItem", label: args[2]),
                  let item = control(parent, role: "AXMenuItem", label: args[3]) else {
                fail("The requested Tubi Desk submenu item is unavailable.", code: 6)
            }
            checked(AXUIElementPerformAction(item, kAXPressAction as CFString), action: "Submenu press")
        case "press", "point", "set", "value":
            guard args.count == (args[0] == "set" ? 5 : 4),
                  let element = control(root, role: args[2], label: args[3]) else {
                fail("The requested Tubi Desk control is unavailable.", code: 6)
            }
            switch args[0] {
            case "press":
                checked(AXUIElementPerformAction(element, kAXPressAction as CFString), action: "AXPress")
            case "set":
                guard args[2] == "AXTextField" else { fail("Only text fields can be set.", code: 2) }
                checked(AXUIElementSetAttributeValue(element, kAXValueAttribute as CFString, args[4] as CFString), action: "AXSetValue")
            case "value":
                guard let value = attribute(element, kAXValueAttribute) else { fail("The control has no value.", code: 6) }
                print(value)
            default:
                point(element)
            }
        default:
            fail("Unknown Tubi Desk accessibility command.", code: 2)
        }
    }
}
