import Foundation

/// Identifies a single mergeable field slot within a task for LWW CRDT convergence.
public struct FieldKey: Sendable, Equatable, Hashable, Codable {
    public let anchorID: AnchorID
    public let field: WalFieldName
    public let columnKey: String?

    public init(anchorID: AnchorID, field: WalFieldName, columnKey: String? = nil) {
        self.anchorID = anchorID
        self.field = field
        self.columnKey = columnKey
    }
}

/// Winning register value and deterministic tie-break metadata for one field slot.
public struct FieldRegister: Sendable, Equatable, Hashable, Codable {
    public let opID: String
    public let key: FieldKey
    public let value: String?
    public let hlc: HLCTimestamp
    public let deviceID: String

    public init(operation: WalOperation) {
        self.opID = operation.opID
        self.key = FieldKey(anchorID: operation.anchorID, field: operation.field, columnKey: operation.columnKey)
        self.value = operation.value
        self.hlc = operation.hlc
        self.deviceID = operation.deviceID
    }

    public init(opID: String, key: FieldKey, value: String?, hlc: HLCTimestamp, deviceID: String) {
        self.opID = opID
        self.key = key
        self.value = value
        self.hlc = hlc
        self.deviceID = deviceID
    }
}

/// Converged field-level state for a single task identified by `AnchorID`.
public struct MergedTaskState: Sendable, Equatable {
    public let anchorID: AnchorID
    public var fields: [FieldKey: FieldRegister]

    public init(anchorID: AnchorID, fields: [FieldKey: FieldRegister] = [:]) {
        self.anchorID = anchorID
        self.fields = fields
    }

    public func register(for field: WalFieldName, columnKey: String? = nil) -> FieldRegister? {
        fields[FieldKey(anchorID: anchorID, field: field, columnKey: columnKey)]
    }

    public func value(for field: WalFieldName, columnKey: String? = nil) -> String? {
        register(for: field, columnKey: columnKey)?.value
    }
}

/// Field-level Last-Writer-Wins CRDT merger ordered strictly by `HLCTimestamp`.
/// Satisfies idempotence, commutativity, and associativity via a total order tie-breaker.
public enum FieldLevelCRDTMerger {
    /// Strict total order returning `true` when `rhs` strictly supersedes `lhs`.
    public static func supersedes(_ candidate: FieldRegister, over existing: FieldRegister) -> Bool {
        if candidate.hlc != existing.hlc {
            return candidate.hlc > existing.hlc
        }
        if candidate.deviceID != existing.deviceID {
            return candidate.deviceID > existing.deviceID
        }
        if candidate.opID != existing.opID {
            return candidate.opID > existing.opID
        }
        return (candidate.value ?? "") > (existing.value ?? "")
    }

    /// Removes operations tagged `localOnly` or carrying `#private` / `@local` markers.
    public static func filterSyncable(_ operations: [WalOperation]) -> [WalOperation] {
        operations.filter { !SpoolCodec.requiresIsolation($0) }
    }

    /// Folds an unordered batch of WAL operations into converged per-task field states.
    public static func merge(
        _ operations: [WalOperation],
        includeLocalOnly: Bool = false
    ) -> [AnchorID: MergedTaskState] {
        let source = includeLocalOnly ? operations : filterSyncable(operations)
        var states: [AnchorID: MergedTaskState] = [:]
        for op in source {
            let register = FieldRegister(operation: op)
            apply(register, into: &states)
        }
        return states
    }

    /// Applies a single field register into an existing state table.
    public static func apply(_ register: FieldRegister, into states: inout [AnchorID: MergedTaskState]) {
        let anchor = register.key.anchorID
        var taskState = states[anchor] ?? MergedTaskState(anchorID: anchor)
        if let existing = taskState.fields[register.key] {
            if supersedes(register, over: existing) {
                taskState.fields[register.key] = register
            }
        } else {
            taskState.fields[register.key] = register
        }
        states[anchor] = taskState
    }

    /// Associative and commutative merge of two converged task state snapshots.
    public static func mergeStates(
        _ lhs: [AnchorID: MergedTaskState],
        _ rhs: [AnchorID: MergedTaskState]
    ) -> [AnchorID: MergedTaskState] {
        var result = lhs
        for (_, taskState) in rhs {
            for (_, register) in taskState.fields {
                apply(register, into: &result)
            }
        }
        return result
    }
}
