import Foundation

public struct Table: Sendable {
    public var columns: [String]
    public var rows: [[String]]
    public var title: String?

    public init(columns: [String], rows: [[String]], title: String? = nil) {
        self.columns = columns
        self.rows = rows
        self.title = title
    }
}

public enum TableRenderer {
    public static func render(_ table: Table, color: Bool, maxColumnWidth: Int = 64) -> String {
        guard !table.columns.isEmpty else { return "" }

        var rows = table.rows.map { row in
            (0..<table.columns.count).map { index in
                index < row.count ? row[index] : ""
            }
        }
        let widths = columnWidths(columns: table.columns, rows: rows, maxColumnWidth: maxColumnWidth)
        rows = rows.map { row in
            row.enumerated().map { index, cell in
                truncate(cell, to: widths[index])
            }
        }

        var lines: [String] = []
        if let title = table.title, !title.isEmpty {
            lines.append(ANSI.bold(title, enabled: color))
        }

        let header = zip(table.columns, widths)
            .map { pad($0.0, to: $0.1) }
            .joined(separator: "  ")
        lines.append(ANSI.bold(header, enabled: color))

        let separator = widths.map { String(repeating: "-", count: $0) }.joined(separator: "  ")
        lines.append(ANSI.dim(separator, enabled: color))

        for row in rows {
            let line = zip(row, widths).map { pad($0.0, to: $0.1) }.joined(separator: "  ")
            lines.append(line.trimmingTrailingSpaces())
        }

        return lines.joined(separator: "\n")
    }

    // MARK: - Layout

    static func columnWidths(columns: [String], rows: [[String]], maxColumnWidth: Int) -> [Int] {
        columns.indices.map { index in
            let headerWidth = displayWidth(columns[index])
            let cellWidth = rows.map { displayWidth($0[index]) }.max() ?? 0
            return min(max(headerWidth, cellWidth), maxColumnWidth)
        }
    }

    static func displayWidth(_ text: String) -> Int {
        var width = 0
        for scalar in text.unicodeScalars {
            width += isWide(scalar) ? 2 : 1
        }
        return width
    }

    static func truncate(_ text: String, to width: Int) -> String {
        guard displayWidth(text) > width, width > 1 else { return text }
        var result = ""
        var used = 0
        for character in text {
            let characterWidth = character.unicodeScalars.reduce(0) { $0 + (isWide($1) ? 2 : 1) }
            if used + characterWidth > width - 1 { break }
            result.append(character)
            used += characterWidth
        }
        return result + "…"
    }

    static func pad(_ text: String, to width: Int) -> String {
        let padding = width - displayWidth(text)
        return padding > 0 ? text + String(repeating: " ", count: padding) : text
    }

    private static func isWide(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x1100...0x115F, 0x2E80...0x303E, 0x3041...0x33FF,
             0x3400...0x4DBF, 0x4E00...0x9FFF, 0xA000...0xA4CF,
             0xAC00...0xD7A3, 0xF900...0xFAFF, 0xFE30...0xFE6F,
             0xFF00...0xFF60, 0xFFE0...0xFFE6,
             0x1F300...0x1F64F, 0x1F900...0x1F9FF,
             0x20000...0x3FFFD:
            return true
        default:
            return false
        }
    }
}

private extension String {
    func trimmingTrailingSpaces() -> String {
        var copy = self
        while copy.hasSuffix(" ") {
            copy.removeLast()
        }
        return copy
    }
}
