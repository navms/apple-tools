import Foundation

public enum DateOnlyDefault: Sendable {
    case startOfDay
    case endOfDay
}

public struct DateParseError: Error, Equatable {
    public let input: String
    public init(_ input: String) { self.input = input }
}

/// Parses absolute date and time inputs only.
///
/// Deliberately no relative words (`today`, `tomorrow`, `+90m`): a CLI driven
/// by an agent must not resolve "now" on the agent's behalf, because the
/// result would depend on when the command happened to run. Callers that need
/// a relative window compute the absolute timestamp themselves. Time units
/// appear only in durations (`--duration`, `--alarm-before`).
public struct DateParser {
    public var timeZone: TimeZone

    public init(timeZone: TimeZone = .current) {
        self.timeZone = timeZone
    }

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        calendar.locale = Locale(identifier: "en_US_POSIX")
        return calendar
    }

    // MARK: - Public API

    public func parse(_ raw: String, dateOnlyDefault: DateOnlyDefault = .startOfDay) throws -> Date {
        let input = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty else { throw DateParseError(raw) }

        if let date = parseISO(input) {
            return date
        }
        if let (date, isDateOnly) = parseWithPatterns(input) {
            return isDateOnly ? applyDateOnlyDefault(date, mode: dateOnlyDefault) : date
        }
        throw DateParseError(raw)
    }

    public func parseDateOnly(_ raw: String) throws -> Date {
        try parse(raw, dateOnlyDefault: .startOfDay)
    }

    /// Parses durations such as `90m`, `1h30m`, `2d`, `45s`, `1.5h`.
    public func parseDuration(_ raw: String) throws -> TimeInterval {
        let input = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !input.isEmpty else { throw DateParseError(raw) }

        let pattern = #"(\d+(?:\.\d+)?)\s*([smhdw])"#
        let regex = try NSRegularExpression(pattern: pattern)
        let range = NSRange(input.startIndex..<input.endIndex, in: input)
        let matches = regex.matches(in: input, range: range)
        guard !matches.isEmpty else { throw DateParseError(raw) }

        var consumed = ""
        var total: TimeInterval = 0
        for match in matches {
            guard
                let valueRange = Range(match.range(at: 1), in: input),
                let unitRange = Range(match.range(at: 2), in: input),
                let value = Double(input[valueRange])
            else { throw DateParseError(raw) }
            consumed += input[valueRange] + input[unitRange]
            total += value * secondsPerUnit(String(input[unitRange]))
        }

        // Reject inputs with junk between or after tokens (e.g. "1h later").
        let compactInput = input.replacingOccurrences(of: " ", with: "")
        guard compactInput == consumed else { throw DateParseError(raw) }
        return total
    }

    // MARK: - Absolute formats

    /// Only the documented ISO shape is accepted, and it must name a zone.
    /// Anything else falls through to the local patterns below, which is how
    /// `2026-12-03T10:00:00` keeps its documented "local time" meaning.
    private static let isoPattern =
        #"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d{1,9})?(Z|[+-]\d{2}:\d{2})$"#

    private func parseISO(_ input: String) -> Date? {
        guard input.range(of: Self.isoPattern, options: .regularExpression) != nil else {
            return nil
        }

        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        fractional.timeZone = timeZone
        if let date = fractional.date(from: input) { return date }

        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        plain.timeZone = timeZone
        return plain.date(from: input)
    }

    /// The complete set of accepted local formats. Nothing outside this list
    /// is parsed.
    private static let absolutePatterns: [(pattern: String, isDateOnly: Bool)] = [
        ("yyyy-MM-dd'T'HH:mm:ss", false),
        ("yyyy-MM-dd'T'HH:mm", false),
        ("yyyy-MM-dd HH:mm:ss", false),
        ("yyyy-MM-dd HH:mm", false),
        ("yyyy-MM-dd", true),
    ]

    private func parseWithPatterns(_ input: String) -> (Date, isDateOnly: Bool)? {
        for candidate in Self.absolutePatterns {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = timeZone
            formatter.dateFormat = candidate.pattern
            formatter.isLenient = false
            if let date = Self.strictDate(formatter, input) {
                return (date, candidate.isDateOnly)
            }
        }
        return nil
    }

    /// Requires the formatter to consume the whole string and to render the
    /// same text back. That rejects trailing junk and non-canonical padding
    /// such as `2026-1-3`, which `DateFormatter` would otherwise accept.
    private static func strictDate(_ formatter: DateFormatter, _ input: String) -> Date? {
        guard let date = formatter.date(from: input) else { return nil }
        guard formatter.string(from: date) == input else { return nil }
        return date
    }

    private func applyDateOnlyDefault(_ date: Date, mode: DateOnlyDefault) -> Date {
        let startOfDay = calendar.startOfDay(for: date)
        switch mode {
        case .startOfDay:
            return startOfDay
        case .endOfDay:
            return calendar.date(byAdding: DateComponents(day: 1, second: -1), to: startOfDay) ?? date
        }
    }

    private func secondsPerUnit(_ unit: String) -> TimeInterval {
        switch unit {
        case "s": return 1
        case "m": return 60
        case "h": return 3600
        case "d": return 86_400
        case "w": return 604_800
        default: return 0
        }
    }
}
