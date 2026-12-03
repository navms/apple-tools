import Foundation
#if canImport(Darwin)
import Darwin
#endif

public enum OutputFormat: String, Sendable, CaseIterable {
    case json
    case table
    case plain
}

/// Envelope metadata. Deliberately tiny and stable.
public struct Meta: Encodable, Sendable {
    public var count: Int?
    public var truncated: Bool?
    public var schemaVersion: Int

    public init(count: Int? = nil, truncated: Bool? = nil) {
        self.count = count
        self.truncated = truncated
        self.schemaVersion = 1
    }

    private enum CodingKeys: String, CodingKey {
        case count, truncated, schemaVersion
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(count, forKey: .count)
        try container.encodeIfPresent(truncated, forKey: .truncated)
        try container.encode(schemaVersion, forKey: .schemaVersion)
    }
}

public struct CommandOutput {
    public var data: AnyEncodable
    public var meta: Meta
    public var table: Table?
    public var plain: String?

    public init(
        data: AnyEncodable,
        meta: Meta = Meta(),
        table: Table? = nil,
        plain: String? = nil
    ) {
        self.data = data
        self.meta = meta
        self.table = table
        self.plain = plain
    }

    public static func single<T: Encodable>(_ value: T, table: Table? = nil, plain: String? = nil) -> CommandOutput {
        CommandOutput(data: AnyEncodable(value), table: table, plain: plain)
    }

    public static func list<T: Encodable>(
        _ values: [T],
        truncated: Bool = false,
        table: Table? = nil,
        plain: String? = nil
    ) -> CommandOutput {
        CommandOutput(
            data: AnyEncodable(values),
            meta: Meta(count: values.count, truncated: truncated ? true : nil),
            table: table,
            plain: plain
        )
    }
}

public struct OutputContext {
    public var format: OutputFormat
    public var pretty: Bool
    public var noColor: Bool
    public var verbose: Bool
    public var debugScript: Bool
    public var formatter: DateFormatting

    public init(
        format: OutputFormat,
        pretty: Bool,
        noColor: Bool,
        verbose: Bool,
        debugScript: Bool,
        timeZone: TimeZone
    ) {
        self.format = format
        self.pretty = pretty
        self.noColor = noColor
        self.verbose = verbose
        self.debugScript = debugScript
        self.formatter = DateFormatting(timeZone: timeZone)
    }

    public var colorEnabled: Bool {
        guard !noColor, format == .table else { return false }
        guard isatty(STDOUT_FILENO) != 0 else { return false }
        return ProcessInfo.processInfo.environment["TERM"] != "dumb"
    }

    /// JSON is the default whenever stdout is not a terminal, so agents get
    /// machine-readable output without passing any flags.
    public static func resolveFormat(
        requested: OutputFormat?,
        stdoutIsTTY: Bool = isatty(STDOUT_FILENO) != 0
    ) -> OutputFormat {
        if let requested { return requested }
        return stdoutIsTTY ? .table : .json
    }
}

public enum OutputWriter {
    public static func write(
        _ output: CommandOutput,
        command: String,
        context: OutputContext
    ) throws {
        switch context.format {
        case .json:
            try writeJSON(output, command: command, context: context)
        case .table:
            if let table = output.table {
                print(TableRenderer.render(table, color: context.colorEnabled))
            } else {
                try writeJSON(output, command: command, context: context)
            }
        case .plain:
            if let plain = output.plain {
                print(plain)
            } else {
                try writeJSON(output, command: command, context: context)
            }
        }
    }

    public static func writeError(
        _ error: ToolError,
        command: String,
        context: OutputContext
    ) {
        if context.format == .table || context.format == .plain {
            var text = "error[\(error.code.rawValue)]: \(error.message)"
            if let hint = error.hint { text += "\n  hint: \(hint)" }
            FileHandle.standardError.write(Data((text + "\n").utf8))
            return
        }
        if let data = Self.errorPayload(error, command: command, pretty: context.pretty) {
            FileHandle.standardError.write(data)
        }
    }

    private static func writeJSON(
        _ output: CommandOutput,
        command: String,
        context: OutputContext
    ) throws {
        let data = try successPayload(output, command: command, pretty: context.pretty)
        FileHandle.standardOutput.write(data)
    }

    /// The bytes a successful command writes to stdout. Exposed so the
    /// envelope can be asserted without capturing the file descriptor.
    public static func successPayload(
        _ output: CommandOutput,
        command: String,
        pretty: Bool = false
    ) throws -> Data {
        let envelope = SuccessEnvelope(ok: true, command: command, data: output.data, meta: output.meta)
        return try makeEncoder(pretty: pretty).encode(envelope) + Data("\n".utf8)
    }

    /// The bytes a failed command writes to stderr.
    public static func errorPayload(
        _ error: ToolError,
        command: String,
        pretty: Bool = false
    ) -> Data? {
        let envelope = ErrorEnvelope(
            ok: false,
            command: command,
            error: ErrorBody(
                code: error.code.rawValue,
                message: error.message,
                hint: error.hint,
                details: error.details.isEmpty ? nil : error.details
            )
        )
        guard let data = try? makeEncoder(pretty: pretty).encode(envelope) else { return nil }
        return data + Data("\n".utf8)
    }

    private static func makeEncoder(pretty: Bool) -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = pretty ? [.prettyPrinted, .withoutEscapingSlashes] : [.withoutEscapingSlashes]
        return encoder
    }
}

// MARK: - Envelopes

struct SuccessEnvelope: Encodable {
    let ok: Bool
    let command: String
    let data: AnyEncodable
    let meta: Meta
}

struct ErrorEnvelope: Encodable {
    let ok: Bool
    let command: String
    let error: ErrorBody
}

struct ErrorBody: Encodable {
    let code: String
    let message: String
    let hint: String?
    let details: [String: JSONValue]?

    private enum CodingKeys: String, CodingKey {
        case code, message, hint, details
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(code, forKey: .code)
        try container.encode(message, forKey: .message)
        try container.encodeIfPresent(hint, forKey: .hint)
        try container.encodeIfPresent(details, forKey: .details)
    }
}
