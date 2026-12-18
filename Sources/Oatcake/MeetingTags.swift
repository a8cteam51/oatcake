import OatcakeCore
import SwiftUI

/**
 * A meeting's tags, under who it was with in its header: a chip for each, which searches for the
 * meetings with that tag (`tag:`), and a field that adds one, completed from the tags in use. A
 * chip's × takes it off. After the field, the tags suggested with its summary, each in a dashed
 * outline: a click adds it, its × dismisses it. Nothing at all with tags turned off (Settings ›
 * Summaries › Tags).
 */
struct MeetingTags: View {
    @Environment(AppModel.self) private var model
    let path: String
    let tags: [String]
    /// As meeting.json has them (MeetingMeta.suggestedTags).
    let suggested: [String]
    /// The meeting's tags and suggestions once a change is written, for the header to show straight away.
    let changed: (_ tags: [String], _ suggested: [String]) -> Void
    @ViewState private var typed = ""

    var body: some View {
        if model.config.tagsEnabled {
            FlowLayout(spacing: 6) {
                Text("Tags").foregroundStyle(.secondary).frame(minHeight: 24)
                ForEach(tags, id: \.self) { tag in chip(tag) }
                field
                // One it has been tagged with since (typed in, or over MCP) isn't offered.
                ForEach(suggested.filter { tag in !tags.contains { sameTag($0, tag) } }, id: \.self) { tag in suggestion(tag) }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Tags")
        }
    }

    private func chip(_ tag: String) -> some View {
        Self.capsule(tag, symbol: "tag", help: "Show the meetings tagged “\(tag)”", press: { model.searchTag(tag) },
                removeHelp: "Remove this tag", removeLabel: "Remove the tag \(tag)") { remove(tag) }
            .background(Capsule().fill(Color.fill))
    }

    /// Set apart from the meeting's own tags: an outline, dashed, where they're filled, and a + for the tag symbol.
    private func suggestion(_ tag: String) -> some View {
        Self.capsule(tag, symbol: "plus", help: "Tag this meeting “\(tag)”", pressLabel: "Add the suggested tag \(tag)", press: { addSuggested(tag) },
                removeHelp: "Dismiss this suggestion", removeLabel: "Dismiss the suggested tag \(tag)") { dismiss(tag) }
            .background(Capsule().strokeBorder(Color.line, style: StrokeStyle(lineWidth: 1, dash: [3, 2])))
    }

    /// A tag's chip: its symbol and name, which `press` is a click on, then its ×. A meeting's
    /// category has the same one (MeetingCategory).
    static func capsule(_ tag: String, symbol: String, help: String, pressLabel: String? = nil, press: @escaping () -> Void,
                        removeHelp: String, removeLabel: String, remove: @escaping () -> Void) -> some View {
        HStack(spacing: 0) {
            Button(action: press) {
                HStack(spacing: 4) {
                    Image(systemName: symbol).imageScale(.small).foregroundStyle(.secondary).accessibilityHidden(true)
                    Text(tag).lineLimit(1)
                }
                .padding(.leading, 9)
                .frame(minHeight: 24)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(help)
            .accessibilityLabel(pressLabel ?? tag)
            Button(action: remove) {
                Image(systemName: "xmark").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(removeHelp)
            .accessibilityLabel(removeLabel)
        }
    }

    private var field: some View {
        TextField("Add a tag", text: $typed)
            .textFieldStyle(.plain)
            .textInputSuggestions {
                ForEach(tagSuggestions(typed, from: model.library.tags, leaving: tags).prefix(8), id: \.self) {
                    Text($0).textInputCompletion($0)
                }
            }
            .onSubmit(add)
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
        changed(now, suggested)
        typed = ""
    }

    private func remove(_ tag: String) {
        if let now = model.library.removeTag(path, tag) { changed(now, suggested) }
    }

    private func addSuggested(_ tag: String) {
        if let now = model.library.addSuggestedTag(path, tag) { changed(now.tags, now.suggested) }
    }

    private func dismiss(_ tag: String) {
        if let now = model.library.dismissSuggestedTag(path, tag) { changed(now.tags, now.suggested) }
    }
}
