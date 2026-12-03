import Foundation

/// Notes stores the first line of a note as its title, so every body we write
/// starts with the escaped title followed by one `<div>` per paragraph.
public enum NotesHTML {
    public static func escape(_ text: String) -> String {
        var result = text
        result = result.replacingOccurrences(of: "&", with: "&amp;")
        result = result.replacingOccurrences(of: "<", with: "&lt;")
        result = result.replacingOccurrences(of: ">", with: "&gt;")
        result = result.replacingOccurrences(of: "\"", with: "&quot;")
        return result
    }

    public static func compose(title: String, body: String) -> String {
        (["<div>\(escape(title))</div>"] + paragraphBlocks(body)).joined()
    }

    public static func paragraphBlocks(_ text: String) -> [String] {
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        return normalized
            .components(separatedBy: "\n\n")
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .map { paragraph in
                let escaped = escape(paragraph).replacingOccurrences(of: "\n", with: "<br>")
                return "<div>\(escaped)</div>"
            }
    }

    public static func appendBlock(_ text: String) -> String {
        paragraphBlocks(text).joined()
    }
}
