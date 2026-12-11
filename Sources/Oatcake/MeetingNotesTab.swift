import OatcakeCore
import SwiftUI

extension MeetingView {
    func notes(_ files: [FileKey: String]) -> some View {
        let rows = noteRows(files[.notes] ?? "")
        return VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                switch row {
                case .note(let n):
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Chip(text: n.stamp ?? (n.added ? "Added" : "Prep"), style: n.stamp == nil ? .prep : .normal)
                        Text(marked(n.text)).font(.system(size: 13 * scale)).textSelection(.enabled)
                    }
                case .heading(let text):
                    // As the summary's smaller headings are: semibold, a size up from the notes, with room above.
                    Text(marked(text)).font(.system(size: 14 * scale, weight: .semibold)).textSelection(.enabled)
                        .accessibilityAddTraits(.isHeader)
                        .padding(.top, index == 0 ? 0 : 6)
                case .plain(let text):
                    // A line that isn't a point (a paragraph typed in Edit, say): as it's written, where it is.
                    Text(marked(text)).font(.system(size: 13 * scale)).textSelection(.enabled)
                }
            }
            if rows.isEmpty {
                Text(granola ? "No notes. Granola didn’t keep your notes when this meeting was imported." : "You didn’t take notes in this meeting.")
                    .foregroundStyle(.secondary)
            }
        }
    }
}
