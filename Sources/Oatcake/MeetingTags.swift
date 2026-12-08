import OatcakeCore
import SwiftUI

/**
 * A meeting's tags, under who it was with in its header: a chip for each, which searches for the
 * meetings with that tag (`tag:`), and a field that adds one, completed from the tags in use. A
 * chip's × takes it off, and so does Delete in the empty field: the first press marks the last chip
 * and the second takes it off, so a press too many doesn't lose a tag without it being seen.
 */
struct MeetingTags: View {
    @Environment(AppModel.self) private var model
    let path: String
    let tags: [String]
    /// The meeting's tags once a change is written, for the header to show straight away.
    let changed: ([String]) -> Void
    @ViewState private var typed = ""
    /// Delete in the empty field has marked the last chip: the next Delete takes it off.
    @ViewState private var marked = false
    @FocusState private var focused: Bool

    var body: some View {
        FlowLayout(spacing: 6) {
            Text("Tags").foregroundStyle(.secondary).frame(minHeight: 24)
            ForEach(tags, id: \.self) { tag in chip(tag, marked: marked && tag == tags.last) }
            field
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Tags")
        .onChange(of: tags) { marked = false }
    }

    private func chip(_ tag: String, marked: Bool) -> some View {
        HStack(spacing: 0) {
            Button { model.searchTag(tag) } label: {
                HStack(spacing: 4) {
                    Image(systemName: "tag").imageScale(.small).foregroundStyle(.secondary).accessibilityHidden(true)
                    Text(tag).lineLimit(1)
                }
                .padding(.leading, 9)
                .frame(minHeight: 24)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Show the meetings tagged “\(tag)”")
            Button { remove(tag) } label: {
                Image(systemName: "xmark").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Remove this tag")
            .accessibilityLabel("Remove the tag \(tag)")
        }
        .background(Capsule().fill(Color.fill))
        .overlay { if marked { Capsule().strokeBorder(Color.accentColor, lineWidth: 2) } }
    }

    private var field: some View {
        TextField("Add a tag", text: $typed)
            .textFieldStyle(.plain)
            .textInputSuggestions {
                ForEach(tagSuggestions(typed, from: model.library.tags, leaving: tags).prefix(8), id: \.self) {
                    Text($0).textInputCompletion($0)
                }
            }
            .focused($focused)
            .onSubmit(add)
            .onKeyPress(.delete) { deleteInEmptyField() }
            .onChange(of: typed) { marked = false }
            .onChange(of: focused) { marked = false }
            .accessibilityLabel("Add a tag")
            .frame(width: 110)
            .padding(.horizontal, 9)
            .frame(minHeight: 24)
            .background(Capsule().strokeBorder(Color.line))
    }

    /// Return: what's typed is added (a "#" in front left off), unless the meeting has it already.
    private func add() {
        guard normalisedTag(typed) != nil else { return }
        guard let now = model.library.addTag(path, typed) else { return }
        changed(now)
        typed = ""
    }

    private func remove(_ tag: String) {
        marked = false
        if let now = model.library.removeTag(path, tag) { changed(now) }
    }

    private func deleteInEmptyField() -> KeyPress.Result {
        guard typed.isEmpty, let last = tags.last else { return .ignored }
        if marked { remove(last) } else { marked = true }
        return .handled
    }
}
