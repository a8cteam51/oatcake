// The window work for Scripts/screenshots.sh, through the Accessibility API and never by bringing
// a copy to the front: finding the copy's process, waiting for its window, sizing it and choosing a
// row in it. Built by that script with swiftc.
//
//   screenshot-helper check
//   screenshot-helper running <bundle id>              every process with that bundle ID, wherever its app is
//   screenshot-helper pids <bundle id> <app>           every copy of <app> running, by process ID
//   screenshot-helper pid <bundle id> <app> <seconds>  waits for <app> to start, and says its process ID
//   screenshot-helper window <pid> <id> <width> <height> <seconds>
//                                                      waits for the window with that identifier (the id of
//                                                      its scene: "main" for Oatcake's), sizes it, and says
//                                                      its number
//   screenshot-helper select <pid> <id> <text> <seconds>
//                                                      chooses the sidebar row that shows <text>
//   screenshot-helper front <pid>                      exits 1 if that process is the one in front

import AppKit
import ApplicationServices

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("\(message)\n".utf8))
    exit(1)
}

/// Asks `body` until it answers or `seconds` have gone, turning the run loop between, which keeps
/// what AppKit knows about other apps up to date.
func waitFor<T>(_ seconds: Double, _ body: () -> T?) -> T? {
    let end = Date().addingTimeInterval(seconds)
    while true {
        if let value = body() { return value }
        if Date() >= end { return nil }
        RunLoop.current.run(until: Date().addingTimeInterval(0.25))
    }
}

func attribute(_ element: AXUIElement, _ name: String) -> AnyObject? {
    var value: AnyObject?
    return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
}

func children(_ element: AXUIElement) -> [AXUIElement] { (attribute(element, kAXChildrenAttribute) as? [AXUIElement]) ?? [] }
func role(_ element: AXUIElement) -> String { (attribute(element, kAXRoleAttribute) as? String) ?? "" }

/// The parent of a process, from the kernel.
func parent(of pid: pid_t) -> pid_t? {
    var info = kinfo_proc()
    var size = MemoryLayout<kinfo_proc>.stride
    var name: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
    guard sysctl(&name, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
    return info.kp_eproc.e_ppid
}

/// Each process running `app`'s own program that macOS knows by `bundleID`, and that launchd started
/// (as `open` does): not one of its helpers, which run the same program as its children, and not
/// another copy of Oatcake, which has another path or bundle ID.
func copies(of bundleID: String, at app: String) -> [pid_t] {
    let program = URL(fileURLWithPath: app).resolvingSymlinksInPath().appendingPathComponent("Contents/MacOS/Oatcake").path
    var pids = [pid_t](repeating: 0, count: 8192)
    let count = Int(proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size)))
    return pids.prefix(max(0, count)).filter { pid in
        guard pid > 0 else { return false }
        var path = [CChar](repeating: 0, count: 4096)
        guard proc_pidpath(pid, &path, UInt32(path.count)) > 0,
              URL(fileURLWithPath: String(cString: path)).resolvingSymlinksInPath().path == program else { return false }
        return parent(of: pid) == 1 && NSRunningApplication(processIdentifier: pid)?.bundleIdentifier == bundleID
    }
}

/// The copy's window with that identifier. A copy can have other windows, some never shown, so it
/// isn't the first one that's wanted; and the main window's title is the screen it shows.
func window(_ pid: pid_t, id: String) -> AXUIElement? {
    let app = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app, 5)
    let windows = (attribute(app, kAXWindowsAttribute) as? [AXUIElement]) ?? []
    return windows.first { (attribute($0, kAXIdentifierAttribute) as? String) == id }
}

func frame(_ window: AXUIElement) -> CGRect? {
    guard let p = attribute(window, kAXPositionAttribute), let s = attribute(window, kAXSizeAttribute) else { return nil }
    var origin = CGPoint.zero, size = CGSize.zero
    guard AXValueGetValue(p as! AXValue, .cgPoint, &origin), AXValueGetValue(s as! AXValue, .cgSize, &size) else { return nil }
    return CGRect(origin: origin, size: size)
}

/// The window server's number for the window at `frame`, which screencapture -l takes.
func windowNumber(_ pid: pid_t, at frame: CGRect) -> CGWindowID? {
    let list = (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]]) ?? []
    for info in list where (info[kCGWindowOwnerPID as String] as? pid_t) == pid && (info[kCGWindowLayer as String] as? Int) == 0 {
        guard let bounds = info[kCGWindowBounds as String] as? NSDictionary,
              let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary) else { continue }
        if rect.integral == frame.integral, let number = info[kCGWindowNumber as String] as? CGWindowID { return number }
    }
    return nil
}

