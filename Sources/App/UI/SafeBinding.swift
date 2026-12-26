import SwiftUI

extension Binding where Value: MutableCollection, Value.Index == Int, Value.Element: Identifiable {
    /// The row that is at `i` now, found by its id from then on. A field with the cursor still reads and writes after
    /// its row was deleted: `$array[i]` then went past the end and the app quit.
    func row(_ i: Int) -> Binding<Value.Element> { row(keeping: wrappedValue[i], at: i) }

    /// A gone row keeps its last value and writes nowhere. `i` wins while it still holds that id (two rows with one
    /// id keep editing their own).
    func row(keeping last: Value.Element, at i: Int = -1) -> Binding<Value.Element> {
        Binding<Value.Element>(get: { position(of: last.id, hint: i).map { wrappedValue[$0] } ?? last },
                               set: { v in if let k = position(of: last.id, hint: i) { wrappedValue[k] = v } })
    }

    private func position(of id: Value.Element.ID, hint: Int) -> Int? {
        let a = wrappedValue
        if hint >= a.startIndex, hint < a.endIndex, a[hint].id == id { return hint }
        return a.firstIndex { $0.id == id }
    }
}
