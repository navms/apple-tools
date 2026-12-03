import Foundation

/// Date and duration handling shared by every command.
///
/// This lives in the kit (not the executable) so the rules that decide whether
/// an input is acceptable can be unit tested without touching EventKit.
public enum DateInput {
    public static func parse(
        _ raw: String,
        timeZone: TimeZone,
        dateOnlyDefault: DateOnlyDefault = .startOfDay
    ) throws -> Date {
        let parser = DateParser(timeZone: timeZone)
        do {
            return try parser.parse(raw, dateOnlyDefault: dateOnlyDefault)
        } catch {
            throw ToolError.invalidArgument(
                "Could not parse date \"\(raw)\".",
                hint: """
                Accepted forms, exactly: \
                2026-12-03T10:00:00+08:00 (ISO 8601 with an offset and seconds), \
                2026-12-03T10:00 (local), 2026-12-03 10:00, 2026-12-03. \
                Relative words such as today or tomorrow and offsets such as +90m \
                are not accepted; compute the absolute date instead. \
                Anything else is rejected rather than guessed.
                """
            )
        }
    }

    public static func duration(_ raw: String) throws -> TimeInterval {
        do {
            return try DateParser().parseDuration(raw)
        } catch {
            throw ToolError.invalidArgument(
                "Could not parse duration \"\(raw)\".",
                hint: "Use a unit suffix, e.g. 30m, 1h30m, 2d."
            )
        }
    }

    /// True when the input names a whole day rather than a moment. Callers use
    /// this to reject a date used where a time is required, instead of
    /// silently scheduling something at midnight.
    public static func isDateOnly(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil
    }

    /// A date used where a moment is required is an error, not a midnight
    /// default: the caller must say `10:00` or say `--all-day`.
    public static func requireExplicitTime(_ raw: String, label: String, allDay: Bool) throws {
        guard !allDay, isDateOnly(raw) else { return }
        throw ToolError.invalidArgument(
            "\(label) \"\(raw)\" names a day, not a time.",
            hint: "Pass a time such as \"\(raw) 10:00\", or add --all-day if a whole day is intended."
        )
    }

    /// `--all-day` together with a non-midnight time contradicts itself.
    /// A date-only value is always acceptable: `--end` is parsed as the end of
    /// that day, which is exactly the inclusive semantics all-day uses.
    public static func requireWholeDay(
        _ date: Date,
        raw: String,
        label: String,
        timeZone: TimeZone
    ) throws {
        if isDateOnly(raw) { return }
        guard startOfDay(date, timeZone: timeZone) != date else { return }
        throw ToolError.invalidArgument(
            "\(label) \"\(raw)\" includes a time, but --all-day was given.",
            hint: "Drop the time from the value, or drop --all-day."
        )
    }

    public static func startOfDay(_ date: Date, timeZone: TimeZone) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar.startOfDay(for: date)
    }
}
