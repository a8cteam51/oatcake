import OatcakeCore
import SwiftUI

extension MeetingView {
    /// `timed`: the transcript has times, so a note's goes to its moment there. With nowhere to go,
    /// it's plain text rather than a chip that does nothing.
    func notes(_ files: [FileKey: String], timed: Bool) -> some View {
        let rows = noteRows(files[.notes] ?? "")
        return VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                switch row {
                case .note(let n):
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        if let stamp = n.stamp, timed {
                            // No taller than the chip's own box, so the notes are as far apart as they were.
                            // The room to click it still reaches past that, into the gaps between them.
                            Chip(text: stamp) { jumpTo(stamp) }.padding(.vertical, -4)
                        } else if let stamp = n.stamp {
                            Text(stamp).font(.system(size: 11 * scale)).foregroundStyle(.secondary).monospacedDigit()
                        } else {
                            Chip(text: n.added ? "Added" : "Prep", style: .prep)
                        }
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
