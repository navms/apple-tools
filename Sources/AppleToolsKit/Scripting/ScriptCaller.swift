import Foundation

/// Encodes options, runs a program, and decodes its JSON reply.
///
/// Every scripted app goes through this type, so option passing, error
/// detection, and decode failures behave the same everywhere.
public struct ScriptCaller {
    public var runner: ScriptRunner
    public var mapError: (String, String?) -> ToolError

    public init(
        runner: ScriptRunner = ScriptRunner(),
        mapError: @escaping (String, String?) -> ToolError = ScriptErrorMap.error
    ) {
        self.runner = runner
        self.mapError = mapError
    }

    public func call<T: Decodable>(
        _ type: T.Type,
        script: String,
        options: [String: Any] = [:]
    ) throws -> T {
        let argument = try Self.encodeOptions(options)
        let data = try runner.run(script, arguments: [argument])

        if let rawError = try? JSONDecoder().decode(ScriptFailure.self, from: data),
           let code = rawError.error {
            throw mapError(code, rawError.message)
        }

        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            let text = String(data: data, encoding: .utf8) ?? "<non-utf8>"
            throw ToolError(
                .automationFailed,
                message: "Could not decode the automation response.",
                hint: "Re-run with --debug-script to inspect the generated script.",
                details: ["response": .string(String(text.prefix(2_000)))]
            )
        }
    }

    public static func encodeOptions(_ options: [String: Any]) throws -> String {
        guard !options.isEmpty else { return "{}" }
        let data = try JSONSerialization.data(withJSONObject: options)
        return String(data: data, encoding: .utf8) ?? "{}"
    }
}

/// Every program reports failure as `{"error": "<CODE>", "message": ...}`.
public struct ScriptFailure: Decodable {
    public let error: String?
    public let message: String?
}
