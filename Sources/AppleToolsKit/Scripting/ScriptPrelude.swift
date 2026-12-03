import Foundation

/// JavaScript helpers prepended to every automation program.
///
/// One prelude for every scripted app keeps behaviour identical across
/// targets: the same option parsing, the same date conversion, the same
/// fault-tolerant property access.
public enum ScriptPrelude {
    public static let source = """
    function safe(fn) {
      try { return fn(); } catch (e) { return null; }
    }

    function ms(value) {
      if (value === null || value === undefined) return null;
      try {
        if (value instanceof Date) return value.getTime();
        var parsed = Date.parse(String(value));
        return isNaN(parsed) ? null : parsed;
      } catch (e) { return null; }
    }

    function parseOptions(argv) {
      try { return JSON.parse(argv[0] || '{}'); } catch (e) { return {}; }
    }

    /// Reads one property for every element of a collection in a single
    /// Apple Event where the app supports it, falling back to per-element
    /// access. This is what keeps listing large collections usable.
    function bulk(spec, prop, count) {
      try {
        var values = spec[prop]();
        if (values && typeof values.length === 'number' && values.length === count) return values;
      } catch (e) {}
      var out = [];
      for (var i = 0; i < count; i++) {
        try { out.push(spec[i][prop]()); } catch (e) { out.push(null); }
      }
      return out;
    }

    function rgbHex(color) {
      if (!color || typeof color.length !== 'number' || color.length < 3) return null;
      function hex(value) {
        var n = Math.round(Number(value) * 255);
        if (!isFinite(n)) return '00';
        n = Math.max(0, Math.min(255, n));
        var text = n.toString(16).toUpperCase();
        return text.length === 1 ? '0' + text : text;
      }
      return '#' + hex(color[0]) + hex(color[1]) + hex(color[2]);
    }
    """
}

/// Assembles a runnable program: shared prelude, app-specific helpers, body.
///
/// Programs are self-contained so `--debug-script` shows exactly what ran.
public enum ScriptProgram {
    public static func build(helpers: String = "", body: String) -> String {
        var parts = [ScriptPrelude.source]
        if !helpers.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            parts.append(helpers)
        }
        parts.append(body)
        return parts.joined(separator: "\n\n")
    }
}
