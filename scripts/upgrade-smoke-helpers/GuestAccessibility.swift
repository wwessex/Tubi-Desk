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

private func defaultBrowserID() -> String? {
    guard let https = URL(string: "https://github.com"),
          let applicationURL = NSWorkspace.shared.urlForApplication(toOpen: https) else { return nil }
    return Bundle(url: applicationURL)?.bundleIdentifier
}

private func focusedWindow(of app: AXUIElement) -> AXUIElement? {
    guard let raw = attribute(app, kAXFocusedWindowAttribute), CFGetTypeID(raw) == AXUIElementGetTypeID() else {
        return nil
    }
    return (raw as! AXUIElement)
}

private func accessibleURL(_ element: AXUIElement) -> String? {
    let value = attribute(element, kAXURLAttribute)
    return (value as? URL)?.absoluteString ?? (value as? String)
}

private func webPageURL(in window: AXUIElement) -> String? {
    find(window) { name($0, kAXRoleAttribute) == "AXWebArea" && accessibleURL($0) != nil }
        .flatMap(accessibleURL)
}

private func browserPage() {
    guard let browserID = defaultBrowserID(),
          let browser = NSWorkspace.shared.frontmostApplication, browser.bundleIdentifier == browserID else {
        fail("The guest’s default browser is not in the foreground.", code: 4)
    }
    let root = AXUIElementCreateApplication(browser.processIdentifier)
    guard let window = focusedWindow(of: root), let url = webPageURL(in: window) else {
        fail("The focused guest browser page has no accessible URL.", code: 6)
    }
    print(browser.localizedName ?? browserID)
    print(url)
}

private struct SafariDiagnostics: Encodable {
    let selectedURL: String?
    let expectedReleaseInAnotherTab: Bool?
    let matchSource: String?
    let tabCount: Int?
}

private func safariTabs(in element: AXUIElement, depth: Int = 0) -> [AXUIElement] {
    guard depth <= 15 else { return [] }
    let role = name(element, kAXRoleAttribute)
    if role == "AXWebArea" { return [] }
    if role == "AXRadioButton", name(element, kAXIdentifierAttribute).hasPrefix("TabBarTab?") {
        return [element]
    }
    return children(element).flatMap { safariTabs(in: $0, depth: depth + 1) }
}

private func activeSafariWindow() -> (NSRunningApplication, AXUIElement) {
    let safariID = "com.apple.Safari"
    guard defaultBrowserID() == safariID,
          let safari = NSWorkspace.shared.frontmostApplication, safari.bundleIdentifier == safariID,
          let window = focusedWindow(of: AXUIElementCreateApplication(safari.processIdentifier)) else {
        fail("Safari must be the active default browser in the guest.", code: 4)
    }
    return (safari, window)
}

private func selectSafariReleasesTab() {
    let (_, window) = activeSafariWindow()
    let releasesURL = "https://github.com/wwessex/Tubi-Desk/releases"
    if safariAddress(in: window) == releasesURL { return }

    for tab in safariTabs(in: window) {
        let title = name(tab, kAXTitleAttribute)
        let matchesTitle = title == "Releases · wwessex/Tubi-Desk · GitHub" || title == "wwessex/Tubi-Desk · GitHub"
        guard accessibleURL(tab).map({ $0 == releasesURL }) ?? matchesTitle else { continue }
        _ = AXUIElementPerformAction(tab, kAXPressAction as CFString)
        // Safari can use the same title for the repository home and releases list.
        for _ in 0..<5 {
            if safariAddress(in: window) == releasesURL { return }
            Thread.sleep(forTimeInterval: 0.05)
        }
    }
    fail("Could not select the Tubi Desk releases list in Safari’s active window.", code: 6)
}

private func checkedReleaseURL(_ expectedURL: String) -> URL {
    guard let release = URL(string: expectedURL), release.scheme == "https", release.host == "github.com",
          release.pathComponents.dropLast() == ["/", "wwessex", "Tubi-Desk", "releases", "tag"] else {
        fail("Supply the expected Tubi Desk release URL.", code: 2)
    }
    return release
}

