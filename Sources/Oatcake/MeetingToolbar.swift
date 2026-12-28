import OatcakeCore
import SwiftUI

extension MeetingView {
    // MARK: Toolbar

    /// Over the meeting: the tabs at the left; at the right, how saving is going, while there's
    /// something to say, Ask while it's closed, and one menu with everything that can be done to the
    /// meeting. (.navigation would put the tabs over the meeting list.) In a window too narrow for all
    /// of it, Search over the list goes into the » menu first, then Ask, and the tabs and More last.
    @ToolbarContentBuilder var toolbar: some ToolbarContent {
        // The tabs are a new toolbar item when the draft's tab comes or goes. Changed in place, the
        // item kept the width of three when Draft for Sharing… added the fourth as its sheet closed,
        // and the four were squeezed into it until the draft was written.
        if showsDraftTab {
            ToolbarItem(placement: .automatic) { tabPicker }.leavesToolbar(first: false)
        } else {
            ToolbarItem(placement: .automatic) { tabPicker }.leavesToolbar(first: false)
        }
        if #available(macOS 26, *) { ToolbarSpacer(.flexible) }
        // How saving is going stays up here, in sight wherever the note is scrolled to. Words, not a
        // button: no capsule behind them.
        if markdown || status == .todo || status == .failed {
            ToolbarItem(placement: .automatic) {
                HStack(spacing: 6) {
                    Text(status.text)
                        .foregroundStyle(status == .failed ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
                    if status == .failed { Button("Try again") { flush() }.buttonStyle(.link) }
                }
                .font(.callout)
                .toolbarStatusPadding()
            }
            .withoutCapsule()
        }
        // The meeting list has folded away for Ask, and its search button with it.
        if !model.listShown {
            ToolbarItem(placement: .automatic) { SearchButton() }.leavesToolbar(first: true)
            if #available(macOS 26, *) { ToolbarSpacer(.fixed) }
        }
        // While Ask is open, the toggle over its column closes it instead. A button of its own, not
        // one glass capsule shared with ⋯.
        if !model.askShown {
            ToolbarItem(placement: .automatic) { AskButton() }
            if #available(macOS 26, *) { ToolbarSpacer(.fixed) }
        }
        ToolbarItem(placement: .automatic) {
            Menu {
                // Every item with its icon: a share item always shows one, so the rest do too.
                actions.labelStyle(.titleAndIcon)
            } label: {
                // Named on the image too: a toolbar menu is read out by its image's name.
                Label { Text("More") } icon: { Image(systemName: "ellipsis").accessibilityLabel("More") }
            }
            .menuIndicator(.hidden)
            .accessibilityLabel("More")
            .help("Draft for sharing, regenerate, rename people, copy, share, rename, move, show in Finder or move to the Trash")
        }
        .leavesToolbar(first: false)
    }

    /// The meeting's menu: the same commands as the Meeting menu and its right-click menus.
    private var actions: some View {
        MeetingMenuItems(model: model, node: node, local: (menuState, perform), showsDraftShortcut: true)
    }

    /// What this meeting can do just now, for the menus outside it.
    var menuState: OpenMeeting {
        OpenMeeting(view: viewID, path: path, tab: tab, tabs: tabs, hasSummary: !(files?[.summary] ?? "").trimmed.isEmpty,
                    hasTranscript: !(files?[.transcript] ?? "").trimmed.isEmpty, canRenameSpeakers: canRenameSpeakers,
                    template: meta.template, canFindNext: finding && tab == .transcript && !markdown, share: MeetingShare(box: shareBox))
    }

    /// Summary, Transcript, My notes and Draft (for sharing), in the toolbar over the meeting.
    private var tabPicker: some View {
        Picker("Tab", selection: Binding(get: { tab }, set: { switchTab($0) })) {
            Text("Summary").tag(MeetingTab.summary).help("⌘1")
            Text("Transcript").tag(MeetingTab.transcript).help("⌘2")
            Text("My notes").tag(MeetingTab.notes).help("⌘3")
            // Short: the toolbar gives each tab the width of the widest.
            if showsDraftTab { Text("Draft").tag(MeetingTab.draft).help("Draft for sharing (⌘4)") }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
    }

    /// What Copy and Share take: the tab you're on, as Markdown under the meeting's title and date.
    /// The summary goes without its "Your notes" section: your notes are yours, and have a tab of
    /// their own to copy or share from. With Include times when copying or sharing turned off, it
    /// and its to-dos go without their times in the call too. Worked out when it's taken, not each
    /// time the meeting is drawn, which is each keystroke while it's edited (MeetingShare).
    private var shareText: String { Self.shareText(shareSource) }

    /// Everything shareText is made from, as it is now. Kept in `shareBox` as it changes.
    var shareSource: ShareSource {
        ShareSource(title: meetingTitle(node), metaLine: metaLine, tab: tab, todos: model.config.todosEnabled,
                    times: model.config.timesWhenSharing, files: files ?? [:])
    }

    /// Everything shareText is made from.
    struct ShareSource: Equatable {
        var title: String
        var metaLine: String
        var tab: MeetingTab
        var todos: Bool
        /// Settings › Summaries › Include times when copying or sharing.
        var times: Bool
        var files: [FileKey: String]
    }

    /// Static, so it can read nothing but what it's given.
    nonisolated fileprivate static func shareText(_ source: ShareSource) -> String {
        let part = { (key: FileKey) in forReading(source.files[key] ?? "").trimmed }
        let timed = { (text: String) in source.times ? text : withoutTimes(text).trimmed }
        var parts = ["# \(source.title)", source.metaLine]
        switch source.tab {
        case .summary:
            if source.todos, !part(.todos).isEmpty { parts.append("## To-dos\n\n\(timed(part(.todos)))") }
            parts.append(timed(withoutYourNotes(forReading(source.files[.summary] ?? "")).trimmed))
        case .transcript: parts.append(part(.transcript))
        case .notes: parts.append(part(.notes))
        case .draft: parts.append(part(.draft))
        }
        return parts.filter { !$0.isEmpty }.joined(separator: "\n\n") + "\n"
    }

    func copy(_ what: String) {
        // Formatted for documents and mail, and the Markdown for anything that only takes plain text.
        let text = shareText
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(clipboardHTML(text), forType: .html)
        pasteboard.setString(text, forType: .string)
        // Said in a note: the menu it was chosen from has closed.
        model.toast("Copied the \(what)")
    }

    /// A meeting saved without checking who's who has Check who's who… instead, until Keep these names:
    /// for each part of it, for a call carried on.
    private var canRenameSpeakers: Bool {
        guard !speakers.isEmpty else { return false }
        let ids = Set(meta.recordings)
        return !model.jobs.unchecked.contains { ids.contains($0.id) }
    }
}

/// What a meeting's Copy and Share are made from, as its view last had it: the view puts it here as
/// it changes (MeetingView.shareSource). Nothing watches it, so a keystroke that changes it draws
/// nothing again. Sendable by its lock: Share can ask for the text off the main thread.
final class ShareSourceBox: @unchecked Sendable {
    private let lock = NSLock()
    private var kept: MeetingView.ShareSource?

    var source: MeetingView.ShareSource? {
        get { lock.withLock { kept } }
        set { lock.withLock { kept = newValue } }
    }

    var text: String { source.map(MeetingView.shareText) ?? "" }
}

/**
 * What Share takes from a meeting: its text, worked out as it's shared. The menus outside the meeting
 * are handed this rather than the text itself, which changes with each keystroke in Edit: told the
 * text, the Meeting menu and the menu bar's other commands that read the open meeting were made
 * again for every letter typed.
 */
struct MeetingShare: Transferable, Equatable {
    let box: ShareSourceBox

    /// The same meeting's view, whatever its text is by now.
    static func == (a: MeetingShare, b: MeetingShare) -> Bool { a.box === b.box }

    static var transferRepresentation: some TransferRepresentation {
        ProxyRepresentation { (share: MeetingShare) in share.box.text }
    }
}
