import Foundation

/// App-owned stems have unique paths. Also notice replacement or edits in place.
package struct StemVersion: Hashable, Sendable {
    let path: String
    let size: Int
    let modified: Date
    let fileNumber: UInt64?

    package init(_ path: String) throws {
        let attributes = try FileManager.default.attributesOfItem(atPath: path)
        guard let bytes = attributes[.size] as? NSNumber,
              let date = attributes[.modificationDate] as? Date else { throw CocoaError(.fileReadUnknown) }
        self.path = path
        size = bytes.intValue
        modified = date
        fileNumber = (attributes[.systemFileNumber] as? NSNumber)?.uint64Value
    }
}

/// Small, cost-bounded least-recently-used cache. Concurrent requests share a
/// load; cancellation of one view must not cancel another view's work.
actor PracticeAssetCache<Key: Hashable & Sendable, Value: Sendable> {
    private let limit: Int
    private var entries: [Key: (value: Value, cost: Int)] = [:]
    private var order: [Key] = []
    private var loading: [Key: Task<Value, Error>] = [:]
    private var used = 0

    init(limit: Int) { self.limit = limit }

    func value(for key: Key, cost: @Sendable (Value) -> Int = { _ in 1 },
               valid: @Sendable (Value) -> Bool = { _ in true },
               load: @escaping @Sendable () async throws -> Value) async throws -> Value {
        if let hit = entries[key] {
            order.removeAll { $0 == key }
            if valid(hit.value) {
                order.append(key)
                return hit.value
            }
            entries[key] = nil
            used -= hit.cost
        }
        if let task = loading[key] { return try await task.value }
        let task = Task { try await load() }
        loading[key] = task
        defer { loading[key] = nil }
        let value = try await task.value
        let weight = max(1, cost(value))
        guard weight <= limit else { return value }
        while used > limit - weight, let oldest = order.first {
            used -= entries.removeValue(forKey: oldest)?.cost ?? 0
            order.removeFirst()
        }
        used += weight
        entries[key] = (value, weight)
        order.append(key)
        return value
    }
}