import Foundation

/// How outputs are stored in a project file (tests/omtout).
/// Builds up to 3.0.6 refuse the whole project on an output kind they don't know, so newer kinds are kept beside
/// `outputs` (ProjectFile.addedOutputs, which they ignore). From this build on an unknown kind is skipped on reading.
protocol KindedOutput: Codable {
    var hiddenFromOlderBuilds: Bool { get }
    static var knownKinds: Set<String> { get }
    static func skipped(kind: String)
}

/// One stored output; nil when this build doesn't know its kind.
struct ReadableOutput<T: KindedOutput>: Decodable {
    var value: T?
    private enum Keys: String, CodingKey { case kind }
    init(from decoder: Decoder) throws {
        let kind = try decoder.container(keyedBy: Keys.self).decode(String.self, forKey: .kind)
        if T.knownKinds.contains(kind) { value = try T(from: decoder) } else { T.skipped(kind: kind) }
    }
}

/// `ProjectFile.outputs`: written as a plain array, read without the outputs of unknown kinds.
@propertyWrapper struct KnownKinds<T: KindedOutput>: Codable {
    var wrappedValue: [T]
    init(wrappedValue: [T]) { self.wrappedValue = wrappedValue }
    init(from decoder: Decoder) throws {
        wrappedValue = try decoder.singleValueContainer().decode([ReadableOutput<T>].self).compactMap(\.value)
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(wrappedValue)
    }
}

/// An output older builds must not see, with its place in the whole list.
struct PlacedOutput<T: KindedOutput>: Codable {
    var at: Int
    var output: T?
    init(at: Int, output: T) { self.at = at; self.output = output }
    private enum Keys: String, CodingKey { case at, output }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        at = try c.decode(Int.self, forKey: .at)
        output = try c.decode(ReadableOutput<T>.self, forKey: .output).value
    }
}

enum ProjectOutputs {
    /// For saving: what goes into `outputs`, and what goes beside it (nil = nothing, the file is as before).
    static func split<T>(_ all: [T]) -> (plain: [T], added: [PlacedOutput<T>]?) {
        let added = all.enumerated().filter { $0.element.hiddenFromOlderBuilds }.map { PlacedOutput(at: $0.offset, output: $0.element) }
        return (all.filter { !$0.hiddenFromOlderBuilds }, added.isEmpty ? nil : added)
    }
    /// For loading: one list again, in the saved order.
    static func merge<T>(_ plain: [T], _ added: [PlacedOutput<T>]?) -> [T] {
        var all = plain
        for p in (added ?? []).sorted(by: { $0.at < $1.at }) {
            if let o = p.output { all.insert(o, at: max(0, min(p.at, all.count))) }
        }
        return all
    }
}
