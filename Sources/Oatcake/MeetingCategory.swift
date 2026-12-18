import OatcakeCore
import SwiftUI

/// What a category is for, said where one is given: a meeting's header and Record a call. It's the
/// answer to how it differs from a tag.
let categoryHint = "Briefs and Ask draw on a category’s other calls"

/**
 * A meeting's category, under its tags in its header: a chip, which searches for the meetings in
 * that category (`category:`) and whose × takes the meeting out of it, and a field that gives it
 * one, or another in its place, completed from the categories in use. With none, the row says what
 * a category is for. Always there, whatever Settings › Summaries › Tags says: that switch is for
 * what the model suggests, and a category is only ever yours.
 */
struct MeetingCategory: View {
    @Environment(AppModel.self) private var model
    let path: String
    let category: String?
    /// The meeting's category once a change is written, for the header to show straight away.
    let changed: (String?) -> Void
    @ViewState private var typed = ""

    var body: some View {
        FlowLayout(spacing: 6) {
            Text("Category").foregroundStyle(.secondary).frame(minHeight: 24).help(categoryHint)
            if let category {
                MeetingTags.capsule(category, symbol: "square.stack", help: "Show the meetings in “\(category)”", press: { model.searchCategory(category) },
                                    removeHelp: "Take this meeting out of the category", removeLabel: "Remove the category \(category)") { set(nil) }
                    .background(Capsule().fill(Color.fill))
            }
            field
            if category == nil { Text(categoryHint).foregroundStyle(.secondary).frame(minHeight: 24) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Category")
    }

    private var field: some View {
        let prompt = category == nil ? "Add a category" : "Change category"
        return TextField(prompt, text: $typed)
            .textFieldStyle(.plain)
            .textInputSuggestions {
                ForEach(tagSuggestions(typed, from: model.library.categories, leaving: [category].compactMap { $0 }).prefix(8), id: \.self) {
                    Text($0).textInputCompletion($0)
                }
            }
            .onSubmit { if keptCategory(typed) != nil { set(typed) } }
            .accessibilityLabel(prompt)
            .frame(width: 110)
            .padding(.horizontal, 9)
            .frame(minHeight: 24)
            .background(Capsule().strokeBorder(Color.line))
    }

    /// Return: what's typed is the meeting's category from now on, in place of any it had. The ×: none.
    private func set(_ category: String?) {
        guard let now = model.library.setCategory(path, category) else { return }
        changed(now)
        typed = ""
    }
}
