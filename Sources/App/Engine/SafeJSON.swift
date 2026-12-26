import Foundation

/// One number that is not a number (NaN or infinite, from a damaged import file or an API value) makes JSONEncoder refuse
/// the WHOLE project: no save, no autosave. Such a value is written as 0 instead. Normal data takes the normal way.
enum SafeJSON {
    private static let mark = "HongMix-not-a-number-" + UUID().uuidString        // new at every start: no text can hold it

    /// `found` hears of it when a value had to be replaced.
    static func encode<T: Encodable>(_ v: T, _ enc: JSONEncoder, found: (String) -> Void = { _ in }) throws -> Data {
        do { return try enc.encode(v) } catch EncodingError.invalidValue(_, let context) {
            found(context.codingPath.map(\.stringValue).joined(separator: "."))
            let old = enc.nonConformingFloatEncodingStrategy
            defer { enc.nonConformingFloatEncodingStrategy = old }
            enc.nonConformingFloatEncodingStrategy = .convertToString(positiveInfinity: mark, negativeInfinity: mark, nan: mark)
            var d = try enc.encode(v)
            let quoted = Data("\"\(mark)\"".utf8)
            let zero = Data("0".utf8)
            var from = d.startIndex
            while let r = d.range(of: quoted, in: from..<d.endIndex) { d.replaceSubrange(r, with: zero); from = r.lowerBound + 1 }
            return d
        }
    }
}
