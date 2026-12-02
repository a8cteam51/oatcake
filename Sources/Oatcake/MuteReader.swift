// Reads whether you're muted on the call from the calling app's own mute button (or Zoom's menu
// item), through the Accessibility API, as a screen reader would. Only labels that can be about
// nothing but your microphone count (MuteLabels); an app that has none says nothing, and nothing
// is left out of the recording for it. macOS asks you once to give Oatcake Accessibility access.

import AppKit
import ApplicationServices
import OatcakeCore

// Sendable by its lock: looks are made off the main thread, one at a time.
final class MuteReader: @unchecked Sendable {
    private let lock = NSLock()
    /// The button or menu item found to say so, per app: looked at again first next time, since a
    /// mute button usually stays the same element and only changes its label.
    private var found: [pid_t: AXUIElement] = [:]
    /// When each app was last searched without finding anything: a search isn't cheap, so an app
    /// that has nothing to find isn't searched on every look.
    private var searched: [pid_t: Date] = [:]
    /// Apps asked to show their web content to Accessibility (Chrome, Slack and other Chromium apps
    /// keep it hidden until a screen reader asks).
    private var opened = Set<pid_t>()

    static var hasAccess: Bool { AXIsProcessTrusted() }

    /// Asks macOS to show its Accessibility prompt for Oatcake (once; after that, System Settings).
    static func askForAccess() {
        // kAXTrustedCheckOptionPrompt's value, which Swift 6 won't read from a global.
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    static func openSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") { NSWorkspace.shared.open(url) }
    }

    /// Whether you're muted in the calling apps named (as CallDetector names them); nil when none of
    /// them says, or Oatcake has no Accessibility access.
    func state(apps: [String]) -> MuteState? {
        guard Self.hasAccess, !apps.isEmpty else { return nil }
        let running = NSWorkspace.shared.runningApplications.filter { app in
            app.activationPolicy == .regular && CallDetector.callingApp(app.bundleIdentifier ?? "").map(apps.contains) == true
        }
        lock.lock()
        defer { lock.unlock() }
        let pids = Set(running.map(\.processIdentifier))
        found = found.filter { pids.contains($0.key) }
        searched = searched.filter { pids.contains($0.key) }
        return MuteLabels.combined(running.map { read($0.processIdentifier) })
    }

    private func read(_ pid: pid_t) -> MuteState? {
        if let element = found[pid], let state = labelState(element) { return state }
        found[pid] = nil
        if let last = searched[pid], Date().timeIntervalSince(last) < 3 { return nil }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.25)
        if !opened.contains(pid) {
            AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
            opened.insert(pid)
        }
        guard let (element, state) = search(app) else {
            searched[pid] = Date()
            return nil
        }
        searched[pid] = nil
        found[pid] = element
        return state
    }

    /// Breadth first through the menu bar (Zoom's Meeting menu has Mute Audio), then the windows,
    /// up to a few thousand elements.
    private func search(_ app: AXUIElement) -> (AXUIElement, MuteState)? {
        var queue: [AXUIElement] = []
        if let bar: AXUIElement = attribute(app, kAXMenuBarAttribute) { queue.append(bar) }
        queue += (attribute(app, kAXWindowsAttribute) as [AXUIElement]?) ?? []
        var next = 0
        while next < queue.count, next < 6000 {
            let element = queue[next]
            next += 1
            if let state = labelState(element) { return (element, state) }
            queue += (attribute(element, kAXChildrenAttribute) as [AXUIElement]?) ?? []
        }
        return nil
    }

    private static let roles: Set<String> = [kAXButtonRole, kAXMenuItemRole, kAXCheckBoxRole, "AXToggle", kAXMenuButtonRole]

    /// What a button's or menu item's label says, if it's about your microphone.
    private func labelState(_ element: AXUIElement) -> MuteState? {
        guard let role: String = attribute(element, kAXRoleAttribute), Self.roles.contains(role) else { return nil }
        for name in [kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute] {
            if let label: String = attribute(element, name), let state = MuteLabels.state(label) { return state }
        }
        return nil
    }

    private func attribute<T>(_ element: AXUIElement, _ name: String) -> T? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value as? T
    }
}
