// Markdown as summaries, drafts for sharing and Ask's answers come in, read into blocks (headings,
// paragraphs, lists, quotes, code, tables and rules) with their inline emphasis and links, for
// SelectableMarkdown to draw. Transcript times like [12:34] become links that jump to that moment;
// links to meeting folders open the meeting. Raw HTML stays as text.

import Foundation
import OatcakeCore
import SwiftUI

struct MarkdownBlock {
    enum Kind {
        case heading(Int)
        case paragraph
        case listItem(marker: String, depth: Int)
        case quote
        case code
        case rule
        /// Rows of cells, the header row first when there is one.
        case table(rows: [[AttributedString]], hasHeader: Bool)
    }
    var kind: Kind
    var text: AttributedString
}

func markdownBlocks(_ markdown: String) -> [MarkdownBlock] {
    let options = AttributedString.MarkdownParsingOptions(allowsExtendedAttributes: false, interpretedSyntax: .full,
                                                          failurePolicy: .returnPartiallyParsedIfPossible)
    guard let parsed = try? AttributedString(markdown: linkStamps(markdown), options: options, baseURL: nil) else {
        return [MarkdownBlock(kind: .paragraph, text: AttributedString(markdown))]
    }
    var blocks: [MarkdownBlock] = []
    var current: (id: Int, block: MarkdownBlock)?
    // The table being read: row (the header is row 0) → column → text. An empty cell has no run of its own.
    var table: (id: Int, cells: [Int: [Int: AttributedString]])?
    func endTable() {
        guard let cells = table?.cells else { return }
        let columns = (cells.values.flatMap(\.keys).max() ?? 0) + 1
        let rows = cells.keys.sorted().map { row in (0..<columns).map { cells[row]?[$0] ?? AttributedString() } }
        blocks.append(MarkdownBlock(kind: .table(rows: rows, hasHeader: cells[0] != nil), text: AttributedString()))
        table = nil
    }
    for run in parsed.runs {
        var piece = AttributedString(parsed[run.range])
        // Inline emphasis, code and links stay for Text to draw; the block structure is laid out here.
        piece.presentationIntent = nil
        let intent = run.presentationIntent
        if let cell = tableCell(intent) {
            if let open = current { blocks.append(open.block) }
            current = nil
            if table?.id != cell.table { endTable() }
            if table == nil { table = (cell.table, [:]) }
            table!.cells[cell.row, default: [:]][cell.column, default: AttributedString()] += piece
            continue
        }
        endTable()
        let id = intent?.components.first?.identity ?? -1
        if current?.id == id {
            current!.block.text += piece
            continue
        }
        if let current { blocks.append(current.block) }
        current = (id, MarkdownBlock(kind: kind(of: intent), text: piece))
    }
    if let current { blocks.append(current.block) }
    endTable()
    return blocks
}

/// Where a run sits in a table, if it's in one. The header is row 0, so body rows follow it whatever they count from.
private func tableCell(_ intent: PresentationIntent?) -> (table: Int, row: Int, column: Int)? {
    var table: Int?
    var row = 0, column = 0
    for component in intent?.components ?? [] {
        switch component.kind {
        case .table: table = component.identity
        case .tableHeaderRow: row = 0
        case .tableRow(let index): row = index + 1
        case .tableCell(let index): column = index
        default: break
        }
    }
    return table.map { ($0, row, column) }
}

private func kind(of intent: PresentationIntent?) -> MarkdownBlock.Kind {
    guard let intent else { return .paragraph }
    var kind: MarkdownBlock.Kind = .paragraph
    var depth = -1
    var ordinal: Int?
    var ordered: Bool?
    // Components run from the innermost (the paragraph itself) outwards.
    for component in intent.components {
        switch component.kind {
        case .header(let level): kind = .heading(level)
        case .codeBlock: kind = .code
        case .blockQuote: if case .paragraph = kind { kind = .quote }
        case .thematicBreak: kind = .rule
        case .listItem(let n): if ordinal == nil { ordinal = n }
        case .orderedList:
            depth += 1
            if ordered == nil { ordered = true }
        case .unorderedList:
            depth += 1
            if ordered == nil { ordered = false }
        default: break
        }
    }
    if let ordinal, depth >= 0 {
        return .listItem(marker: ordered == true ? "\(ordinal)." : depth % 2 == 0 ? "•" : "◦", depth: depth)
    }
    return kind
}
