import Foundation

public enum ANSI {
    public static func bold(_ text: String, enabled: Bool) -> String {
        enabled ? "\u{1B}[1m\(text)\u{1B}[0m" : text
    }

    public static func dim(_ text: String, enabled: Bool) -> String {
        enabled ? "\u{1B}[2m\(text)\u{1B}[0m" : text
    }

    public static func red(_ text: String, enabled: Bool) -> String {
        enabled ? "\u{1B}[31m\(text)\u{1B}[0m" : text
    }
}
