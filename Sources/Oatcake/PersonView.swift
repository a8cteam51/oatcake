import OatcakeCore
import SwiftUI

/// A person's page: the meetings they were in, newest first, and the to-dos they own, which is what
/// the Meetings folder already says (each meeting's people, each to-do's owner). Above them, what
/// their public Gravatar profile says, when Settings › People has Gravatar on and Oatcake has their
/// email address (PersonPhotos): the one thing on it that's looked up anywhere.
struct PersonView: View {
    @Environment(AppModel.self) private var model
    @AppStorage(TextScale.key) private var textScale = 1.0
    /// How many open to-dos the list below has just now: a tick there shows in it before the app has
    /// read the file back, and the counts under the name and beside To-dos go with the list. nil until
    /// the list is on screen.
    @ViewState private var openListed: Int?
    let name: String

    var body: some View {
        let todos = model.config.todosEnabled
        let page = personPage(name, in: model.library.tree, items: model.library.todoItems, myName: model.config.myName, todos: todos)
        let open = todos ? openListed ?? page.open.count : nil
        ScrollView {
            // Lazy: your own page lists every meeting you've saved.
            LazyVStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 14) {
                    Avatar(name: page.name, size: 44)
                    // No name beside it: the toolbar says whose page this is, directly above.
                    if !page.isEmpty { Text(counts(meetings: page.meetings.count, open: open)).foregroundStyle(.secondary) }
                }
                if let profile = model.photos.profile(for: page.name) {
                    // One piece of text, to select and copy in one drag.
                    SelectableMarkdown(markdown: profile.markdown, fontSize: 13 * TextScale.clamped(textScale), label: "Gravatar profile",
                                       onWebLink: openWebLink)
                        // No narrower than nothing: the text alone would ask for 400 points (SelectableMarkdown.narrowest).
                        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 16)
                }
                if model.library.tree == nil {
                    // The Meetings folder is still being read, just after launch: not "nobody of this name".
                    EmptyView()
                } else if page.isEmpty {
                    nobody(todos: todos)
                } else {
                    // Home's headings and rows: how many beside each heading, and each meeting as Recent
                    // meetings has it.
                    heading("Meetings", count: page.meetings.count, counted: "\(page.meetings.count) meeting\(page.meetings.count == 1 ? "" : "s")")
                    if page.meetings.isEmpty {
                        Text("No meetings under this name.").foregroundStyle(.secondary)
                    }
                    ForEach(page.meetings) { meeting in
                        if meeting.id != page.meetings.first?.id { Divider() }
                        PageMeetingRow(meeting: meeting)
                    }
                    if let open {
                        heading("To-dos", count: open, counted: "\(open) open to-do\(open == 1 ? "" : "s")")
                        // The To-dos page's own rows, ticked and undone as they are there.
                        TodosView(person: name)
                    }
                }
            }
            .pageColumn()
        }
        .navigationTitle(page.name)
        .onPreferenceChange(OpenTodosListed.self) { [listed = $openListed] count in listed.wrappedValue = count }
    }

    /// A verified account's link: the profile is the person's own words, so it's checked as a
    /// summary's links are (linkClick) before the browser is opened.
    private func openWebLink(_ text: String, _ url: URL) {
        switch linkClick(text: text, url: url) {
        case .open:
            NSWorkspace.shared.open(url)
        case .ask(let question):
            model.confirm(Confirmation(title: question.title, text: question.text, ok: "Open link", cancel: "Cancel", destructive: question.misleading) {
                NSWorkspace.shared.open(url)
            })
        case .ignore:
            break
        }
    }

    /// Growing with the text size, as these headings did before they had Home's look.
    private func heading(_ title: String, count: Int, counted: String) -> some View {
        SectionHeading(title: title, count: count, counted: counted, scale: textScale)
            .padding(.top, 28)
            .padding(.bottom, 6)
    }

    /// "3 meetings · 1 open to-do", under their name. `open` is nil with to-dos turned off.
    private func counts(meetings: Int, open: Int?) -> String {
        [meetings == 0 ? "No meetings" : "\(meetings) meeting\(meetings == 1 ? "" : "s")",
         open.map { $0 == 0 ? "No open to-dos" : "\($0) open to-do\($0 == 1 ? "" : "s")" }]
            .compactMap { $0 }.joined(separator: " · ")
    }

    /// Nobody of this name has been met: no meetings and no to-dos.
    private func nobody(todos: Bool) -> some View {
        EmptyState(title: todos ? "No meetings or to-dos under this name" : "No meetings under this name", symbol: "person.2",
                   description: "A person’s page lists the meetings saved with their name\(todos ? " and the to-dos they own" : ""). If a meeting has them under another spelling, choose Rename People… in that meeting’s ⋯ menu.")
            .frame(maxWidth: .infinity)
            .padding(.top, 24)
    }
}
