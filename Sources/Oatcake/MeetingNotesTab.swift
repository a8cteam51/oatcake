import OatcakeCore
import SwiftUI

extension MeetingView {
    func notes(_ files: [FileKey: String]) -> some View {
        let rows = noteRows(files[.notes] ?? "")
        return VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                switch row {
                case .note(let n):
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Chip(text: n.stamp ?? (n.added ? "Added" : "Prep"), style: n.stamp == nil ? .prep : .normal)
                        Text(marked(n.text)).font(.system(size: 13 * scale)).textSelection(.enabled)
                    }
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
