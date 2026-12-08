import OatcakeCore
import SwiftUI

/// A folder's page, beside its meetings in the list: how many meetings and when, who was in them,
/// and the to-dos still open from them, with the folders inside it counted in (folderPage). It's
/// what the Meetings folder already says, so nothing is kept for it.
struct FolderView: View {
    @Environment(AppModel.self) private var model
    @AppStorage(TextScale.key) private var textScale = 1.0
    /// How many open to-dos the list below has just now: a tick there shows in the count beside
    /// To-dos before the app has read the file back. nil until the list is on screen.
    @ViewState private var openListed: Int?
    let path: String

    var body: some View {
        let todos = model.config.todosEnabled
        let page = folderPage(path, in: model.library.tree, items: model.library.todoItems, myName: model.config.myName, todos: todos)
        // A label that isn't one person ("Voice 2") is someone different in each meeting, with no page to go to.
        let people = page.people.filter { isAPerson($0.name) }.prefix(12)
        let open = openListed ?? page.open.count
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                // No name above it: the meeting list's toolbar names the folder, beside it.
                Text(summary(page)).foregroundStyle(.secondary)
                if !people.isEmpty {
                    heading("People")
                    FlowLayout(spacing: 6) {
                        // A meeting's header's chips, with how many of the folder's meetings each was in.
                        ForEach(people, id: \.name) { person in
                            PersonLink(name: person.name, boxed: true) {
                                Avatar(name: person.name, size: 20)
                                Text(person.name).lineLimit(1)
                                Text("\(person.meetings)").foregroundStyle(.secondary).monospacedDigit()
                            }
                            .accessibilityLabel("\(person.name), \(meetingCount(person.meetings))")
                        }
                    }
                }
                if todos {
                    heading("To-dos", count: open, counted: "\(open) open to-do\(open == 1 ? "" : "s")")
                    // The To-dos page's own rows, ticked as they are there.
                    TodosView(folder: path)
                }
            }
            .pageColumn()
        }
        .onPreferenceChange(OpenTodosListed.self) { [listed = $openListed] count in listed.wrappedValue = count }
    }

    /// As a person's page has its headings.
    private func heading(_ title: String, count: Int = 0, counted: String = "") -> some View {
        SectionHeading(title: title, count: count, counted: counted, scale: textScale)
            .padding(.top, 28)
            .padding(.bottom, 8)
    }

    /// "14 meetings, 5 in folders inside it · first 3 Mar 2025 · last 26 Nov, 11 days ago". The
    /// sidebar and the list count only the folder's own meetings, so a count that differs says why.
    private func summary(_ page: FolderPage) -> String {
        let total = meetingCount(page.meetings)
        let inside = page.inFoldersInside
        let counted = inside == 0 ? total
            : inside == page.meetings ? "\(total), \(inside == 1 ? "in a folder" : "all in folders") inside it"
            : "\(total), \(inside) in \(inside == 1 ? "a folder" : "folders") inside it"
        let now = model.calendar.now
        let last = page.last.map { last in [compactDate(last, now: now), howLongAgo(last, now: now)].compactMap { $0 }.joined(separator: ", ") }
        // One day's meetings have no first and last.
        let first = page.first.flatMap { first in page.last.map { gregorian.isDate(first, inSameDayAs: $0) } == true ? nil : compactDate(first, now: now) }
        return [counted, first.map { "first \($0)" }, last.map { first == nil ? $0 : "last \($0)" }].compactMap { $0 }.joined(separator: " · ")
    }
}