/// Walks `element` and what's inside it, depth first, as long as `visit` says to go on.
func walk(_ element: AXUIElement, depth: Int = 0, maxDepth: Int, _ visit: (AXUIElement) -> Bool) -> Bool {
    guard visit(element) else { return false }
    guard depth < maxDepth else { return true }
    for child in children(element) where !walk(child, depth: depth + 1, maxDepth: maxDepth, visit) { return false }
    return true
}

func shows(_ element: AXUIElement, _ text: String) -> Bool {
    var found = false
    _ = walk(element, maxDepth: 8) { e in
        found = [kAXValueAttribute, kAXTitleAttribute, kAXDescriptionAttribute].contains { (attribute(e, $0) as? String) == text }
        return !found
    }
    return found
}

/// The row of the window's sidebar (the first outline in it) that shows `text`.
func sidebarRow(_ window: AXUIElement, showing text: String) -> AXUIElement? {
    var outline: AXUIElement?
    _ = walk(window, maxDepth: 12) { e in
        if role(e) == kAXOutlineRole { outline = e }
        return outline == nil
    }
    guard let outline else { return nil }
    return ((attribute(outline, kAXRowsAttribute) as? [AXUIElement]) ?? []).first { shows($0, text) }
}

let args = Array(CommandLine.arguments.dropFirst())
func argument(_ index: Int) -> String {
    guard args.indices.contains(index) else { fail("screenshot-helper: missing arguments (see Scripts/screenshot-helper.swift)") }
    return args[index]
}
func number(_ index: Int) -> Double {
    guard let value = Double(argument(index)) else { fail("screenshot-helper: \(argument(index)) isn't a number") }
    return value
}
func pid(_ index: Int) -> pid_t {
    guard let value = pid_t(argument(index)) else { fail("screenshot-helper: \(argument(index)) isn't a process ID") }
    return value
}

switch argument(0) {
case "check":
    // Neither asks: each only says whether the terminal is allowed already.
    guard AXIsProcessTrusted() else {
        fail("This terminal needs Accessibility: System Settings › Privacy & Security › Accessibility. Then open the terminal again.")
    }
    guard CGPreflightScreenCaptureAccess() else {
        fail("This terminal needs Screen Recording: System Settings › Privacy & Security › Screen & System Audio Recording. Then open the terminal again.")
    }
    if let session = CGSessionCopyCurrentDictionary() as? [String: Any], session["CGSSessionScreenIsLocked"] as? Bool == true {
        fail("The screen is locked, and a locked screen's windows can't be captured. Unlock it and try again.")
    }

case "running":
    for app in NSRunningApplication.runningApplications(withBundleIdentifier: argument(1)) { print(app.processIdentifier) }

case "pids":
    for pid in copies(of: argument(1), at: argument(2)) { print(pid) }

case "pid":
    let (bundleID, app) = (argument(1), argument(2))
    guard let found = waitFor(number(3), { copies(of: bundleID, at: app).first }) else {
        fail("\(app) didn't start within \(Int(number(3))) seconds.")
    }
    print(found)

case "window":
    let (pid, id) = (pid(1), argument(2))
    let size = CGSize(width: number(3), height: number(4))
    guard let window = waitFor(number(5), { window(pid, id: id) }) else {
        let app = AXUIElementCreateApplication(pid)
        let ids = ((attribute(app, kAXWindowsAttribute) as? [AXUIElement]) ?? []).map { "“\((attribute($0, kAXIdentifierAttribute) as? String) ?? "")”" }
        fail("No window “\(id)” appeared within \(Int(number(5))) seconds. The windows there are: \(ids.isEmpty ? "none" : ids.joined(separator: ", ")).")
    }
    var wanted = size
    AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, AXValueCreate(.cgSize, &wanted)!)
    guard let found = waitFor(10, { () -> CGWindowID? in
        guard let rect = frame(window), rect.size == size else { return nil }
        return windowNumber(pid, at: rect)
    }) else {
        fail("The window “\(id)” couldn't be made \(Int(size.width))×\(Int(size.height)), or wasn't on screen.")
    }
    print(found)

case "select":
    let (pid, id, text) = (pid(1), argument(2), argument(3))
    guard let row = waitFor(number(4), { window(pid, id: id).flatMap { sidebarRow($0, showing: text) } }) else {
        fail("No row showing “\(text)” appeared in the sidebar within \(Int(number(4))) seconds.")
    }
    let result = AXUIElementSetAttributeValue(row, kAXSelectedAttribute as CFString, kCFBooleanTrue)
    guard result == .success else { fail("The row showing “\(text)” couldn't be chosen (\(result.rawValue)).") }

case "front":
    if NSWorkspace.shared.frontmostApplication?.processIdentifier == pid(1) { exit(1) }

default:
    fail("screenshot-helper: no command \(argument(0)) (see Scripts/screenshot-helper.swift)")
}
