import Foundation

/// Type-erased `Encodable` so command results can be carried through a single
/// non-generic output type.
public struct AnyEncodable: Encodable {
    private let encodeClosure: (Encoder) throws -> Void

    public init<T: Encodable>(_ value: T) {
        encodeClosure = value.encode(to:)
    }

    public func encode(to encoder: Encoder) throws {
        try encodeClosure(encoder)
    }
}