private func releaseTabMatch(_ tab: AXUIElement, release: URL) -> String? {
    if let url = accessibleURL(tab) {
        return url == release.absoluteString ? "tabURL" : nil
    }
    // Safari can expose either the short tag or the full release title without a URL.
    let title = name(tab, kAXTitleAttribute)
    let tagTitle = "\(release.lastPathComponent) · wwessex/Tubi-Desk · GitHub"
    return title == tagTitle || title == "Release Tubi Desk \(tagTitle)" ? "tabTitle" : nil
}

private func safariAddress(in window: AXUIElement) -> String? {
    find(window) { name($0, kAXIdentifierAttribute) == "WEB_BROWSER_ADDRESS_AND_SEARCH_FIELD" }
        .flatMap { attribute($0, kAXValueAttribute) as? String }
}

private func selectSafariReleaseTab(expectedURL: String) {
    let release = checkedReleaseURL(expectedURL)
    let (_, window) = activeSafariWindow()
    let matches = safariTabs(in: window).filter { releaseTabMatch($0, release: release) != nil }
    guard matches.count == 1, let tab = matches.first else {
        fail("Expected exactly one matching release tab in Safari’s active window.", code: 6)
    }
    checked(AXUIElementPerformAction(tab, kAXPressAction as CFString), action: "Safari release tab press")
}

private func closeSafariReleaseTab(expectedURL: String) {
    let release = checkedReleaseURL(expectedURL)
    let (safari, window) = activeSafariWindow()
    guard safariAddress(in: window) == release.absoluteString,
          webPageURL(in: window) == release.absoluteString,
          safariTabs(in: window).count > 1 else {
        fail("Select the exact test release in a Safari window with multiple tabs before closing it.", code: 6)
    }
    let app = AXUIElementCreateApplication(safari.processIdentifier)
    guard let raw = attribute(app, kAXMenuBarAttribute), CFGetTypeID(raw) == AXUIElementGetTypeID(),
          let item = control(raw as! AXUIElement, role: "AXMenuItem", label: "Close Tab"),
          attribute(item, kAXEnabledAttribute) as? Bool == true else {
        fail("Safari’s Close Tab menu item is unavailable.", code: 6)
    }
    checked(AXUIElementPerformAction(item, kAXPressAction as CFString), action: "Safari close tab")
}

private func safariDiagnostics(expectedURL: String) throws {
    let release = checkedReleaseURL(expectedURL)

    let safariID = "com.apple.Safari"
    guard defaultBrowserID() == safariID,
          let safari = NSRunningApplication.runningApplications(withBundleIdentifier: safariID).first else {
        fail("The guest’s default browser is not a running Safari instance.", code: 4)
    }
    let root = AXUIElementCreateApplication(safari.processIdentifier)
    AXUIElementSetMessagingTimeout(root, 0.5)
    guard let window = focusedWindow(of: root) else {
        fail("Safari has no accessible selected window.", code: 6)
    }

    let selectedURL = safariAddress(in: window)
    let windows = attribute(root, kAXWindowsAttribute) as? [AXUIElement]
    var count = 0
    var complete = windows?.count == 1
    var matchSource: String?
    for candidate in windows ?? [window] {
        for tab in safariTabs(in: candidate) {
            guard let selected = attribute(tab, kAXValueAttribute) as? NSNumber else {
                complete = false
                continue
            }
            count += 1
            guard !selected.boolValue || !CFEqual(candidate, window) else { continue }
            if let match = releaseTabMatch(tab, release: release), matchSource != "tabURL" {
                matchSource = match
            }
        }
    }
    let diagnostics = SafariDiagnostics(
        selectedURL: selectedURL,
        expectedReleaseInAnotherTab: count > 0 ? matchSource != nil : nil,
        matchSource: matchSource,
        tabCount: complete && count > 0 ? count : nil
    )
    print(String(decoding: try JSONEncoder().encode(diagnostics), as: UTF8.self))
}

@main
struct GuestAccessibility {
    static func main() throws {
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
        if args.count == 2, args[0] == "safari-diagnostics" {
            try safariDiagnostics(expectedURL: args[1])
            return
        }
        if args == ["safari-select-releases-tab"] {
            selectSafariReleasesTab()
            return
        }
        if args.count == 2, args[0] == "safari-select-release-tab" {
            selectSafariReleaseTab(expectedURL: args[1])
            return
        }
        if args.count == 2, args[0] == "safari-close-release-tab" {
            closeSafariReleaseTab(expectedURL: args[1])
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
