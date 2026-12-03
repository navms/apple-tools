import Foundation

public struct AutomationProbeResult: Sendable {
    public var state: PermissionState
    public var app: String?
    public var itemCount: Int?
    public var message: String?
}

/// Checks whether this process may drive a scriptable app.
///
/// Automation has no query API, so the only honest answer comes from sending
/// one harmless Apple Event. `collection` is the plural element to count
/// (`folders` for Notes, `mailboxes` for Mail).
public enum AutomationProbe {
    public static func script(app: String, collection: String) -> String {
        ScriptProgram.build(body: """
        function run(argv) {
          // Unguarded on purpose: a denied Apple Event must fail the program,
          // otherwise the probe reports "granted" for a permission error.
          var target = Application('\(app)');
          var name = target.name();
          var count = target.\(collection)().length;
          return JSON.stringify({ app: name, count: count });
        }
        """)
    }

    public static func probe(
        app: String,
        collection: String,
        debug: Bool = false
    ) -> AutomationProbeResult {
        let caller = ScriptCaller(runner: ScriptRunner(debug: debug))
        do {
            let payload: ProbePayload = try caller.call(
                ProbePayload.self,
                script: script(app: app, collection: collection)
            )
            return AutomationProbeResult(
                state: .fullAccess,
                app: payload.app,
                itemCount: payload.count,
                message: nil
            )
        } catch let error as ToolError {
            return AutomationProbeResult(
                state: error.code == .permissionDenied ? .denied : .unknown,
                app: nil,
                itemCount: nil,
                message: error.message
            )
        } catch {
            return AutomationProbeResult(
                state: .unknown,
                app: nil,
                itemCount: nil,
                message: error.localizedDescription
            )
        }
    }

    private struct ProbePayload: Decodable {
        let app: String?
        let count: Int?
    }
}
